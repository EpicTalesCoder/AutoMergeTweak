#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <CoreImage/CoreImage.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <stdatomic.h>

#import "AMTouchSimulator.h"
#import "AMBoardAnalyzer.h"
#import "AMFloatingMenu.h"

#pragma mark - QA File Logger

static dispatch_queue_t sQALogQueue = nil;
static NSString *sQALogFilePath = nil;

static void AMQALogAppend(NSString *line) {
    if (!line || !sQALogQueue) return;
    dispatch_async(sQALogQueue, ^{
        if (!sQALogFilePath) {
            NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
            if (docs) {
                sQALogFilePath = [docs stringByAppendingPathComponent:@"AutoMerge_QA.log"];
            }
        }
        if (!sQALogFilePath) return;

        NSFileManager *fm = [NSFileManager defaultManager];
        NSDictionary *attrs = [fm attributesOfItemAtPath:sQALogFilePath error:nil];
        if (attrs && [attrs fileSize] > 512 * 1024) {
            [fm removeItemAtPath:sQALogFilePath error:nil];
        }

        NSString *timestamped = [NSString stringWithFormat:@"[%.3f] %@\n",
                                 [[NSDate date] timeIntervalSince1970],
                                 line];
        NSData *data = [timestamped dataUsingEncoding:NSUTF8StringEncoding];
        if (!data) return;

        if (![fm fileExistsAtPath:sQALogFilePath]) {
            [data writeToFile:sQALogFilePath atomically:YES];
        } else {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:sQALogFilePath];
            if (fh) {
                [fh seekToEndOfFile];
                [fh writeData:data];
                [fh closeFile];
            }
        }
    });
}

#pragma mark - Metal Frame Capture & FPS Telemetry

static atomic_bool sMetalCaptureRequested = ATOMIC_VAR_INIT(false);
static __weak CAMetalLayer *sLastMetalLayer = nil;
static CFTimeInterval sLastCommitTimestamp = 0.0;
static _Atomic(double) sMeasuredFPS = 60.0;

typedef void (^AMMetalFrameCallback)(UIImage * _Nullable image);
static AMMetalFrameCallback sPendingMetalCallback = nil;
static dispatch_queue_t sMetalCaptureLockQueue = nil;
static const void *kAMAssociatedDrawableKey = &kAMAssociatedDrawableKey;

static void (*orig_presentDrawable)(id, SEL, id<MTLDrawable>) = NULL;
static void (*orig_presentDrawableAtTime)(id, SEL, id<MTLDrawable>, CFTimeInterval) = NULL;
static void (*orig_presentDrawableAfterMinDuration)(id, SEL, id<MTLDrawable>, CFTimeInterval) = NULL;
static void (*orig_commit)(id, SEL) = NULL;

static UIImage * _Nullable AMCreateUIImageFromMetalBuffer(void *bytes,
                                                          NSUInteger width,
                                                          NSUInteger height,
                                                          NSUInteger bytesPerRow,
                                                          MTLPixelFormat pixelFormat) {
    if (!bytes || width == 0 || height == 0) return nil;

    CGBitmapInfo bitmapInfo = (CGBitmapInfo)0;
    if (pixelFormat == MTLPixelFormatBGRA8Unorm || pixelFormat == MTLPixelFormatBGRA8Unorm_sRGB) {
        bitmapInfo = (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    } else if (pixelFormat == MTLPixelFormatRGBA8Unorm || pixelFormat == MTLPixelFormatRGBA8Unorm_sRGB) {
        bitmapInfo = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    } else {
        return nil;
    }

    NSUInteger dataLength = bytesPerRow * height;
    NSData *copiedData = [NSData dataWithBytes:bytes length:dataLength];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)copiedData);
    if (!provider) return nil;

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGImageRef cgImage = CGImageCreate(
        width,
        height,
        8,
        32,
        bytesPerRow,
        colorSpace,
        bitmapInfo,
        provider,
        NULL,
        false,
        kCGRenderingIntentDefault
    );
    CGColorSpaceRelease(colorSpace);
    CGDataProviderRelease(provider);

    if (!cgImage) return nil;
    UIImage *image = [UIImage imageWithCGImage:cgImage];
    CGImageRelease(cgImage);
    return image;
}

