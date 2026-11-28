#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AMTouchSimulator : NSObject

+ (instancetype)sharedSimulator;

/// Window của menu nổi (sẽ bị bỏ qua khi tìm UIWindow của game và hit-test)
@property (nonatomic, weak, nullable) UIWindow *ignoredWindow;

/// Trạng thái đang thực hiện thao tác kéo thả
@property (nonatomic, readonly) BOOL isDragging;

/// Tìm UIWindow chính đang hiển thị của game (hỗ trợ iOS 13+ connectedScenes và các bản cũ hơn)
- (nullable UIWindow *)activeGameWindow;

/// Giả lập thao tác chạm và kéo mượt mà từ startPoint tới endPoint (tọa độ point trong activeGameWindow)
- (void)performDragFromPoint:(CGPoint)startPoint
                     toPoint:(CGPoint)endPoint
                    duration:(NSTimeInterval)duration
                  completion:(nullable void (^)(BOOL completed))completion;

/// Hủy thao tác kéo hiện tại (gửi UITouchPhaseCancelled nếu đang giữ ngón tay giả)
- (void)cancelCurrentDrag;

@end

NS_ASSUME_NONNULL_END
