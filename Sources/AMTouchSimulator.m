#import "AMTouchSimulator.h"
#import <dlfcn.h>
#import <mach/mach_time.h>
#include <stdbool.h>

#ifdef __LP64__
typedef double AMIOHIDFloat;
#else
typedef float AMIOHIDFloat;
#endif

typedef CFTypeRef (*AM_IOHIDEventCreateDigitizerFingerEventFn)(
    CFAllocatorRef allocator,
    uint64_t timeStamp,
    uint32_t index,
    uint32_t identity,
    uint32_t eventMask,
    AMIOHIDFloat x,
    AMIOHIDFloat y,
    AMIOHIDFloat z,
    AMIOHIDFloat tipPressure,
    AMIOHIDFloat twist,
    Boolean range,
    Boolean touch,
    uint32_t options
);

typedef void (*AM_IOHIDEventSetIntegerValueFn)(CFTypeRef event, uint32_t field, int32_t value);

static const uint32_t kAMIOHIDDigitizerEventRange    = (1u << 0);
static const uint32_t kAMIOHIDDigitizerEventTouch    = (1u << 1);
static const uint32_t kAMIOHIDDigitizerEventPosition = (1u << 2);
static const uint32_t kAMIOHIDFieldDigitizerIsDisplayIntegrated = 0xB0019u;

@interface UITouch (AMPrivateTouchAdditions)
- (void)setWindow:(UIWindow *)window;
- (void)setView:(UIView *)view;
- (void)setTapCount:(NSUInteger)tapCount;
- (void)setIsTap:(BOOL)isTap;
- (void)setPhase:(UITouchPhase)phase;
- (void)setTimestamp:(NSTimeInterval)timestamp;
- (void)_setLocationInWindow:(CGPoint)location resetPrevious:(BOOL)resetPrevious;
- (void)_setIsFirstTouchForView:(BOOL)firstTouch;
- (void)_setPathIndex:(uint8_t)index;
- (void)_setPathIdentity:(uint8_t)identity;
- (void)_setEdgeType:(NSInteger)edgeType;
- (void)_setEdgeAim:(NSUInteger)edgeAim;
- (void)_setType:(NSInteger)type;
- (void)_setHidEvent:(CFTypeRef)hidEvent;
@end

@interface UIEvent (AMPrivateEventAdditions)
- (void)_clearTouches;
- (void)_addTouch:(UITouch *)touch forDelayedDelivery:(BOOL)delayed;
- (void)_setHIDEvent:(CFTypeRef)hidEvent;
@end

@interface UIApplication (AMPrivateAppAdditions)
- (UIEvent *)_touchesEvent;
@end

@interface AMTouchSimulator ()

@property (nonatomic, strong, nullable) UITouch *activeTouch;
@property (nonatomic, weak, nullable) UIWindow *activeTargetWindow;
@property (nonatomic, strong, nullable) dispatch_source_t stepTimer;
@property (nonatomic, copy, nullable) void (^pendingCompletion)(BOOL completed);
@property (nonatomic, assign, readwrite) BOOL isDragging;
@property (nonatomic, assign) NSUInteger dragSessionToken;

@end

@implementation AMTouchSimulator {
    AM_IOHIDEventCreateDigitizerFingerEventFn _createFingerEventFn;
    AM_IOHIDEventSetIntegerValueFn _setIntValueFn;
}

+ (instancetype)sharedSimulator {
    static AMTouchSimulator *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AMTouchSimulator alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _visualPreApproachDuration = 0.07;
        [self loadIOKitSymbolsIfAvailable];
    }
    return self;
}

- (void)emitVisualPhase:(AMVisualTouchPhase)phase point:(CGPoint)point destinationPoint:(CGPoint)destinationPoint {
    void (^handler)(AMVisualTouchPhase, CGPoint, CGPoint) = self.visualTouchHandler;
    if (!handler) return;
    if ([NSThread isMainThread]) {
        handler(phase, point, destinationPoint);
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            handler(phase, point, destinationPoint);
        });
    }
}

- (BOOL)isBusy {
    return self.isDragging;
}

- (void)loadIOKitSymbolsIfAvailable {
    void *iokitHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (iokitHandle) {
        _createFingerEventFn = (AM_IOHIDEventCreateDigitizerFingerEventFn)dlsym(iokitHandle, "IOHIDEventCreateDigitizerFingerEvent");
        _setIntValueFn = (AM_IOHIDEventSetIntegerValueFn)dlsym(iokitHandle, "IOHIDEventSetIntegerValue");
    }
}