static void AMDeliverMetalCapturedImage(UIImage * _Nullable image) {
    __block AMMetalFrameCallback cb = nil;
    dispatch_sync(sMetalCaptureLockQueue, ^{
        cb = sPendingMetalCallback;
        sPendingMetalCallback = nil;
    });
    if (cb) {
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(image);
        });
    }
}

static void am_presentDrawable(id self, SEL _cmd, id<MTLDrawable> drawable) {
    if (atomic_load(&sMetalCaptureRequested) && drawable && [drawable conformsToProtocol:@protocol(CAMetalDrawable)]) {
        objc_setAssociatedObject(self, kAMAssociatedDrawableKey, drawable, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (orig_presentDrawable) {
        orig_presentDrawable(self, _cmd, drawable);
    }
}

static void am_presentDrawableAtTime(id self, SEL _cmd, id<MTLDrawable> drawable, CFTimeInterval presentationTime) {
    if (atomic_load(&sMetalCaptureRequested) && drawable && [drawable conformsToProtocol:@protocol(CAMetalDrawable)]) {
        objc_setAssociatedObject(self, kAMAssociatedDrawableKey, drawable, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (orig_presentDrawableAtTime) {
        orig_presentDrawableAtTime(self, _cmd, drawable, presentationTime);
    }
}

static void am_presentDrawableAfterMinDuration(id self, SEL _cmd, id<MTLDrawable> drawable, CFTimeInterval duration) {
    if (atomic_load(&sMetalCaptureRequested) && drawable && [drawable conformsToProtocol:@protocol(CAMetalDrawable)]) {
        objc_setAssociatedObject(self, kAMAssociatedDrawableKey, drawable, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (orig_presentDrawableAfterMinDuration) {
        orig_presentDrawableAfterMinDuration(self, _cmd, drawable, duration);
    }
}

static void am_commit(id self, SEL _cmd) {
    id<CAMetalDrawable> drawable = objc_getAssociatedObject(self, kAMAssociatedDrawableKey);
    if (drawable) {
        objc_setAssociatedObject(self, kAMAssociatedDrawableKey, nil, OBJC_ASSOCIATION_ASSIGN);

        bool expected = true;
        if (atomic_compare_exchange_strong(&sMetalCaptureRequested, &expected, false)) {
            id<MTLTexture> tex = drawable.texture;
            id<MTLCommandBuffer> cmdBuf = (id<MTLCommandBuffer>)self;

            if (tex && !tex.framebufferOnly && cmdBuf.device) {
                MTLPixelFormat fmt = tex.pixelFormat;
                BOOL isStandard8Bit = (fmt == MTLPixelFormatBGRA8Unorm ||
                                       fmt == MTLPixelFormatBGRA8Unorm_sRGB ||
                                       fmt == MTLPixelFormatRGBA8Unorm ||
                                       fmt == MTLPixelFormatRGBA8Unorm_sRGB);

                if (isStandard8Bit) {
                    NSUInteger width = tex.width;
                    NSUInteger height = tex.height;
                    NSUInteger bytesPerRow = ((width * 4 + 255) / 256) * 256;
                    NSUInteger bufSize = bytesPerRow * height;

                    id<MTLBuffer> readbackBuf = [cmdBuf.device newBufferWithLength:bufSize options:MTLResourceStorageModeShared];
                    id<MTLBlitCommandEncoder> blit = [cmdBuf blitCommandEncoder];
                    if (readbackBuf && blit) {
                        [blit copyFromTexture:tex
                                  sourceSlice:0
                                  sourceLevel:0
                                 sourceOrigin:MTLOriginMake(0, 0, 0)
                                   sourceSize:MTLSizeMake(width, height, 1)
                                     toBuffer:readbackBuf
                            destinationOffset:0
                       destinationBytesPerRow:bytesPerRow
                     destinationBytesPerImage:bufSize];
                        [blit endEncoding];

                        [cmdBuf addCompletedHandler:^(id<MTLCommandBuffer> completed) {
                            UIImage *captured = nil;
                            if (completed.status == MTLCommandBufferStatusCompleted) {
                                captured = AMCreateUIImageFromMetalBuffer(readbackBuf.contents, width, height, bytesPerRow, fmt);
                            }
                            AMDeliverMetalCapturedImage(captured);
                        }];
                    } else {
                        if (blit) [blit endEncoding];
                        AMDeliverMetalCapturedImage(nil);
                    }
                } else {
                    [cmdBuf addCompletedHandler:^(id<MTLCommandBuffer> completed) {
                        UIImage *captured = nil;
                        if (completed.status == MTLCommandBufferStatusCompleted) {
                            CIImage *ci = [[CIImage alloc] initWithMTLTexture:tex options:nil];
                            if (ci) {
                                CIContext *ciCtx = [CIContext contextWithMTLDevice:completed.device];
                                CGImageRef cg = [ciCtx createCGImage:ci fromRect:ci.extent];
                                if (cg) {
                                    captured = [UIImage imageWithCGImage:cg];
                                    CGImageRelease(cg);
                                }
                            }
                        }
                        AMDeliverMetalCapturedImage(captured);
                    }];
                }
            } else {
                AMDeliverMetalCapturedImage(nil);
            }
        }
    }

    CFTimeInterval now = CACurrentMediaTime();
    if (sLastCommitTimestamp > 0.0) {
        CFTimeInterval dt = now - sLastCommitTimestamp;
        if (dt > 0.002 && dt < 0.5) {
            double instFPS = 1.0 / dt;
            double prevFPS = atomic_load(&sMeasuredFPS);
            atomic_store(&sMeasuredFPS, prevFPS * 0.85 + instFPS * 0.15);
        }
    }
    sLastCommitTimestamp = now;

    if (orig_commit) {
        orig_commit(self, _cmd);
    }
}

static void AMInstallMetalCommandBufferHookIfNeeded(id<MTLDevice> device) {
    if (!device) return;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLCommandBuffer> sampleBuf = [queue commandBuffer];
        if (!sampleBuf) return;

        Class cmdBufCls = [sampleBuf class];
        Method mPresent = class_getInstanceMethod(cmdBufCls, @selector(presentDrawable:));
        if (mPresent) {
            orig_presentDrawable = (void (*)(id, SEL, id<MTLDrawable>))method_setImplementation(mPresent, (IMP)am_presentDrawable);
        }

        Method mPresentTime = class_getInstanceMethod(cmdBufCls, @selector(presentDrawable:atTime:));
        if (mPresentTime) {
            orig_presentDrawableAtTime = (void (*)(id, SEL, id<MTLDrawable>, CFTimeInterval))method_setImplementation(mPresentTime, (IMP)am_presentDrawableAtTime);
        }

        Method mPresentDuration = class_getInstanceMethod(cmdBufCls, @selector(presentDrawable:afterMinimumDuration:));
        if (mPresentDuration) {
            orig_presentDrawableAfterMinDuration = (void (*)(id, SEL, id<MTLDrawable>, CFTimeInterval))method_setImplementation(mPresentDuration, (IMP)am_presentDrawableAfterMinDuration);
        }

        Method mCommit = class_getInstanceMethod(cmdBufCls, @selector(commit));
        if (mCommit) {
            orig_commit = (void (*)(id, SEL))method_setImplementation(mCommit, (IMP)am_commit);
        }
    });
}

%hook CAMetalLayer

- (BOOL)framebufferOnly {
    return NO;
}

- (void)setFramebufferOnly:(BOOL)framebufferOnly {
    (void)framebufferOnly;
    %orig(NO);
}

- (void)setDevice:(id<MTLDevice>)device {
    %orig;
    AMInstallMetalCommandBufferHookIfNeeded(device);
}

- (id<CAMetalDrawable>)nextDrawable {
    id<CAMetalDrawable> drawable = %orig;
    sLastMetalLayer = self;
    if (self.device) {
        AMInstallMetalCommandBufferHookIfNeeded(self.device);
    }
    return drawable;
}

%end

#pragma mark - AutoMerge Controller

@interface AMAutoMergeController : NSObject <AMFloatingMenuDelegate>

+ (instancetype)sharedController;
- (void)setupMenuIfNeeded;

@property (nonatomic, strong) AMBoardAnalyzer *analyzer;
@property (nonatomic, strong) AMFloatingMenuController *floatingMenu;
@property (nonatomic, strong) dispatch_queue_t analysisQueue;

@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, assign) NSTimeInterval scanDelay;
@property (nonatomic, assign) NSUInteger sessionToken;
@property (nonatomic, assign) BOOL cycleInProgress;
@property (nonatomic, assign) NSInteger lockedSpamCellIndex;
@property (nonatomic, assign) NSUInteger directSpamTapCount;

@end

@implementation AMAutoMergeController

+ (instancetype)sharedController {
    static AMAutoMergeController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AMAutoMergeController alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _analyzer = [[AMBoardAnalyzer alloc] init];
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        id savedTopY = [defaults objectForKey:@"AMBoardTopRatio"];
        id savedScale = [defaults objectForKey:@"AMCellAspectScale"];
        if ([savedTopY isKindOfClass:[NSNumber class]]) {
            CGRect r = _analyzer.boardRectRatios;
            r.origin.y = MAX(0.180, MIN(0.350, (CGFloat)[savedTopY doubleValue]));
            _analyzer.boardRectRatios = r;
        }
        if ([savedScale isKindOfClass:[NSNumber class]]) {
            _analyzer.cellAspectScale = MAX(0.85, MIN(1.15, (CGFloat)[savedScale doubleValue]));
        }

        _lockedSpamCellIndex = -1;
        _floatingMenu = [[AMFloatingMenuController alloc] initWithDelegate:self];
        _floatingMenu.analyzer = _analyzer;
        _floatingMenu.lockedSpamCellIndex = _lockedSpamCellIndex;
        _analysisQueue = dispatch_queue_create("com.automerge.analysis", DISPATCH_QUEUE_SERIAL);
        _scanDelay = 0.50;
        _isRunning = NO;
    }
    return self;
}

- (void)setupMenuIfNeeded {
    dispatch_block_t block = ^{
        [self.floatingMenu attachAndShowIfNeeded];
        [AMTouchSimulator sharedSimulator].ignoredWindow = self.floatingMenu.overlayWindow;

        __weak typeof(self) weakSelf = self;
        [AMTouchSimulator sharedSimulator].visualTouchHandler = ^(AMVisualTouchPhase phase, CGPoint point, CGPoint destinationPoint) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            UIWindow *gameWindow = [[AMTouchSimulator sharedSimulator] activeGameWindow];
            UIWindow *overlayWindow = strongSelf.floatingMenu.overlayWindow;
            CGPoint ptOverlay = point;
            CGPoint dstOverlay = destinationPoint;
            if (gameWindow && overlayWindow && gameWindow != overlayWindow) {
                ptOverlay = [gameWindow convertPoint:point toWindow:overlayWindow];
                dstOverlay = [gameWindow convertPoint:destinationPoint toWindow:overlayWindow];
            }
            if (overlayWindow && overlayWindow.rootViewController.view) {
                ptOverlay = [overlayWindow convertPoint:ptOverlay toView:overlayWindow.rootViewController.view];
                dstOverlay = [overlayWindow convertPoint:dstOverlay toView:overlayWindow.rootViewController.view];
            }
            [strongSelf.floatingMenu handleVisualTouchPhase:phase point:ptOverlay destinationPoint:dstOverlay];
        };
    };

    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

- (nullable UIImage *)captureUIKitWindowFallback:(UIWindow *)window {
    if (!window) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    fmt.scale = window.screen.scale > 0 ? window.screen.scale : [UIScreen mainScreen].scale;

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:window.bounds format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *rendererContext) {
        (void)rendererContext;
        [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:NO];
    }];
}

