#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AMVisualTouchPhase) {
    AMVisualTouchPhasePrepareTap = 0,
    AMVisualTouchPhaseTapDown = 1,
    AMVisualTouchPhasePrepareDrag = 2,
    AMVisualTouchPhaseDragMove = 3,
    AMVisualTouchPhaseEnded = 4,
    AMVisualTouchPhaseCancelled = 5
};

/// Điều khiển giả lập chạm, double tap, vuốt và kéo thả mượt mà (UIKit + IOHIDEvent fallback)
@interface AMTouchSimulator : NSObject

+ (instancetype)sharedSimulator;

@property (nonatomic, assign, readonly) BOOL isDragging;
@property (nonatomic, assign, readonly) BOOL isBusy;

/// Cửa sổ overlay của menu nổi (sẽ bị bỏ qua khi tìm UIWindow của game)
@property (nonatomic, weak, nullable) UIWindow *ignoredWindow;

/// Thời gian tay mèo lướt tới trước khi chạm xuống (giúp nhìn rõ "sẽ click / sẽ swipe")
@property (nonatomic, assign) NSTimeInterval visualPreApproachDuration;

/// Callback cập nhật hiệu ứng tay mèo đồng bộ từng pha chạm/vuốt trên màn hình
@property (nonatomic, copy, nullable) void (^visualTouchHandler)(AMVisualTouchPhase phase, CGPoint point, CGPoint destinationPoint);

- (nullable UIWindow *)activeGameWindow;

- (void)performTapAtPoint:(CGPoint)point
               completion:(nullable void (^)(BOOL completed))completion;

- (void)performDoubleTapAtPoint:(CGPoint)point
                     completion:(nullable void (^)(BOOL completed))completion;

- (void)performDragFromPoint:(CGPoint)startPoint
                     toPoint:(CGPoint)endPoint
                    duration:(NSTimeInterval)duration
                  completion:(nullable void (^)(BOOL completed))completion;

- (void)performSwipeFromPoint:(CGPoint)startPoint
                      toPoint:(CGPoint)endPoint
                     duration:(NSTimeInterval)duration
                   completion:(nullable void (^)(BOOL completed))completion;

- (void)cancelCurrentDrag;

@end

NS_ASSUME_NONNULL_END