- (nullable UIWindow *)activeGameWindow {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindow *fallbackWindow = nil;

    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            if (windowScene.activationState != UISceneActivationStateForegroundActive &&
                windowScene.activationState != UISceneActivationStateForegroundInactive) {
                continue;
            }
            for (UIWindow *window in windowScene.windows) {
                if (window == self.ignoredWindow) continue;
                if (window.hidden || window.alpha < 0.01) continue;
                if (window.isKeyWindow) return window;
                if (!fallbackWindow || window.windowLevel < fallbackWindow.windowLevel) {
                    fallbackWindow = window;
                }
            }
        }
    }

    for (UIWindow *window in app.windows) {
        if (window == self.ignoredWindow) continue;
        if (window.hidden || window.alpha < 0.01) continue;
        if (window.isKeyWindow) return window;
        if (!fallbackWindow) fallbackWindow = window;
    }

    return fallbackWindow;
}

- (CFTypeRef)createHIDEventForPoint:(CGPoint)point
                           inWindow:(UIWindow *)window
                              phase:(UITouchPhase)phase {
    if (!_createFingerEventFn || !window) return NULL;

    CGSize boundsSize = window.bounds.size;
    AMIOHIDFloat normX = (boundsSize.width > 1.0) ? (AMIOHIDFloat)(point.x / boundsSize.width) : 0.0;
    AMIOHIDFloat normY = (boundsSize.height > 1.0) ? (AMIOHIDFloat)(point.y / boundsSize.height) : 0.0;

    uint32_t eventMask = 0;
    Boolean inRange = true;
    Boolean isTouching = true;
    AMIOHIDFloat pressure = 1.0;

    switch (phase) {
        case UITouchPhaseBegan:
            eventMask = kAMIOHIDDigitizerEventRange | kAMIOHIDDigitizerEventTouch | kAMIOHIDDigitizerEventPosition;
            inRange = true;
            isTouching = true;
            pressure = 1.0;
            break;
        case UITouchPhaseMoved:
            eventMask = kAMIOHIDDigitizerEventPosition;
            inRange = true;
            isTouching = true;
            pressure = 1.0;
            break;
        case UITouchPhaseStationary:
            eventMask = 0;
            inRange = true;
            isTouching = true;
            pressure = 1.0;
            break;
        case UITouchPhaseEnded:
        case UITouchPhaseCancelled:
        default:
            eventMask = kAMIOHIDDigitizerEventRange | kAMIOHIDDigitizerEventTouch;
            inRange = false;
            isTouching = false;
            pressure = 0.0;
            break;
    }

    CFTypeRef hidEvent = _createFingerEventFn(
        kCFAllocatorDefault,
        mach_absolute_time(),
        1,
        2,
        eventMask,
        normX,
        normY,
        0.0,
        pressure,
        0.0,
        inRange,
        isTouching,
        0
    );

    if (hidEvent && _setIntValueFn) {
        _setIntValueFn(hidEvent, kAMIOHIDFieldDigitizerIsDisplayIntegrated, 1);
    }

    return hidEvent;
}

- (nullable UITouch *)createTouchAtPoint:(CGPoint)point inWindow:(UIWindow *)window tapCount:(NSUInteger)tapCount {
    if (!window) return nil;

    UIView *hitView = [window hitTest:point withEvent:nil];
    if (!hitView) {
        hitView = window;
    }

    UITouch *touch = [[UITouch alloc] init];
    if (!touch) return nil;

    NSTimeInterval now = [[NSProcessInfo processInfo] systemUptime];
    if ([touch respondsToSelector:@selector(setWindow:)]) {
        [touch setWindow:window];
    }
    if ([touch respondsToSelector:@selector(setView:)]) {
        [touch setView:hitView];
    }
    if ([touch respondsToSelector:@selector(setTapCount:)]) {
        [touch setTapCount:tapCount];
    }
    if ([touch respondsToSelector:@selector(setIsTap:)]) {
        [touch setIsTap:YES];
    }
    if ([touch respondsToSelector:@selector(_setPathIndex:)]) {
        [touch _setPathIndex:1];
    }
    if ([touch respondsToSelector:@selector(_setPathIdentity:)]) {
        [touch _setPathIdentity:2];
    }
    if ([touch respondsToSelector:@selector(_setEdgeType:)]) {
        [touch _setEdgeType:0];
    }
    if ([touch respondsToSelector:@selector(_setEdgeAim:)]) {
        [touch _setEdgeAim:0];
    }
    if ([touch respondsToSelector:@selector(_setType:)]) {
        [touch _setType:0];
    }
    if ([touch respondsToSelector:@selector(_setIsFirstTouchForView:)]) {
        [touch _setIsFirstTouchForView:YES];
    }
    if ([touch respondsToSelector:@selector(_setLocationInWindow:resetPrevious:)]) {
        [touch _setLocationInWindow:point resetPrevious:YES];
    }
    if ([touch respondsToSelector:@selector(setTimestamp:)]) {
        [touch setTimestamp:now];
    }
    if ([touch respondsToSelector:@selector(setPhase:)]) {
        [touch setPhase:UITouchPhaseBegan];
    }

    return touch;
}