- (void)captureGameScreenWithCompletion:(void (^)(UIImage * _Nullable image, CGSize viewportSize, BOOL usedMetal))completion {
    UIWindow *gameWindow = [[AMTouchSimulator sharedSimulator] activeGameWindow];
    if (!gameWindow) {
        completion(nil, CGSizeZero, NO);
        return;
    }

    CGSize viewportSize = gameWindow.bounds.size;
    CAMetalLayer *metalLayer = sLastMetalLayer;

    if (metalLayer != nil && orig_commit != NULL) {
        __block BOOL finished = NO;
        void (^finishOnce)(UIImage * _Nullable, BOOL) = ^(UIImage * _Nullable img, BOOL isMetal) {
            if (finished) return;
            finished = YES;
            UIImage *finalImage = img ?: [self captureUIKitWindowFallback:gameWindow];
            completion(finalImage, viewportSize, (img != nil && isMetal));
        };

        dispatch_sync(sMetalCaptureLockQueue, ^{
            sPendingMetalCallback = ^(UIImage * _Nullable metalImg) {
                finishOnce(metalImg, YES);
            };
        });
        atomic_store(&sMetalCaptureRequested, true);

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!finished) {
                atomic_store(&sMetalCaptureRequested, false);
                dispatch_sync(sMetalCaptureLockQueue, ^{
                    sPendingMetalCallback = nil;
                });
                finishOnce(nil, NO);
            }
        });
        return;
    }

    UIImage *fallbackImg = [self captureUIKitWindowFallback:gameWindow];
    completion(fallbackImg, viewportSize, NO);
}

