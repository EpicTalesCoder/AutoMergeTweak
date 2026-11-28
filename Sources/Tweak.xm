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

#pragma mark - Metal Frame Capture Support

static atomic_bool sMetalCaptureRequested = ATOMIC_VAR_INIT(false);
static __weak CAMetalLayer *sLastMetalLayer = nil;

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
        _floatingMenu = [[AMFloatingMenuController alloc] initWithDelegate:self];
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

- (void)captureGameScreenWithCompletion:(void (^)(UIImage * _Nullable image, CGSize viewportSize))completion {
    UIWindow *gameWindow = [[AMTouchSimulator sharedSimulator] activeGameWindow];
    if (!gameWindow) {
        completion(nil, CGSizeZero);
        return;
    }

    CGSize viewportSize = gameWindow.bounds.size;
    CAMetalLayer *metalLayer = sLastMetalLayer;

    if (metalLayer != nil && orig_commit != NULL) {
        __block BOOL finished = NO;
        void (^finishOnce)(UIImage * _Nullable) = ^(UIImage * _Nullable img) {
            if (finished) return;
            finished = YES;
            UIImage *finalImage = img ?: [self captureUIKitWindowFallback:gameWindow];
            completion(finalImage, viewportSize);
        };

        dispatch_sync(sMetalCaptureLockQueue, ^{
            sPendingMetalCallback = ^(UIImage * _Nullable metalImg) {
                finishOnce(metalImg);
            };
        });
        atomic_store(&sMetalCaptureRequested, true);

        // Nếu game đang tạm dừng render Metal quá 180ms, tự động fallback sang UIKit snapshot
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!finished) {
                atomic_store(&sMetalCaptureRequested, false);
                dispatch_sync(sMetalCaptureLockQueue, ^{
                    sPendingMetalCallback = nil;
                });
                finishOnce(nil);
            }
        });
        return;
    }

    UIImage *fallbackImg = [self captureUIKitWindowFallback:gameWindow];
    completion(fallbackImg, viewportSize);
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

    [self.floatingMenu updateWithStatusText:@"Scanning board..."
                                mergedCount:self.analyzer.mergedCount
                               blockedCount:self.analyzer.antiLoopBlockCount
                                 scanResult:nil];

    [self captureGameScreenWithCompletion:^(UIImage * _Nullable image, CGSize viewportSize) {
        if (!self.isRunning || self.sessionToken != token) {
            self.cycleInProgress = NO;
            return;
        }

        if (!image || !image.CGImage) {
            self.cycleInProgress = NO;
            [self.floatingMenu updateWithStatusText:@"Waiting for frame..."
                                        mergedCount:self.analyzer.mergedCount
                                       blockedCount:self.analyzer.antiLoopBlockCount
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

                AMMergeMove *move = scanResult.suggestedMove;
                if (!move) {
                    self.cycleInProgress = NO;
                    NSString *msg = scanResult.previousDragSwappedOrBlocked
                        ? @"Anti-loop skipped • No pairs"
                        : [NSString stringWithFormat:@"No pairs (%ld items)", (long)scanResult.itemCount];
                    [self.floatingMenu updateWithStatusText:msg
                                                mergedCount:self.analyzer.mergedCount
                                               blockedCount:self.analyzer.antiLoopBlockCount
                                                 scanResult:scanResult];
                    [self scheduleNextCycleWithDelay:MAX(0.35, self.scanDelay) token:token];
                    return;
                }

                NSInteger srcR = move.sourceIndex / kAMBoardCols + 1;
                NSInteger srcC = move.sourceIndex % kAMBoardCols + 1;
                NSInteger dstR = move.destinationIndex / kAMBoardCols + 1;
                NSInteger dstC = move.destinationIndex % kAMBoardCols + 1;
                NSString *dragMsg = [NSString stringWithFormat:@"Drag (%ld,%ld)→(%ld,%ld)",
                                     (long)srcR, (long)srcC, (long)dstR, (long)dstC];

                [self.floatingMenu updateWithStatusText:dragMsg
                                            mergedCount:self.analyzer.mergedCount
                                           blockedCount:self.analyzer.antiLoopBlockCount
                                             scanResult:scanResult];

                // Lưu thông tin cặp kéo để chu kỳ sau kiểm tra có bị swap/đứng yên hay không
                [self.analyzer recordAttemptedMove:move fromScanResult:scanResult];

                [[AMTouchSimulator sharedSimulator] performDragFromPoint:move.sourcePoint
                                                                 toPoint:move.destinationPoint
                                                                duration:0.26
                                                              completion:^(BOOL completed) {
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

    if (isRunning) {
        self.cycleInProgress = NO;
        [self.floatingMenu updateWithStatusText:@"Starting..."
                                    mergedCount:self.analyzer.mergedCount
                                   blockedCount:self.analyzer.antiLoopBlockCount
                                     scanResult:nil];
        [self runSingleCycleWithToken:self.sessionToken];
    } else {
        self.cycleInProgress = NO;
        [[AMTouchSimulator sharedSimulator] cancelCurrentDrag];
        [self.floatingMenu updateWithStatusText:@"Stopped"
                                    mergedCount:self.analyzer.mergedCount
                                   blockedCount:self.analyzer.antiLoopBlockCount
                                     scanResult:nil];
    }
}

- (void)floatingMenuDidChangeDelay:(NSTimeInterval)delaySeconds {
    self.scanDelay = delaySeconds;
}

- (void)floatingMenuDidRequestResetBlacklist {
    [self.analyzer resetAntiLoopHistory];
    [self.floatingMenu updateWithStatusText:@"Anti-loop cleared"
                                mergedCount:self.analyzer.mergedCount
                               blockedCount:self.analyzer.antiLoopBlockCount
                                 scanResult:nil];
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