- (void)updateTouch:(UITouch *)touch
          toPoint:(CGPoint)point
         inWindow:(UIWindow *)window
            phase:(UITouchPhase)phase
       preserveTap:(BOOL)preserveTap {
    if (!touch || !window) return;

    NSTimeInterval now = [[NSProcessInfo processInfo] systemUptime];
    if (phase != UITouchPhaseBegan) {
        if ([touch respondsToSelector:@selector(_setIsFirstTouchForView:)]) {
            [touch _setIsFirstTouchForView:NO];
        }
        if ([touch respondsToSelector:@selector(setIsTap:)]) {
            [touch setIsTap:preserveTap];
        }
        if ([touch respondsToSelector:@selector(_setLocationInWindow:resetPrevious:)]) {
            [touch _setLocationInWindow:point resetPrevious:NO];
        }
        if ([touch respondsToSelector:@selector(setTimestamp:)]) {
            [touch setTimestamp:now];
        }
        if ([touch respondsToSelector:@selector(setPhase:)]) {
            [touch setPhase:phase];
        }
    }

    CFTypeRef hidEvent = [self createHIDEventForPoint:point inWindow:window phase:phase];
    if (hidEvent && [touch respondsToSelector:@selector(_setHidEvent:)]) {
        [touch _setHidEvent:hidEvent];
    }

    [self dispatchTouch:touch phase:phase hidEvent:hidEvent];

    if (hidEvent) {
        CFRelease(hidEvent);
    }
}

- (void)dispatchTouch:(UITouch *)touch phase:(UITouchPhase)phase hidEvent:(CFTypeRef)hidEvent {
    UIApplication *app = [UIApplication sharedApplication];
    @try {
        UIEvent *event = nil;
        if ([app respondsToSelector:@selector(_touchesEvent)]) {
            event = [app _touchesEvent];
        }

        if (event &&
            [event respondsToSelector:@selector(_clearTouches)] &&
            [event respondsToSelector:@selector(_addTouch:forDelayedDelivery:)]) {
            [event _clearTouches];
            [event _addTouch:touch forDelayedDelivery:NO];
            if (hidEvent && [event respondsToSelector:@selector(_setHIDEvent:)]) {
                [event _setHIDEvent:hidEvent];
            }
            [app sendEvent:event];
            return;
        }

        UIView *targetView = touch.view ?: touch.window;
        if (!targetView) return;
        NSSet<UITouch *> *touches = [NSSet setWithObject:touch];
        switch (phase) {
            case UITouchPhaseBegan:
                [targetView touchesBegan:touches withEvent:event];
                break;
            case UITouchPhaseMoved:
                [targetView touchesMoved:touches withEvent:event];
                break;
            case UITouchPhaseEnded:
                [targetView touchesEnded:touches withEvent:event];
                break;
            case UITouchPhaseCancelled:
                [targetView touchesCancelled:touches withEvent:event];
                break;
            default:
                break;
        }
    } @catch (NSException *exception) {
        NSLog(@"[AutoMerge] Touch dispatch exception: %@", exception);
    }
}

- (void)stopStepTimer {
    if (self.stepTimer) {
        dispatch_source_cancel(self.stepTimer);
        self.stepTimer = nil;
    }
}

- (void)cancelCurrentDrag {
    dispatch_block_t work = ^{
        self.dragSessionToken++;
        [self stopStepTimer];

        if (self.activeTouch && self.activeTargetWindow) {
            CGPoint currentLoc = [self.activeTouch locationInView:self.activeTargetWindow];
            [self updateTouch:self.activeTouch
                      toPoint:currentLoc
                     inWindow:self.activeTargetWindow
                        phase:UITouchPhaseCancelled
                  preserveTap:NO];
            [self emitVisualPhase:AMVisualTouchPhaseCancelled point:currentLoc destinationPoint:currentLoc];
        } else {
            [self emitVisualPhase:AMVisualTouchPhaseCancelled point:CGPointZero destinationPoint:CGPointZero];
        }

        self.activeTouch = nil;
        self.activeTargetWindow = nil;
        self.isDragging = NO;

        void (^cb)(BOOL) = self.pendingCompletion;
        self.pendingCompletion = nil;
        if (cb) {
            cb(NO);
        }
    };

    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_async(dispatch_get_main_queue(), work);
    }
}