- (void)scheduleNextCycleWithDelay:(NSTimeInterval)delay token:(NSUInteger)token {
    if (!self.isRunning || self.sessionToken != token) return;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.isRunning || self.sessionToken != token) return;
        [self runSingleCycleWithToken:token];
    });
}

- (void)runSingleCycleWithToken:(NSUInteger)token {
    if (!self.isRunning || self.sessionToken != token || self.cycleInProgress) return;
    self.cycleInProgress = YES;

    double currentFPS = atomic_load(&sMeasuredFPS);
    NSUInteger totalGenTaps = self.analyzer.generatorTapsCount + self.directSpamTapCount;

    if (self.analyzer.autoPlayMode == AMAutoPlayModeSpamCell) {
        if (self.lockedSpamCellIndex < 0 || self.lockedSpamCellIndex >= kAMBoardCellCount) {
            self.cycleInProgress = NO;
            [self.floatingMenu updateWithStatusText:@"Chạm ⚡ để chọn ô tia sét"
                                        mergedCount:self.analyzer.mergedCount
                                        ordersCount:self.analyzer.ordersCompletedCount
                                       genTapsCount:totalGenTaps
                                       blockedCount:self.analyzer.antiLoopBlockCount
                                                fps:currentFPS
                                         scanResult:nil];
            [self scheduleNextCycleWithDelay:0.45 token:token];
            return;
        }

        UIWindow *gameWindow = [[AMTouchSimulator sharedSimulator] activeGameWindow];
        if (!gameWindow || gameWindow.bounds.size.width < 50.0) {
            self.cycleInProgress = NO;
            [self scheduleNextCycleWithDelay:0.30 token:token];
            return;
        }

        CGPoint targetPt = [self.analyzer centerPointForCellIndex:self.lockedSpamCellIndex
                                                     viewportSize:gameWindow.bounds.size];
        NSInteger r = self.lockedSpamCellIndex / kAMBoardCols + 1;
        NSInteger c = self.lockedSpamCellIndex % kAMBoardCols + 1;
        self.directSpamTapCount++;
        totalGenTaps = self.analyzer.generatorTapsCount + self.directSpamTapCount;

        if (self.directSpamTapCount % 10 == 1) {
            AMQALogAppend([NSString stringWithFormat:@"SPAM ⚡ (%ld,%ld) at (%.1f,%.1f) count=%lu",
                           (long)r, (long)c, targetPt.x, targetPt.y, (unsigned long)self.directSpamTapCount]);
        }

        [self.floatingMenu updateWithStatusText:[NSString stringWithFormat:@"Spam ⚡ (%ld,%ld) #%lu",
                                                 (long)r, (long)c, (unsigned long)self.directSpamTapCount]
                                    mergedCount:self.analyzer.mergedCount
                                    ordersCount:self.analyzer.ordersCompletedCount
                                   genTapsCount:totalGenTaps
                                   blockedCount:self.analyzer.antiLoopBlockCount
                                            fps:currentFPS
                                     scanResult:nil];

        [[AMTouchSimulator sharedSimulator] setVisualPreApproachDuration:(self.scanDelay < 0.22 ? 0.0 : 0.06)];
        [[AMTouchSimulator sharedSimulator] performTapAtPoint:targetPt completion:^(BOOL completed) {
            (void)completed;
            self.cycleInProgress = NO;
            if (!self.isRunning || self.sessionToken != token) return;
            [self scheduleNextCycleWithDelay:self.scanDelay token:token];
        }];
        return;
    }

    [[AMTouchSimulator sharedSimulator] setVisualPreApproachDuration:0.07];

    [self.floatingMenu updateWithStatusText:@"Scanning..."
                                mergedCount:self.analyzer.mergedCount
                                ordersCount:self.analyzer.ordersCompletedCount
                               genTapsCount:totalGenTaps
                               blockedCount:self.analyzer.antiLoopBlockCount
                                        fps:currentFPS
                                 scanResult:nil];

    [self captureGameScreenWithCompletion:^(UIImage * _Nullable image, CGSize viewportSize, BOOL usedMetal) {
        (void)usedMetal;
        if (!self.isRunning || self.sessionToken != token) {
            self.cycleInProgress = NO;
            return;
        }

        if (!image || !image.CGImage) {
            self.cycleInProgress = NO;
            [self.floatingMenu updateWithStatusText:@"Waiting for frame..."
                                        mergedCount:self.analyzer.mergedCount
                                        ordersCount:self.analyzer.ordersCompletedCount
                                       genTapsCount:(self.analyzer.generatorTapsCount + self.directSpamTapCount)
                                       blockedCount:self.analyzer.antiLoopBlockCount
                                                fps:atomic_load(&sMeasuredFPS)
                                         scanResult:nil];
            [self scheduleNextCycleWithDelay:MAX(0.30, self.scanDelay) token:token];
            return;
        }

        CGImageRef cgImage = CGImageRetain(image.CGImage);
        dispatch_async(self.analysisQueue, ^{
            AMBoardScanResult *scanResult = [self.analyzer analyzeCGImage:cgImage viewportSize:viewportSize];
            CGImageRelease(cgImage);

            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self.isRunning || self.sessionToken != token) {
                    self.cycleInProgress = NO;
                    return;
                }

                double fpsNow = atomic_load(&sMeasuredFPS);
                NSUInteger genTotalNow = self.analyzer.generatorTapsCount + self.directSpamTapCount;
                AMGameplayAction *action = scanResult.recommendedAction;

                if (!action || action.type == AMActionNone) {
                    self.cycleInProgress = NO;
                    NSString *msg = scanResult.previousDragSwappedOrBlocked
                        ? @"Anti-loop • Idle"
                        : [NSString stringWithFormat:@"Idle (E:%ld I:%ld)", (long)scanResult.emptyCount, (long)scanResult.itemCount];
                    [self.floatingMenu updateWithStatusText:msg
                                                mergedCount:self.analyzer.mergedCount
                                                ordersCount:self.analyzer.ordersCompletedCount
                                               genTapsCount:genTotalNow
                                               blockedCount:self.analyzer.antiLoopBlockCount
                                                        fps:fpsNow
                                                 scanResult:scanResult];
                    [self scheduleNextCycleWithDelay:MAX(0.35, self.scanDelay) token:token];
                    return;
                }

                [self.analyzer recordAttemptedAction:action fromScanResult:scanResult];
                genTotalNow = self.analyzer.generatorTapsCount + self.directSpamTapCount;

                if (action.type == AMActionMergeDrag && action.mergeMove) {
                    AMMergeMove *move = action.mergeMove;
                    NSInteger srcR = move.sourceIndex / kAMBoardCols + 1;
                    NSInteger srcC = move.sourceIndex % kAMBoardCols + 1;
                    NSInteger dstR = move.destinationIndex / kAMBoardCols + 1;
                    NSInteger dstC = move.destinationIndex % kAMBoardCols + 1;
                    NSString *dragMsg = [NSString stringWithFormat:@"%@ (%ld,%ld)->(%ld,%ld)",
                                         move.isCobwebUnlock ? @"Unlock" : @"Merge",
                                         (long)srcR, (long)srcC, (long)dstR, (long)dstC];

                    AMQALogAppend([NSString stringWithFormat:@"ACTION %@ | scan=%.1fms | fps=%.1f | E=%ld I=%ld",
                                   dragMsg, scanResult.analysisDurationMs, fpsNow,
                                   (long)scanResult.emptyCount, (long)scanResult.itemCount]);

                    [self.floatingMenu updateWithStatusText:dragMsg
                                                mergedCount:self.analyzer.mergedCount
                                                ordersCount:self.analyzer.ordersCompletedCount
                                               genTapsCount:genTotalNow
                                               blockedCount:self.analyzer.antiLoopBlockCount
                                                        fps:fpsNow
                                                 scanResult:scanResult];

                    [[AMTouchSimulator sharedSimulator] performDragFromPoint:move.sourcePoint
                                                                     toPoint:move.destinationPoint
                                                                    duration:0.26
                                                                  completion:^(BOOL completed) {
                        (void)completed;
                        self.cycleInProgress = NO;
                        if (!self.isRunning || self.sessionToken != token) return;
                        [self scheduleNextCycleWithDelay:self.scanDelay token:token];
                    }];
                    return;
                }

                NSString *tapLabel = action.reason ?: @"Tap";
                if (action.type == AMActionTapGenerator && action.targetCellIndex >= 0) {
                    NSInteger r = action.targetCellIndex / kAMBoardCols + 1;
                    NSInteger c = action.targetCellIndex % kAMBoardCols + 1;
                    tapLabel = [NSString stringWithFormat:@"Tap Gen (%ld,%ld)", (long)r, (long)c];
                }

                AMQALogAppend([NSString stringWithFormat:@"ACTION %@ (%.0f,%.0f) | scan=%.1fms | fps=%.1f | E=%ld",
                               tapLabel, action.targetPoint.x, action.targetPoint.y,
                               scanResult.analysisDurationMs, fpsNow, (long)scanResult.emptyCount]);

                [self.floatingMenu updateWithStatusText:tapLabel
                                            mergedCount:self.analyzer.mergedCount
                                            ordersCount:self.analyzer.ordersCompletedCount
                                           genTapsCount:genTotalNow
                                           blockedCount:self.analyzer.antiLoopBlockCount
                                                    fps:fpsNow
                                             scanResult:scanResult];

                [[AMTouchSimulator sharedSimulator] performTapAtPoint:action.targetPoint completion:^(BOOL completed) {
                    (void)completed;
                    self.cycleInProgress = NO;
                    if (!self.isRunning || self.sessionToken != token) return;
                    [self scheduleNextCycleWithDelay:self.scanDelay token:token];
                }];
            });
        });
    }];
}

