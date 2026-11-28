#import <UIKit/UIKit.h>
#import "AMBoardAnalyzer.h"

NS_ASSUME_NONNULL_BEGIN

@protocol AMFloatingMenuDelegate <NSObject>
- (void)floatingMenuDidToggleRunning:(BOOL)isRunning;
- (void)floatingMenuDidChangeDelay:(NSTimeInterval)delaySeconds;
- (void)floatingMenuDidRequestResetBlacklist;
@end

@interface AMOverlayWindow : UIWindow
@end

@interface AMFloatingMenuController : NSObject

@property (nonatomic, weak, nullable) id<AMFloatingMenuDelegate> delegate;
@property (nonatomic, strong, readonly) AMOverlayWindow *overlayWindow;

@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, assign) NSTimeInterval scanDelay;
@property (nonatomic, assign) BOOL showDebugGrid;

- (instancetype)initWithDelegate:(nullable id<AMFloatingMenuDelegate>)delegate;
- (void)attachAndShowIfNeeded;
- (void)updateWithStatusText:(NSString *)statusText
                 mergedCount:(NSUInteger)mergedCount
                blockedCount:(NSUInteger)blockedCount
                  scanResult:(nullable AMBoardScanResult *)scanResult;

@end

NS_ASSUME_NONNULL_END
