#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AMTouchSimulator : NSObject

+ (instancetype)sharedSimulator;

/// Window của menu nổi (sẽ bị bỏ qua khi tìm UIWindow của game và hit-test)
@property (nonatomic, weak, nullable) UIWindow *ignoredWindow;

/// Trạng thái đang thực hiện thao tác chạm / kéo thả
@property (nonatomic, readonly) BOOL isDragging;
@property (nonatomic, readonly) BOOL isBusy;

/// Tìm UIWindow chính đang hiển thị của game (hỗ trợ iOS 13+ connectedScenes và các bản cũ hơn)
- (nullable UIWindow *)activeGameWindow;

/// Giả lập chạm đơn tại point (tọa độ point trong activeGameWindow)
- (void)performTapAtPoint:(CGPoint)point
               completion:(nullable void (^)(BOOL completed))completion;

/// Giả lập chạm đúp tại point (dùng thu thập coin/energy hoặc mở rương)
- (void)performDoubleTapAtPoint:(CGPoint)point
                     completion:(nullable void (^)(BOOL completed))completion;

/// Giả lập thao tác chạm và kéo mượt mà từ startPoint tới endPoint (tọa độ point trong activeGameWindow)
- (void)performDragFromPoint:(CGPoint)startPoint
                     toPoint:(CGPoint)endPoint
                    duration:(NSTimeInterval)duration
                  completion:(nullable void (^)(BOOL completed))completion;

/// Giả lập thao tác vuốt nhanh (ví dụ cuộn thanh đơn hàng)
- (void)performSwipeFromPoint:(CGPoint)startPoint
                      toPoint:(CGPoint)endPoint
                     duration:(NSTimeInterval)duration
                   completion:(nullable void (^)(BOOL completed))completion;

/// Hủy thao tác cảm ứng hiện tại (gửi UITouchPhaseCancelled nếu đang giữ ngón tay giả)
- (void)cancelCurrentDrag;

@end

NS_ASSUME_NONNULL_END