#pragma mark - AMFloatingMenuDelegate

- (void)floatingMenuDidToggleRunning:(BOOL)isRunning {
    self.sessionToken++;
    self.isRunning = isRunning;
    NSUInteger genTotal = self.analyzer.generatorTapsCount + self.directSpamTapCount;

    if (isRunning) {
        self.cycleInProgress = NO;
        AMQALogAppend([NSString stringWithFormat:@"SESSION START | mode=%ld | delay=%.2fs | spamIdx=%ld",
                       (long)self.analyzer.autoPlayMode, self.scanDelay, (long)self.lockedSpamCellIndex]);
        [self.floatingMenu updateWithStatusText:@"Starting..."
                                    mergedCount:self.analyzer.mergedCount
                                    ordersCount:self.analyzer.ordersCompletedCount
                                   genTapsCount:genTotal
                                   blockedCount:self.analyzer.antiLoopBlockCount
                                            fps:atomic_load(&sMeasuredFPS)
                                     scanResult:nil];
        [self runSingleCycleWithToken:self.sessionToken];
    } else {
        self.cycleInProgress = NO;
        [[AMTouchSimulator sharedSimulator] cancelCurrentDrag];
        AMQALogAppend([NSString stringWithFormat:@"SESSION STOP | merged=%lu orders=%lu genTaps=%lu blk=%lu",
                       (unsigned long)self.analyzer.mergedCount,
                       (unsigned long)self.analyzer.ordersCompletedCount,
                       (unsigned long)genTotal,
                       (unsigned long)self.analyzer.antiLoopBlockCount]);
        [self.floatingMenu updateWithStatusText:@"Stopped"
                                    mergedCount:self.analyzer.mergedCount
                                    ordersCount:self.analyzer.ordersCompletedCount
                                   genTapsCount:genTotal
                                   blockedCount:self.analyzer.antiLoopBlockCount
                                            fps:atomic_load(&sMeasuredFPS)
                                     scanResult:nil];
    }
}

