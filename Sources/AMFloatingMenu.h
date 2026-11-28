#import <UIKit/UIKit.h>
#import "AMBoardAnalyzer.h"

NS_ASSUME_NONNULL_BEGIN

@protocol AMFloatingMenuDelegate <NSObject>
- (void)floatingMenuDidToggleRunning:(BOOL)isRunning;
- (void)floatingMenuDidChangeDelay:(NSTimeInterval)delaySeconds;
- (void)floatingMenuDidChangeMode:(AMAutoPlayMode)mode;
- (void)floatingMenuDidRequestResetBlacklist;
- (void)floatingMenuDidRequestQACheck;
@end

@interface AMOverlayWindow : UIWindow
@end

@interface AMFloatingMenuController : NSObject

@property (nonatomic, weak, nullable) id<AMFloatingMenuDelegate> delegate;
@property (nonatomic, strong, readonly) AMOverlayWindow *overlayWindow;

@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, assign) NSTimeInterval scanDelay;
@property (nonatomic, assign) AMAutoPlayMode autoPlayMode;
@property (nonatomic, assign) BOOL showDebugGrid;
@property (nonatomic, assign) BOOL showQAHud;

- (instancetype)initWithDelegate:(nullable id<AMFloatingMenuDelegate>)delegate;
- (void)attachAndShowIfNeeded;
- (void)updateWithStatusText:(NSString *)statusText
                 mergedCount:(NSUInteger)mergedCount
                 ordersCount:(NSUInteger)ordersCount
                genTapsCount:(NSUInteger)genTapsCount
                blockedCount:(NSUInteger)blockedCount
                         fps:(double)fps
                  scanResult:(nullable AMBoardScanResult *)scanResult;
- (void)updateQABannerText:(NSString *)bannerText;

@end

NS_ASSUME_NONNULL_END