- (void)performTapAtPoint:(CGPoint)point
               tapCount:(NSUInteger)tapCount
             completion:(nullable void (^)(BOOL completed))completion {
    dispatch_block_t tapBlock = ^{
        if (self.isDragging) {
            [self cancelCurrentDrag];
        }

        UIWindow *targetWindow = [self activeGameWindow];
        if (!targetWindow) {
            if (completion) completion(NO);
            return;
        }

        self.dragSessionToken++;
        NSUInteger currentToken = self.dragSessionToken;

        self.isDragging = YES;
        self.activeTouch = nil;
        self.activeTargetWindow = targetWindow;
        self.pendingCompletion = completion;

        NSTimeInterval leadIn = (tapCount <= 1) ? MAX(0.0, MIN(self.visualPreApproachDuration, 0.14)) : 0.0;

        void (^executeTap)(void) = ^{
            if (self.dragSessionToken != currentToken || !self.isDragging) return;
            UIWindow *winNow = self.activeTargetWindow ?: [self activeGameWindow];
            UITouch *touch = winNow ? [self createTouchAtPoint:point inWindow:winNow tapCount:tapCount] : nil;
            if (!touch) {
                self.isDragging = NO;
                self.activeTargetWindow = nil;
                void (^cb)(BOOL) = self.pendingCompletion;
                self.pendingCompletion = nil;
                [self emitVisualPhase:AMVisualTouchPhaseCancelled point:point destinationPoint:point];
                if (cb) cb(NO);
                return;
            }

            self.activeTouch = touch;
            [self emitVisualPhase:AMVisualTouchPhaseTapDown point:point destinationPoint:point];
            [self updateTouch:touch toPoint:point inWindow:winNow phase:UITouchPhaseBegan preserveTap:YES];

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.045 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (self.dragSessionToken != currentToken || !self.isDragging) return;

                [self updateTouch:touch toPoint:point inWindow:winNow phase:UITouchPhaseEnded preserveTap:YES];
                [self emitVisualPhase:AMVisualTouchPhaseEnded point:point destinationPoint:point];

                self.activeTouch = nil;
                self.activeTargetWindow = nil;
                self.isDragging = NO;

                void (^cb)(BOOL) = self.pendingCompletion;
                self.pendingCompletion = nil;
                if (cb) {
                    cb(YES);
                }
            });
        };

        if (leadIn > 0.005) {
            [self emitVisualPhase:AMVisualTouchPhasePrepareTap point:point destinationPoint:point];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(leadIn * NSEC_PER_SEC)), dispatch_get_main_queue(), executeTap);
        } else {
            executeTap();
        }
    };

    if ([NSThread isMainThread]) {
        tapBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), tapBlock);
    }
}

- (void)performTapAtPoint:(CGPoint)point
               completion:(nullable void (^)(BOOL completed))completion {
    [self performTapAtPoint:point tapCount:1 completion:completion];
}

- (void)performDoubleTapAtPoint:(CGPoint)point
                     completion:(nullable void (^)(BOOL completed))completion {
    __weak typeof(self) weakSelf = self;
    [self performTapAtPoint:point tapCount:1 completion:^(BOOL firstDone) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!firstDone || !strongSelf) {
            if (completion) completion(NO);
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.09 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [strongSelf performTapAtPoint:point tapCount:2 completion:completion];
        });
    }];
}