- (void)floatingMenuDidChangeDelay:(NSTimeInterval)delaySeconds {
    self.scanDelay = delaySeconds;
}

- (void)floatingMenuDidChangeMode:(AMAutoPlayMode)mode {
    self.analyzer.autoPlayMode = mode;
    NSString *modeName = @"MergeOnly";
    if (mode == AMAutoPlayModeFullAuto) {
        modeName = @"FullAuto";
    } else if (mode == AMAutoPlayModeSpamCell) {
        modeName = @"SpamCell";
    }
    AMQALogAppend([NSString stringWithFormat:@"MODE SWITCH -> %@", modeName]);
}

- (void)floatingMenuDidSelectSpamCellIndex:(NSInteger)cellIndex {
    self.lockedSpamCellIndex = cellIndex;
    self.analyzer.autoPlayMode = AMAutoPlayModeSpamCell;
    NSInteger r = cellIndex / kAMBoardCols + 1;
    NSInteger c = cellIndex % kAMBoardCols + 1;
    AMQALogAppend([NSString stringWithFormat:@"SPAM TARGET SELECTED (%ld,%ld) idx=%ld",
                   (long)r, (long)c, (long)cellIndex]);

    if (self.isRunning) {
        self.sessionToken++;
        self.cycleInProgress = NO;
        [[AMTouchSimulator sharedSimulator] cancelCurrentDrag];
        [self runSingleCycleWithToken:self.sessionToken];
    }
}

