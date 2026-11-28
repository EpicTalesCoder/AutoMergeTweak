#import <UIKit/UIKit.h>
#import "AMBoardAnalyzer.h"
#import "AMTouchSimulator.h"

NS_ASSUME_NONNULL_BEGIN

@protocol AMFloatingMenuDelegate <NSObject>
- (void)floatingMenuDidToggleRunning:(BOOL)isRunning;
- (void)floatingMenuDidChangeDelay:(NSTimeInterval)delaySeconds;
- (void)floatingMenuDidChangeMode:(AMAutoPlayMode)mode;
- (void)floatingMenuDidSelectSpamCellIndex:(NSInteger)cellIndex;
- (void)floatingMenuDidChangeBoardTopRatio:(CGFloat)topRatio cellAspectScale:(CGFloat)aspectScale;
- (void)floatingMenuDidRequestResetBlacklist;
- (void)floatingMenuDidRequestQACheck;
@end

@interface AMOverlayWindow : UIWindow
@end

@interface AMFloatingMenuController : NSObject

@property (nonatomic, weak, nullable) id<AMFloatingMenuDelegate> delegate;
@property (nonatomic, weak, nullable) AMBoardAnalyzer *analyzer;
@property (nonatomic, strong, readonly) AMOverlayWindow *overlayWindow;

@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, assign) NSTimeInterval scanDelay;
@property (nonatomic, assign) AMAutoPlayMode autoPlayMode;
@property (nonatomic, assign) NSInteger lockedSpamCellIndex;
@property (nonatomic, assign) BOOL showDebugGrid;
@property (nonatomic, assign) BOOL showQAHud;

- (instancetype)initWithDelegate:(nullable id<AMFloatingMenuDelegate>)delegate;
- (void)attachAndShowIfNeeded;
- (void)enterSpamCellPickerMode;
- (void)handleVisualTouchPhase:(AMVisualTouchPhase)phase
                         point:(CGPoint)point
              destinationPoint:(CGPoint)destinationPoint;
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