- (void)performDragInternalFromPoint:(CGPoint)startPoint
                             toPoint:(CGPoint)endPoint
                            duration:(NSTimeInterval)duration
                          pickupHold:(NSTimeInterval)pickupHold
                            dropHold:(NSTimeInterval)dropHold
                          completion:(nullable void (^)(BOOL completed))completion {
    dispatch_block_t startBlock = ^{
        if (self.isDragging) {
            [self cancelCurrentDrag];
        }

        UIWindow *targetWindow = [self activeGameWindow];
        if (!targetWindow) {
            if (completion) completion(NO);
            return;
        }

        self.dragSessionToken++;
        NSUInteger currentToken = self.dragSessionToken;

        self.isDragging = YES;
        self.activeTouch = nil;
        self.activeTargetWindow = targetWindow;
        self.pendingCompletion = completion;

        NSTimeInterval leadIn = MAX(0.0, MIN(self.visualPreApproachDuration, 0.14));

        void (^beginDrag)(void) = ^{
            if (self.dragSessionToken != currentToken || !self.isDragging) return;
            UIWindow *winNow = self.activeTargetWindow ?: [self activeGameWindow];
            UITouch *touch = winNow ? [self createTouchAtPoint:startPoint inWindow:winNow tapCount:1] : nil;
            if (!touch) {
                self.isDragging = NO;
                self.activeTargetWindow = nil;
                void (^cb)(BOOL) = self.pendingCompletion;
                self.pendingCompletion = nil;
                [self emitVisualPhase:AMVisualTouchPhaseCancelled point:startPoint destinationPoint:endPoint];
                if (cb) cb(NO);
                return;
            }

            self.activeTouch = touch;
            [self emitVisualPhase:AMVisualTouchPhaseTapDown point:startPoint destinationPoint:endPoint];
            [self updateTouch:touch toPoint:startPoint inWindow:winNow phase:UITouchPhaseBegan preserveTap:NO];

            NSTimeInterval clampedDuration = MAX(0.14, MIN(duration, 1.2));
            NSTimeInterval moveDuration = MAX(0.06, clampedDuration - pickupHold - dropHold);
            const NSUInteger totalMoveSteps = 14;
            NSTimeInterval stepInterval = moveDuration / (double)totalMoveSteps;

            __block NSUInteger currentStep = 0;

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(pickupHold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (self.dragSessionToken != currentToken || !self.isDragging) return;

                dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
                self.stepTimer = timer;
                uint64_t intervalNs = (uint64_t)MAX(0.008 * NSEC_PER_SEC, stepInterval * NSEC_PER_SEC);
                dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), intervalNs, (uint64_t)(2 * NSEC_PER_MSEC));

                __weak typeof(self) weakSelf = self;
                dispatch_source_set_event_handler(timer, ^{
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (!strongSelf || strongSelf.dragSessionToken != currentToken || !strongSelf.isDragging) {
                        return;
                    }

                    currentStep++;
                    double t = (double)currentStep / (double)totalMoveSteps;
                    if (t > 1.0) t = 1.0;

                    double eased = t * t * (3.0 - 2.0 * t);
                    CGPoint nextPoint = CGPointMake(
                        startPoint.x + (endPoint.x - startPoint.x) * eased,
                        startPoint.y + (endPoint.y - startPoint.y) * eased
                    );

                    [strongSelf updateTouch:touch toPoint:nextPoint inWindow:winNow phase:UITouchPhaseMoved preserveTap:NO];
                    [strongSelf emitVisualPhase:AMVisualTouchPhaseDragMove point:nextPoint destinationPoint:endPoint];

                    if (currentStep >= totalMoveSteps) {
                        [strongSelf stopStepTimer];

                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(dropHold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            if (strongSelf.dragSessionToken != currentToken || !strongSelf.isDragging) return;

                            [strongSelf updateTouch:touch toPoint:endPoint inWindow:winNow phase:UITouchPhaseEnded preserveTap:NO];
                            [strongSelf emitVisualPhase:AMVisualTouchPhaseEnded point:endPoint destinationPoint:endPoint];

                            strongSelf.activeTouch = nil;
                            strongSelf.activeTargetWindow = nil;
                            strongSelf.isDragging = NO;

                            void (^cb)(BOOL) = strongSelf.pendingCompletion;
                            strongSelf.pendingCompletion = nil;
                            if (cb) {
                                cb(YES);
                            }
                        });
                    }
                });

                dispatch_resume(timer);
            });
        };

        [self emitVisualPhase:AMVisualTouchPhasePrepareDrag point:startPoint destinationPoint:endPoint];
        if (leadIn > 0.005) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(leadIn * NSEC_PER_SEC)), dispatch_get_main_queue(), beginDrag);
        } else {
            beginDrag();
        }
    };

    if ([NSThread isMainThread]) {
        startBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), startBlock);
    }
}

- (void)performDragFromPoint:(CGPoint)startPoint
                     toPoint:(CGPoint)endPoint
                    duration:(NSTimeInterval)duration
                  completion:(nullable void (^)(BOOL completed))completion {
    [self performDragInternalFromPoint:startPoint
                               toPoint:endPoint
                              duration:duration
                            pickupHold:0.045
                              dropHold:0.045
                            completion:completion];
}

- (void)performSwipeFromPoint:(CGPoint)startPoint
                      toPoint:(CGPoint)endPoint
                     duration:(NSTimeInterval)duration
                   completion:(nullable void (^)(BOOL completed))completion {
    [self performDragInternalFromPoint:startPoint
                               toPoint:endPoint
                              duration:duration
                            pickupHold:0.015
                              dropHold:0.015
                            completion:completion];
}

@end