- (void)floatingMenuDidChangeBoardTopRatio:(CGFloat)topRatio cellAspectScale:(CGFloat)aspectScale {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setDouble:(double)topRatio forKey:@"AMBoardTopRatio"];
    [defaults setDouble:(double)aspectScale forKey:@"AMCellAspectScale"];
    AMQALogAppend([NSString stringWithFormat:@"GRID TUNE topY=%.3f aspectScale=%.2f", topRatio, aspectScale]);
}

- (void)floatingMenuDidRequestResetBlacklist {
    [self.analyzer resetAntiLoopHistory];
    AMQALogAppend(@"ANTI-LOOP & COOLDOWN RESET");
    [self.floatingMenu updateWithStatusText:@"Anti-loop cleared"
                                mergedCount:self.analyzer.mergedCount
                                ordersCount:self.analyzer.ordersCompletedCount
                               genTapsCount:(self.analyzer.generatorTapsCount + self.directSpamTapCount)
                               blockedCount:self.analyzer.antiLoopBlockCount
                                        fps:atomic_load(&sMeasuredFPS)
                                 scanResult:nil];
}

- (void)floatingMenuDidRequestQACheck {
    [self captureGameScreenWithCompletion:^(UIImage * _Nullable image, CGSize viewportSize, BOOL usedMetal) {
        if (!image || !image.CGImage) {
            [self.floatingMenu updateQABannerText:@"QA CHECK FAIL: Cannot capture game frame"];
            AMQALogAppend(@"QA CHECK FAIL: no capture image");
            return;
        }
        CGImageRef cgImage = CGImageRetain(image.CGImage);
        dispatch_async(self.analysisQueue, ^{
            AMBoardScanResult *res = [self.analyzer analyzeCGImage:cgImage viewportSize:viewportSize];
            CGImageRelease(cgImage);

            CGRect boardRect = [self.analyzer boardRectForViewportSize:viewportSize];
            CGFloat cw = boardRect.size.width / (CGFloat)kAMBoardCols;
            CGFloat ch = boardRect.size.height / (CGFloat)kAMBoardRows;
            BOOL geometryOK = ((NSInteger)res.cells.count == kAMBoardCellCount && viewportSize.width > 100 && viewportSize.height > 100);
            NSString *summary = [NSString stringWithFormat:@"QA %@ | %@ | Cell:%.1fx%.1f | FPS:%.0f\nE:%ld I:%ld G:%ld W:%ld B:%ld Ord:%d",
                                 geometryOK ? @"PASS" : @"FAIL",
                                 usedMetal ? @"Metal" : @"UIKit",
                                 cw,
                                 ch,
                                 atomic_load(&sMeasuredFPS),
                                 (long)res.emptyCount,
                                 (long)res.itemCount,
                                 (long)res.generatorCount,
                                 (long)res.cobwebCount,
                                 (long)res.bubbleCount,
                                 res.orderReadyDetected ? 1 : 0];
            AMQALogAppend(summary);
            [self.floatingMenu updateQABannerText:summary];
        });
    }];
}

@end

#pragma mark - Tweak Constructor

static BOOL sDidScheduleInitialMenu = NO;

static void AMTriggerDelayedMenuSetup(void) {
    if (sDidScheduleInitialMenu) {
        [[AMAutoMergeController sharedController] setupMenuIfNeeded];
        return;
    }
    sDidScheduleInitialMenu = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[AMAutoMergeController sharedController] setupMenuIfNeeded];
    });
}

%ctor {
    sMetalCaptureLockQueue = dispatch_queue_create("com.automerge.metal.lock", DISPATCH_QUEUE_SERIAL);
    sQALogQueue = dispatch_queue_create("com.automerge.qa.log", DISPATCH_QUEUE_SERIAL);

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        AMTriggerDelayedMenuSetup();
    }];

    [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        AMTriggerDelayedMenuSetup();
    }];
}
