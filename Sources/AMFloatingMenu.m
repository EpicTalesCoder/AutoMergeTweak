#import "AMFloatingMenu.h"
#import "AMCatAssets.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

@implementation AMOverlayWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hitView = [super hitTest:point withEvent:event];
    if (!hitView || hitView == self || hitView == self.rootViewController.view) {
        return nil;
    }
    return hitView;
}

@end

@interface AMGridOverlayView : UIView
@property (nonatomic, weak, nullable) AMBoardAnalyzer *analyzer;
@property (nonatomic, strong, nullable) AMBoardScanResult *scanResult;
@property (nonatomic, assign) CGRect boardRectRatios;
@property (nonatomic, assign) NSInteger lockedSpamCellIndex;
@end

@implementation AMGridOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        _boardRectRatios = CGRectMake(0.015, 0.262, 0.970, 0.585);
        _lockedSpamCellIndex = -1;
    }
    return self;
}

- (CGRect)resolvedBoardRect {
    if (self.analyzer) {
        return [self.analyzer boardRectForViewportSize:self.bounds.size];
    }
    if (self.bounds.size.width > self.bounds.size.height) {
        CGFloat y = self.bounds.size.height * MAX(0.06, MIN(0.25, self.boardRectRatios.origin.y * 0.55));
        CGFloat ch = (self.bounds.size.height * 0.80) / (CGFloat)kAMBoardRows;
        CGFloat bw = ch * (CGFloat)kAMBoardCols;
        return CGRectMake((self.bounds.size.width - bw) * 0.5, y, bw, ch * (CGFloat)kAMBoardRows);
    }
    CGFloat bw = self.bounds.size.width * self.boardRectRatios.size.width;
    CGFloat cellW = bw / (CGFloat)kAMBoardCols;
    return CGRectMake(
        self.bounds.size.width * self.boardRectRatios.origin.x,
        self.bounds.size.height * self.boardRectRatios.origin.y,
        bw,
        cellW * (CGFloat)kAMBoardRows
    );
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    // Vùng Order Bar phía trên bàn cờ (y: 13%..25.5%)
    CGRect orderBand = CGRectMake(
        self.bounds.size.width * 0.04,
        self.bounds.size.height * 0.13,
        self.bounds.size.width * 0.92,
        self.bounds.size.height * 0.125
    );
    CGContextSaveGState(ctx);
    CGFloat dash[] = {4.0, 4.0};
    CGContextSetLineDash(ctx, 0, dash, 2);
    CGContextSetStrokeColorWithColor(ctx, [[UIColor systemYellowColor] colorWithAlphaComponent:0.55].CGColor);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextStrokeRect(ctx, orderBand);
    CGContextRestoreGState(ctx);

    CGRect boardRect = [self resolvedBoardRect];

    // Khung bao bàn cờ 7x9 (tỉ lệ 1:1 chuẩn từng ô)
    CGContextSetStrokeColorWithColor(ctx, [[UIColor cyanColor] colorWithAlphaComponent:0.90].CGColor);
    CGContextSetLineWidth(ctx, 1.6);
    CGContextStrokeRect(ctx, boardRect);

    CGFloat cw = boardRect.size.width / (CGFloat)kAMBoardCols;
    CGFloat ch = boardRect.size.height / (CGFloat)kAMBoardRows;

    if (self.scanResult && (NSInteger)self.scanResult.cells.count == kAMBoardCellCount) {
        for (AMBoardCellInfo *cell in self.scanResult.cells) {
            UIColor *color = [UIColor colorWithWhite:0.65 alpha:0.35];
            switch (cell.status) {
                case AMCellStatusItem:
                    color = [UIColor colorWithRed:0.18 green:0.85 blue:0.45 alpha:0.60];
                    break;
                case AMCellStatusGenerator:
                    color = [UIColor colorWithRed:1.0 green:0.84 blue:0.10 alpha:0.92];
                    break;
                case AMCellStatusGeneratorCooldown:
                    color = [UIColor colorWithRed:1.0 green:0.52 blue:0.10 alpha:0.78];
                    break;
                case AMCellStatusCobweb:
                    color = [UIColor colorWithRed:0.70 green:0.40 blue:1.0 alpha:0.80];
                    break;
                case AMCellStatusBubble:
                    color = [UIColor colorWithRed:0.25 green:0.82 blue:1.0 alpha:0.80];
                    break;
                case AMCellStatusLocked:
                case AMCellStatusImmobile:
                    color = [UIColor colorWithRed:0.95 green:0.25 blue:0.25 alpha:0.75];
                    break;
                case AMCellStatusEmpty:
                default:
                    color = [UIColor colorWithWhite:0.55 alpha:0.22];
                    break;
            }
            CGContextSetStrokeColorWithColor(ctx, color.CGColor);
            CGContextSetLineWidth(ctx, (cell.status == AMCellStatusGenerator) ? 2.0 : 1.2);
            CGContextStrokeRect(ctx, CGRectInset(cell.rectInPoints, 1.5, 1.5));
        }

        AMGameplayAction *action = self.scanResult.recommendedAction;
        if (action.type == AMActionMergeDrag && action.mergeMove) {
            UIColor *lineColor = action.mergeMove.isCobwebUnlock ? [UIColor systemPurpleColor] : [UIColor systemTealColor];
            CGContextSetStrokeColorWithColor(ctx, lineColor.CGColor);
            CGContextSetLineWidth(ctx, 2.5);
            CGContextMoveToPoint(ctx, action.mergeMove.sourcePoint.x, action.mergeMove.sourcePoint.y);
            CGContextAddLineToPoint(ctx, action.mergeMove.destinationPoint.x, action.mergeMove.destinationPoint.y);
            CGContextStrokePath(ctx);
        } else if (action.type == AMActionTapOrder || action.type == AMActionTapGenerator || action.type == AMActionTapPopup) {
            CGContextSetStrokeColorWithColor(ctx, [UIColor systemGreenColor].CGColor);
            CGContextSetLineWidth(ctx, 2.5);
            CGContextStrokeEllipseInRect(ctx, CGRectMake(action.targetPoint.x - 14.0, action.targetPoint.y - 14.0, 28.0, 28.0));
        }
    } else {
        CGContextSetStrokeColorWithColor(ctx, [[UIColor cyanColor] colorWithAlphaComponent:0.52].CGColor);
        CGContextSetLineWidth(ctx, 0.9);
        for (NSInteger r = 0; r < kAMBoardRows; r++) {
            for (NSInteger c = 0; c < kAMBoardCols; c++) {
                CGRect cellRect = CGRectMake(boardRect.origin.x + c * cw, boardRect.origin.y + r * ch, cw, ch);
                CGContextStrokeRect(ctx, cellRect);
            }
        }
    }

    // Highlight ô tia sét đang được khóa để Spam
    if (self.lockedSpamCellIndex >= 0 && self.lockedSpamCellIndex < kAMBoardCellCount) {
        NSInteger lr = self.lockedSpamCellIndex / kAMBoardCols;
        NSInteger lc = self.lockedSpamCellIndex % kAMBoardCols;
        CGRect targetRect = (self.scanResult && (NSInteger)self.scanResult.cells.count == kAMBoardCellCount)
            ? self.scanResult.cells[(NSUInteger)self.lockedSpamCellIndex].rectInPoints
            : CGRectMake(boardRect.origin.x + lc * cw, boardRect.origin.y + lr * ch, cw, ch);

        CGRect insetTarget = CGRectInset(targetRect, 2.0, 2.0);
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:1.0 green:0.78 blue:0.08 alpha:0.24].CGColor);
        CGContextFillRect(ctx, insetTarget);
        CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithRed:1.0 green:0.86 blue:0.12 alpha:1.0].CGColor);
        CGContextSetLineWidth(ctx, 3.0);
        CGContextStrokeRect(ctx, insetTarget);

        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentCenter;
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont boldSystemFontOfSize:13.0],
            NSForegroundColorAttributeName: [UIColor yellowColor],
            NSParagraphStyleAttributeName: ps
        };
        NSString *badgeText = [NSString stringWithFormat:@"⚡%ld,%ld", (long)(lr + 1), (long)(lc + 1)];
        [badgeText drawInRect:CGRectMake(insetTarget.origin.x, CGRectGetMidY(insetTarget) - 8.0, insetTarget.size.width, 18.0) withAttributes:attrs];
    }
}

@end

@interface AMFloatingRootViewController : UIViewController
@property (nonatomic, copy, nullable) void (^onLayoutChange)(void);
@end

@implementation AMFloatingRootViewController
- (BOOL)prefersStatusBarHidden {
    return YES;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.onLayoutChange) {
        self.onLayoutChange();
    }
}
@end

@interface AMFloatingMenuController ()

@property (nonatomic, strong, readwrite) AMOverlayWindow *overlayWindow;
@property (nonatomic, strong) UIView *rootCanvas;
@property (nonatomic, strong) AMGridOverlayView *gridOverlayView;
@property (nonatomic, strong) UILabel *qaHudLabel;

@property (nonatomic, strong) UIView *targetPickerOverlayView;
@property (nonatomic, strong) UILabel *pickerHintLabel;

@property (nonatomic, strong) CAShapeLayer *pawDragTrailLayer;
@property (nonatomic, strong) UIImageView *catPawImageView;
@property (nonatomic, assign) NSUInteger pawHideToken;
@property (nonatomic, assign) BOOL lastVisualWasDrag;

@property (nonatomic, strong) UIView *floatingContainer;
@property (nonatomic, strong) UIButton *mainToggleButton;
@property (nonatomic, strong) UIImageView *catAvatarImageView;
@property (nonatomic, strong) UIButton *boltPickButton;
@property (nonatomic, strong) UIButton *settingsBadgeButton;
@property (nonatomic, strong) UILabel *miniCountLabel;

@property (nonatomic, strong) UIView *panelView;
@property (nonatomic, strong) UILabel *panelStatusLabel;
@property (nonatomic, strong) UIButton *panelStartStopButton;
@property (nonatomic, strong) UISegmentedControl *modeSegmentedControl;
@property (nonatomic, strong) UILabel *delayValueLabel;
@property (nonatomic, strong) UISlider *delaySlider;
@property (nonatomic, strong) UILabel *statsLabel;
@property (nonatomic, strong) UIButton *gridToggleButton;
@property (nonatomic, strong) UIButton *qaHudToggleButton;
@property (nonatomic, strong) UIButton *pickSpamCellButton;
@property (nonatomic, strong) UIButton *resetLoopButton;
@property (nonatomic, strong) UILabel *gridTuneLabel;
@property (nonatomic, strong) UIButton *qaCheckButton;

@property (nonatomic, assign) BOOL panelExpanded;
@property (nonatomic, assign) BOOL pickerActive;

@end

@implementation AMFloatingMenuController

- (instancetype)initWithDelegate:(nullable id<AMFloatingMenuDelegate>)delegate {
    self = [super init];
    if (self) {
        _delegate = delegate;
        _scanDelay = 0.50;
        _autoPlayMode = AMAutoPlayModeMergeOnly;
        _lockedSpamCellIndex = -1;
        _isRunning = NO;
        _showDebugGrid = NO;
        _showQAHud = NO;
        _panelExpanded = NO;
        _pickerActive = NO;
    }
    return self;
}

- (void)setAnalyzer:(nullable AMBoardAnalyzer *)analyzer {
    _analyzer = analyzer;
    if (self.gridOverlayView) {
        self.gridOverlayView.analyzer = analyzer;
        [self.gridOverlayView setNeedsDisplay];
    }
    [self updateGridTuneLabel];
}

- (nullable UIWindowScene *)activeForegroundWindowScene API_AVAILABLE(ios(13.0)) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive ||
            ws.activationState == UISceneActivationStateForegroundInactive) {
            return ws;
        }
    }
    return nil;
}

- (void)attachAndShowIfNeeded {
    if (self.overlayWindow) {
        if (@available(iOS 13.0, *)) {
            if (!self.overlayWindow.windowScene) {
                UIWindowScene *scene = [self activeForegroundWindowScene];
                if (scene) {
                    self.overlayWindow.windowScene = scene;
                }
            }
        }
        self.overlayWindow.hidden = NO;
        return;
    }

    AMOverlayWindow *window = nil;
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = [self activeForegroundWindowScene];
        if (scene) {
            window = [[AMOverlayWindow alloc] initWithWindowScene:scene];
        }
    }
    if (!window) {
        window = [[AMOverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    window.windowLevel = UIWindowLevelAlert + 100.0;
    window.backgroundColor = [UIColor clearColor];

    AMFloatingRootViewController *vc = [[AMFloatingRootViewController alloc] init];
    vc.view.backgroundColor = [UIColor clearColor];
    __weak typeof(self) weakSelf = self;
    vc.onLayoutChange = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf handleViewportLayoutChange];
    };
    window.rootViewController = vc;
    window.hidden = NO;

    self.overlayWindow = window;
    self.rootCanvas = vc.view;

    [self buildUI];
    [self refreshAppearance];
}

- (void)handleViewportLayoutChange {
    if (!self.rootCanvas || !self.floatingContainer) return;
    CGRect bounds = self.rootCanvas.bounds;
    if (bounds.size.width < 20.0 || bounds.size.height < 20.0) return;

    UIEdgeInsets safe = UIEdgeInsetsZero;
    if (@available(iOS 11.0, *)) {
        safe = self.rootCanvas.safeAreaInsets;
    }

    CGFloat halfW = self.floatingContainer.bounds.size.width * 0.5;
    CGFloat halfH = self.floatingContainer.bounds.size.height * 0.5;
    CGPoint center = self.floatingContainer.center;
    center.x = MAX(safe.left + halfW + 4.0, MIN(center.x, bounds.size.width - safe.right - halfW - 4.0));
    center.y = MAX(safe.top + halfH + 4.0, MIN(center.y, bounds.size.height - safe.bottom - halfH - 4.0));
    self.floatingContainer.center = center;

    if (self.pawDragTrailLayer) {
        self.pawDragTrailLayer.frame = bounds;
    }
    if (self.panelExpanded) {
        [self repositionPanelNearFloatingButton];
    }
    if (self.gridOverlayView) {
        [self.gridOverlayView setNeedsDisplay];
    }
}

- (void)buildUI {
    CGRect bounds = self.rootCanvas.bounds;

    // 1. Lớp vẽ lưới debug 7x9 + Order bar (không nhận cảm ứng)
    self.gridOverlayView = [[AMGridOverlayView alloc] initWithFrame:bounds];
    self.gridOverlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.gridOverlayView.analyzer = self.analyzer;
    self.gridOverlayView.lockedSpamCellIndex = self.lockedSpamCellIndex;
    self.gridOverlayView.hidden = YES;
    [self.rootCanvas addSubview:self.gridOverlayView];

    // 1a. Overlay chọn nhanh ô tia sét khi chạm nút ⚡
    self.targetPickerOverlayView = [[UIView alloc] initWithFrame:bounds];
    self.targetPickerOverlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.targetPickerOverlayView.backgroundColor = [UIColor colorWithRed:0.04 green:0.08 blue:0.16 alpha:0.20];
    self.targetPickerOverlayView.hidden = YES;
    [self.rootCanvas addSubview:self.targetPickerOverlayView];

    UITapGestureRecognizer *pickTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handlePickerOverlayTap:)];
    [self.targetPickerOverlayView addGestureRecognizer:pickTap];

    self.pickerHintLabel = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 52.0, bounds.size.width - 84.0, 42.0)];
    self.pickerHintLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.pickerHintLabel.backgroundColor = [UIColor colorWithRed:0.12 green:0.14 blue:0.20 alpha:0.94];
    self.pickerHintLabel.textColor = [UIColor colorWithRed:1.0 green:0.86 blue:0.25 alpha:1.0];
    self.pickerHintLabel.font = [UIFont boldSystemFontOfSize:11.5];
    self.pickerHintLabel.numberOfLines = 2;
    self.pickerHintLabel.textAlignment = NSTextAlignmentCenter;
    self.pickerHintLabel.layer.cornerRadius = 10.0;
    self.pickerHintLabel.layer.masksToBounds = YES;
    self.pickerHintLabel.layer.borderWidth = 1.2;
    self.pickerHintLabel.layer.borderColor = [UIColor colorWithRed:1.0 green:0.80 blue:0.15 alpha:0.85].CGColor;
    self.pickerHintLabel.text = @"⚡ Chạm vào 1 ô tia sét trên bàn cờ để Auto Spam\n(Chạm ngoài lưới để hủy)";
    [self.targetPickerOverlayView addSubview:self.pickerHintLabel];

    UIButton *cancelPickerBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    cancelPickerBtn.frame = CGRectMake(bounds.size.width - 64.0, 52.0, 52.0, 42.0);
    cancelPickerBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    cancelPickerBtn.backgroundColor = [UIColor colorWithRed:0.78 green:0.22 blue:0.22 alpha:0.94];
    cancelPickerBtn.layer.cornerRadius = 10.0;
    cancelPickerBtn.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    [cancelPickerBtn setTitle:@"Hủy" forState:UIControlStateNormal];
    [cancelPickerBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [cancelPickerBtn addTarget:self action:@selector(exitSpamCellPickerMode) forControlEvents:UIControlEventTouchUpInside];
    [self.targetPickerOverlayView addSubview:cancelPickerBtn];

    // 1b. Đường dẫn swipe & tay mèo giả lập thao tác (không chặn cảm ứng)
    self.pawDragTrailLayer = [CAShapeLayer layer];
    self.pawDragTrailLayer.frame = bounds;
    self.pawDragTrailLayer.fillColor = [UIColor clearColor].CGColor;
    self.pawDragTrailLayer.strokeColor = [UIColor colorWithRed:1.0 green:0.48 blue:0.72 alpha:0.86].CGColor;
    self.pawDragTrailLayer.lineWidth = 3.5;
    self.pawDragTrailLayer.lineCap = kCALineCapRound;
    self.pawDragTrailLayer.lineDashPattern = @[@6, @5];
    self.pawDragTrailLayer.hidden = YES;
    [self.rootCanvas.layer addSublayer:self.pawDragTrailLayer];

    UIImage *catPawImg = AMLoadEmbeddedCatPawImage();
    self.catPawImageView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 56.0, 56.0)];
    self.catPawImageView.image = catPawImg;
    self.catPawImageView.contentMode = UIViewContentModeScaleAspectFit;
    self.catPawImageView.userInteractionEnabled = NO;
    self.catPawImageView.layer.anchorPoint = CGPointMake(kAMCatPawHotspotX, kAMCatPawHotspotY);
    self.catPawImageView.layer.shadowColor = [UIColor blackColor].CGColor;
    self.catPawImageView.layer.shadowOpacity = 0.32;
    self.catPawImageView.layer.shadowRadius = 4.0;
    self.catPawImageView.layer.shadowOffset = CGSizeMake(0.0, 4.0);
    self.catPawImageView.hidden = YES;
    self.catPawImageView.alpha = 0.0;
    [self.rootCanvas addSubview:self.catPawImageView];

    // 1c. QA Telemetry HUD banner ở cạnh trên
    self.qaHudLabel = [[UILabel alloc] initWithFrame:CGRectMake(12.0, 46.0, bounds.size.width - 24.0, 36.0)];
    self.qaHudLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.qaHudLabel.backgroundColor = [UIColor colorWithRed:0.05 green:0.07 blue:0.10 alpha:0.84];
    self.qaHudLabel.textColor = [UIColor colorWithRed:0.55 green:0.96 blue:0.75 alpha:1.0];
    self.qaHudLabel.font = [UIFont monospacedSystemFontOfSize:10.0 weight:UIFontWeightMedium];
    self.qaHudLabel.numberOfLines = 2;
    self.qaHudLabel.textAlignment = NSTextAlignmentCenter;
    self.qaHudLabel.layer.cornerRadius = 8.0;
    self.qaHudLabel.layer.masksToBounds = YES;
    self.qaHudLabel.layer.borderWidth = 0.8;
    self.qaHudLabel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
    self.qaHudLabel.userInteractionEnabled = NO;
    self.qaHudLabel.text = @"QA HUD • Ready";
    self.qaHudLabel.hidden = YES;
    [self.rootCanvas addSubview:self.qaHudLabel];

    // 2. Nút tròn nổi hình mặt mèo kích cỡ bong bóng chat (+ nút ⚡ chọn nhanh ô spam & nút ⚙ cài đặt)
    CGFloat btnSize = 56.0;
    CGFloat startX = bounds.size.width - btnSize - 20.0;
    CGFloat startY = MAX(96.0, bounds.size.height * 0.20);

    self.floatingContainer = [[UIView alloc] initWithFrame:CGRectMake(startX, startY, btnSize + 14.0, btnSize + 16.0)];
    self.floatingContainer.backgroundColor = [UIColor clearColor];
    [self.rootCanvas addSubview:self.floatingContainer];

    self.mainToggleButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.mainToggleButton.frame = CGRectMake(7.0, 6.0, btnSize, btnSize);
    self.mainToggleButton.backgroundColor = [UIColor colorWithRed:1.0 green:0.94 blue:0.82 alpha:0.98];
    self.mainToggleButton.layer.cornerRadius = btnSize * 0.5;
    self.mainToggleButton.layer.borderWidth = 2.4;
    self.mainToggleButton.layer.shadowColor = [UIColor blackColor].CGColor;
    self.mainToggleButton.layer.shadowOffset = CGSizeMake(0, 3);
    self.mainToggleButton.layer.shadowOpacity = 0.45;
    self.mainToggleButton.layer.shadowRadius = 5.0;
    [self.mainToggleButton addTarget:self action:@selector(handleMainButtonTap) forControlEvents:UIControlEventTouchUpInside];
    [self.floatingContainer addSubview:self.mainToggleButton];

    self.catAvatarImageView = [[UIImageView alloc] initWithFrame:self.mainToggleButton.bounds];
    self.catAvatarImageView.image = AMLoadEmbeddedCatBubbleImage();
    self.catAvatarImageView.contentMode = UIViewContentModeScaleAspectFill;
    self.catAvatarImageView.layer.cornerRadius = btnSize * 0.5;
    self.catAvatarImageView.clipsToBounds = YES;
    self.catAvatarImageView.userInteractionEnabled = NO;
    [self.mainToggleButton addSubview:self.catAvatarImageView];

    self.miniCountLabel = [[UILabel alloc] initWithFrame:CGRectMake(7.0, 6.0 + btnSize - 10.0, btnSize, 15.0)];
    self.miniCountLabel.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.90];
    self.miniCountLabel.textColor = [UIColor whiteColor];
    self.miniCountLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.0 weight:UIFontWeightBold];
    self.miniCountLabel.textAlignment = NSTextAlignmentCenter;
    self.miniCountLabel.layer.cornerRadius = 7.5;
    self.miniCountLabel.layer.masksToBounds = YES;
    self.miniCountLabel.layer.borderWidth = 0.8;
    self.miniCountLabel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
    self.miniCountLabel.text = @"OFF";
    self.miniCountLabel.userInteractionEnabled = NO;
    [self.floatingContainer addSubview:self.miniCountLabel];

    self.boltPickButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.boltPickButton.frame = CGRectMake(0.0, 0.0, 26.0, 26.0);
    self.boltPickButton.layer.cornerRadius = 13.0;
    self.boltPickButton.backgroundColor = [UIColor colorWithRed:0.20 green:0.18 blue:0.12 alpha:0.95];
    self.boltPickButton.layer.borderWidth = 1.2;
    self.boltPickButton.layer.borderColor = [UIColor colorWithRed:1.0 green:0.82 blue:0.22 alpha:0.85].CGColor;
    [self.boltPickButton setTitle:@"⚡" forState:UIControlStateNormal];
    self.boltPickButton.titleLabel.font = [UIFont systemFontOfSize:13.0];
    [self.boltPickButton addTarget:self action:@selector(handleBoltPickButtonTap) forControlEvents:UIControlEventTouchUpInside];
    [self.floatingContainer addSubview:self.boltPickButton];

    self.settingsBadgeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.settingsBadgeButton.frame = CGRectMake(btnSize - 11.0, 0.0, 26.0, 26.0);
    self.settingsBadgeButton.layer.cornerRadius = 13.0;
    self.settingsBadgeButton.backgroundColor = [UIColor colorWithRed:0.16 green:0.18 blue:0.24 alpha:0.95];
    self.settingsBadgeButton.layer.borderWidth = 1.2;
    self.settingsBadgeButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    [self.settingsBadgeButton setTitle:@"⚙" forState:UIControlStateNormal];
    self.settingsBadgeButton.titleLabel.font = [UIFont systemFontOfSize:13.0];
    [self.settingsBadgeButton addTarget:self action:@selector(handleSettingsBadgeTap) forControlEvents:UIControlEventTouchUpInside];
    [self.floatingContainer addSubview:self.settingsBadgeButton];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleFloatingPan:)];
    [self.floatingContainer addGestureRecognizer:pan];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.45;
    [self.mainToggleButton addGestureRecognizer:longPress];

    // 3. Panel điều khiển tốc độ, Mode, Spam ⚡ & Căn chỉnh Grid
    CGFloat panelW = 260.0;
    CGFloat panelH = 358.0;
    self.panelView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, panelW, panelH)];
    self.panelView.backgroundColor = [UIColor colorWithRed:0.09 green:0.11 blue:0.15 alpha:0.94];
    self.panelView.layer.cornerRadius = 14.0;
    self.panelView.layer.borderWidth = 1.0;
    self.panelView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    self.panelView.layer.shadowColor = [UIColor blackColor].CGColor;
    self.panelView.layer.shadowOpacity = 0.5;
    self.panelView.layer.shadowRadius = 10.0;
    self.panelView.layer.shadowOffset = CGSizeMake(0, 4);
    self.panelView.hidden = YES;
    [self.rootCanvas addSubview:self.panelView];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 10, 185, 20)];
    titleLabel.text = @"TravelTown QA Bot";
    titleLabel.textColor = [UIColor whiteColor];
    titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    [self.panelView addSubview:titleLabel];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    closeBtn.frame = CGRectMake(panelW - 34, 6, 26, 26);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor colorWithWhite:0.78 alpha:1.0] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    [closeBtn addTarget:self action:@selector(handleSettingsBadgeTap) forControlEvents:UIControlEventTouchUpInside];
    [self.panelView addSubview:closeBtn];

    self.panelStatusLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 32, panelW - 24, 16)];
    self.panelStatusLabel.text = @"Status: Ready";
    self.panelStatusLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    self.panelStatusLabel.font = [UIFont systemFontOfSize:11.0];
    [self.panelView addSubview:self.panelStatusLabel];

    self.panelStartStopButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.panelStartStopButton.frame = CGRectMake(12, 54, panelW - 24, 34);
    self.panelStartStopButton.layer.cornerRadius = 8.0;
    self.panelStartStopButton.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    [self.panelStartStopButton addTarget:self action:@selector(handleMainButtonTap) forControlEvents:UIControlEventTouchUpInside];
    [self.panelView addSubview:self.panelStartStopButton];

    self.modeSegmentedControl = [[UISegmentedControl alloc] initWithItems:@[@"Merge", @"Full Auto", @"Spam ⚡"]];
    self.modeSegmentedControl.frame = CGRectMake(12, 94, panelW - 24, 28);
    self.modeSegmentedControl.selectedSegmentIndex = (NSInteger)self.autoPlayMode;
    self.modeSegmentedControl.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    if (@available(iOS 13.0, *)) {
        self.modeSegmentedControl.selectedSegmentTintColor = [UIColor colorWithRed:0.18 green:0.56 blue:0.86 alpha:1.0];
    }
    [self.modeSegmentedControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor], NSFontAttributeName: [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold]} forState:UIControlStateNormal];
    [self.modeSegmentedControl addTarget:self action:@selector(handleModeChanged:) forControlEvents:UIControlEventValueChanged];
    [self.panelView addSubview:self.modeSegmentedControl];

    self.delayValueLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 128, panelW - 24, 16)];
    self.delayValueLabel.textColor = [UIColor whiteColor];
    self.delayValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightMedium];
    self.delayValueLabel.text = [NSString stringWithFormat:@"Delay giữa thao tác: %.2fs", self.scanDelay];
    [self.panelView addSubview:self.delayValueLabel];

    UIButton *minusBtn = [self createMiniStepButtonWithTitle:@"−" frame:CGRectMake(12, 148, 28, 28) action:@selector(handleDecreaseDelay)];
    [self.panelView addSubview:minusBtn];

    self.delaySlider = [[UISlider alloc] initWithFrame:CGRectMake(46, 147, panelW - 92, 30)];
    self.delaySlider.minimumValue = 0.08f;
    self.delaySlider.maximumValue = 2.00f;
    self.delaySlider.value = (float)self.scanDelay;
    self.delaySlider.minimumTrackTintColor = [UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1.0];
    [self.delaySlider addTarget:self action:@selector(handleSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.panelView addSubview:self.delaySlider];

    UIButton *plusBtn = [self createMiniStepButtonWithTitle:@"+" frame:CGRectMake(panelW - 40, 148, 28, 28) action:@selector(handleIncreaseDelay)];
    [self.panelView addSubview:plusBtn];

    self.statsLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 182, panelW - 24, 16)];
    self.statsLabel.textColor = [UIColor colorWithRed:0.62 green:0.84 blue:1.0 alpha:1.0];
    self.statsLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    self.statsLabel.text = @"M:0 • Ord:0 • Gen:0 • Blk:0";
    [self.panelView addSubview:self.statsLabel];

    CGFloat halfBtnW = (panelW - 30) * 0.5;
    self.gridToggleButton = [self createActionButtonWithTitle:@"Grid: OFF" frame:CGRectMake(12, 204, halfBtnW, 28) action:@selector(handleGridToggle)];
    [self.panelView addSubview:self.gridToggleButton];

    self.qaHudToggleButton = [self createActionButtonWithTitle:@"QA HUD: OFF" frame:CGRectMake(18 + halfBtnW, 204, halfBtnW, 28) action:@selector(handleQAHudToggle)];
    [self.panelView addSubview:self.qaHudToggleButton];

    self.pickSpamCellButton = [self createActionButtonWithTitle:@"Chọn ô ⚡" frame:CGRectMake(12, 238, halfBtnW, 28) action:@selector(enterSpamCellPickerMode)];
    self.pickSpamCellButton.backgroundColor = [UIColor colorWithRed:0.72 green:0.52 blue:0.08 alpha:0.85];
    [self.panelView addSubview:self.pickSpamCellButton];

    self.resetLoopButton = [self createActionButtonWithTitle:@"Reset Loop" frame:CGRectMake(18 + halfBtnW, 238, halfBtnW, 28) action:@selector(handleResetLoop)];
    [self.panelView addSubview:self.resetLoopButton];

    self.gridTuneLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 272, panelW - 24, 14)];
    self.gridTuneLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    self.gridTuneLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightMedium];
    self.gridTuneLabel.text = @"Grid Y: 0.262 • Cell H: 1.00x";
    [self.panelView addSubview:self.gridTuneLabel];

    CGFloat tuneW = (panelW - 24 - 18) * 0.25;
    [self.panelView addSubview:[self createActionButtonWithTitle:@"Y−" frame:CGRectMake(12, 290, tuneW, 26) action:@selector(handleGridTopUp)]];
    [self.panelView addSubview:[self createActionButtonWithTitle:@"Y+" frame:CGRectMake(12 + tuneW + 6, 290, tuneW, 26) action:@selector(handleGridTopDown)]];
    [self.panelView addSubview:[self createActionButtonWithTitle:@"H−" frame:CGRectMake(12 + (tuneW + 6) * 2, 290, tuneW, 26) action:@selector(handleCellHeightShrink)]];
    [self.panelView addSubview:[self createActionButtonWithTitle:@"H+" frame:CGRectMake(12 + (tuneW + 6) * 3, 290, tuneW, 26) action:@selector(handleCellHeightExpand)]];

    self.qaCheckButton = [self createActionButtonWithTitle:@"Run QA Check (1:1 Grid & ⚡)" frame:CGRectMake(12, 322, panelW - 24, 28) action:@selector(handleRunQACheck)];
    self.qaCheckButton.backgroundColor = [UIColor colorWithRed:0.20 green:0.45 blue:0.75 alpha:0.85];
    [self.panelView addSubview:self.qaCheckButton];

    [self updateGridTuneLabel];
    [self repositionPanelNearFloatingButton];
}

- (UIButton *)createActionButtonWithTitle:(NSString *)title frame:(CGRect)frame action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = frame;
    btn.layer.cornerRadius = 7.0;
    btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    btn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIButton *)createMiniStepButtonWithTitle:(NSString *)title frame:(CGRect)frame action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = frame;
    btn.layer.cornerRadius = 6.0;
    btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)updateGridTuneLabel {
    if (!self.gridTuneLabel) return;
    CGFloat topY = self.analyzer ? self.analyzer.boardRectRatios.origin.y : 0.262;
    CGFloat scaleH = self.analyzer ? self.analyzer.cellAspectScale : 1.00;
    self.gridTuneLabel.text = [NSString stringWithFormat:@"Grid Y: %.3f • Cell H: %.2fx", topY, scaleH];
}

- (void)refreshAppearance {
    if (self.isRunning) {
        self.catAvatarImageView.alpha = 1.0;
        if (self.autoPlayMode == AMAutoPlayModeSpamCell) {
            self.mainToggleButton.layer.borderColor = [UIColor colorWithRed:1.0 green:0.84 blue:0.15 alpha:1.0].CGColor;
            self.miniCountLabel.backgroundColor = [UIColor colorWithRed:0.78 green:0.48 blue:0.04 alpha:0.96];
            if (self.lockedSpamCellIndex >= 0 && self.lockedSpamCellIndex < kAMBoardCellCount) {
                NSInteger r = self.lockedSpamCellIndex / kAMBoardCols + 1;
                NSInteger c = self.lockedSpamCellIndex % kAMBoardCols + 1;
                self.miniCountLabel.text = [NSString stringWithFormat:@"⚡%ld,%ld", (long)r, (long)c];
            } else {
                self.miniCountLabel.text = @"⚡ ON";
            }
        } else {
            self.mainToggleButton.layer.borderColor = [UIColor colorWithRed:0.25 green:0.95 blue:0.55 alpha:1.0].CGColor;
            self.miniCountLabel.backgroundColor = [UIColor colorWithRed:0.10 green:0.62 blue:0.34 alpha:0.96];
            self.miniCountLabel.text = (self.autoPlayMode == AMAutoPlayModeFullAuto ? @"AUTO ▶" : @"MRG ▶");
        }

        self.panelStartStopButton.backgroundColor = [UIColor colorWithRed:0.84 green:0.24 blue:0.24 alpha:1.0];
        [self.panelStartStopButton setTitle:@"STOP BOT" forState:UIControlStateNormal];
    } else {
        self.catAvatarImageView.alpha = 0.88;
        self.mainToggleButton.layer.borderColor = [UIColor colorWithWhite:0.78 alpha:0.85].CGColor;
        self.miniCountLabel.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.90];
        self.miniCountLabel.text = @"OFF";

        self.panelStartStopButton.backgroundColor = [UIColor colorWithRed:0.14 green:0.70 blue:0.40 alpha:1.0];
        [self.panelStartStopButton setTitle:@"START BOT" forState:UIControlStateNormal];
    }

    if (self.pickerActive || self.autoPlayMode == AMAutoPlayModeSpamCell) {
        self.boltPickButton.backgroundColor = [UIColor colorWithRed:0.85 green:0.55 blue:0.06 alpha:0.98];
    } else {
        self.boltPickButton.backgroundColor = [UIColor colorWithRed:0.20 green:0.18 blue:0.12 alpha:0.95];
    }

    if (self.lockedSpamCellIndex >= 0 && self.lockedSpamCellIndex < kAMBoardCellCount) {
        NSInteger r = self.lockedSpamCellIndex / kAMBoardCols + 1;
        NSInteger c = self.lockedSpamCellIndex % kAMBoardCols + 1;
        [self.pickSpamCellButton setTitle:[NSString stringWithFormat:@"Ô ⚡ (%ld,%ld)", (long)r, (long)c] forState:UIControlStateNormal];
    } else {
        [self.pickSpamCellButton setTitle:@"Chọn ô ⚡" forState:UIControlStateNormal];
    }

    self.modeSegmentedControl.selectedSegmentIndex = (NSInteger)self.autoPlayMode;
    self.delayValueLabel.text = [NSString stringWithFormat:@"Delay giữa thao tác: %.2fs", self.scanDelay];
    self.delaySlider.value = (float)self.scanDelay;

    self.gridOverlayView.lockedSpamCellIndex = self.lockedSpamCellIndex;
    self.gridOverlayView.hidden = !(self.showDebugGrid || self.pickerActive);
    [self.gridToggleButton setTitle:(self.showDebugGrid ? @"Grid: ON" : @"Grid: OFF") forState:UIControlStateNormal];
    self.gridToggleButton.backgroundColor = self.showDebugGrid
        ? [UIColor colorWithRed:0.15 green:0.55 blue:0.78 alpha:0.85]
        : [UIColor colorWithWhite:1.0 alpha:0.12];

    self.qaHudLabel.hidden = !self.showQAHud;
    [self.qaHudToggleButton setTitle:(self.showQAHud ? @"QA HUD: ON" : @"QA HUD: OFF") forState:UIControlStateNormal];
    self.qaHudToggleButton.backgroundColor = self.showQAHud
        ? [UIColor colorWithRed:0.15 green:0.65 blue:0.45 alpha:0.85]
        : [UIColor colorWithWhite:1.0 alpha:0.12];

    [self updateGridTuneLabel];
}

- (void)repositionPanelNearFloatingButton {
    CGRect bounds = self.rootCanvas.bounds;
    UIEdgeInsets safe = UIEdgeInsetsZero;
    if (@available(iOS 11.0, *)) {
        safe = self.rootCanvas.safeAreaInsets;
    }

    CGSize panelSize = self.panelView.bounds.size;
    CGRect btnFrame = self.floatingContainer.frame;

    CGFloat x = (CGRectGetMidX(btnFrame) > bounds.size.width * 0.5)
        ? (CGRectGetMinX(btnFrame) - panelSize.width - 8.0)
        : (CGRectGetMaxX(btnFrame) + 8.0);
    CGFloat minX = safe.left + 8.0;
    CGFloat maxX = bounds.size.width - safe.right - panelSize.width - 8.0;
    x = MAX(minX, MIN(x, maxX));

    CGFloat y = CGRectGetMinY(btnFrame);
    CGFloat minY = safe.top + 8.0;
    CGFloat maxY = bounds.size.height - safe.bottom - panelSize.height - 8.0;
    y = MAX(minY, MIN(y, maxY));

    self.panelView.frame = CGRectMake(x, y, panelSize.width, panelSize.height);
}

#pragma mark - Spam ⚡ Cell Picker

- (void)enterSpamCellPickerMode {
    self.pickerActive = YES;
    if (self.panelExpanded) {
        self.panelExpanded = NO;
        self.panelView.hidden = YES;
    }
    self.targetPickerOverlayView.hidden = NO;
    [self.rootCanvas bringSubviewToFront:self.targetPickerOverlayView];
    [self.rootCanvas bringSubviewToFront:self.floatingContainer];
    [self refreshAppearance];
    [self.gridOverlayView setNeedsDisplay];
}

- (void)exitSpamCellPickerMode {
    self.pickerActive = NO;
    self.targetPickerOverlayView.hidden = YES;
    [self refreshAppearance];
    [self.gridOverlayView setNeedsDisplay];
}

- (void)handleBoltPickButtonTap {
    if (self.pickerActive) {
        [self exitSpamCellPickerMode];
    } else {
        [self enterSpamCellPickerMode];
    }
}

- (void)handlePickerOverlayTap:(UITapGestureRecognizer *)gesture {
    CGPoint pt = [gesture locationInView:self.rootCanvas];
    CGRect boardRect = [self.gridOverlayView resolvedBoardRect];

    if (!CGRectContainsPoint(boardRect, pt) || boardRect.size.width < 10.0 || boardRect.size.height < 10.0) {
        [self exitSpamCellPickerMode];
        return;
    }

    CGFloat cw = boardRect.size.width / (CGFloat)kAMBoardCols;
    CGFloat ch = boardRect.size.height / (CGFloat)kAMBoardRows;
    NSInteger col = (NSInteger)floor((pt.x - boardRect.origin.x) / cw);
    NSInteger row = (NSInteger)floor((pt.y - boardRect.origin.y) / ch);
    col = MAX(0, MIN(col, kAMBoardCols - 1));
    row = MAX(0, MIN(row, kAMBoardRows - 1));

    NSInteger cellIdx = row * kAMBoardCols + col;
    BOOL wasRunning = self.isRunning;

    self.pickerActive = NO;
    self.targetPickerOverlayView.hidden = YES;
    self.lockedSpamCellIndex = cellIdx;
    self.autoPlayMode = AMAutoPlayModeSpamCell;
    self.isRunning = YES;

    [self refreshAppearance];
    [self.gridOverlayView setNeedsDisplay];

    [self.delegate floatingMenuDidSelectSpamCellIndex:cellIdx];
    if (!wasRunning) {
        [self.delegate floatingMenuDidToggleRunning:YES];
    }
}

#pragma mark - Actions

- (void)handleMainButtonTap {
    if (self.pickerActive) {
        [self exitSpamCellPickerMode];
    }
    if (!self.isRunning && self.autoPlayMode == AMAutoPlayModeSpamCell && self.lockedSpamCellIndex < 0) {
        [self enterSpamCellPickerMode];
        return;
    }
    self.isRunning = !self.isRunning;
    [self refreshAppearance];
    [self.delegate floatingMenuDidToggleRunning:self.isRunning];
}

- (void)handleSettingsBadgeTap {
    if (self.pickerActive) {
        [self exitSpamCellPickerMode];
    }
    self.panelExpanded = !self.panelExpanded;
    if (self.panelExpanded) {
        [self repositionPanelNearFloatingButton];
    }
    self.panelView.hidden = !self.panelExpanded;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self handleSettingsBadgeTap];
    }
}

- (void)handleModeChanged:(UISegmentedControl *)seg {
    if (seg.selectedSegmentIndex == 2) {
        self.autoPlayMode = AMAutoPlayModeSpamCell;
    } else if (seg.selectedSegmentIndex == 1) {
        self.autoPlayMode = AMAutoPlayModeFullAuto;
    } else {
        self.autoPlayMode = AMAutoPlayModeMergeOnly;
    }
    [self refreshAppearance];
    [self.delegate floatingMenuDidChangeMode:self.autoPlayMode];
    if (self.autoPlayMode == AMAutoPlayModeSpamCell && self.lockedSpamCellIndex < 0) {
        [self enterSpamCellPickerMode];
    }
}

- (void)handleFloatingPan:(UIPanGestureRecognizer *)gesture {
    CGPoint translation = [gesture translationInView:self.rootCanvas];
    CGPoint center = self.floatingContainer.center;
    center.x += translation.x;
    center.y += translation.y;

    CGRect bounds = self.rootCanvas.bounds;
    UIEdgeInsets safe = UIEdgeInsetsZero;
    if (@available(iOS 11.0, *)) {
        safe = self.rootCanvas.safeAreaInsets;
    }

    CGFloat halfW = self.floatingContainer.bounds.size.width * 0.5;
    CGFloat halfH = self.floatingContainer.bounds.size.height * 0.5;
    center.x = MAX(safe.left + halfW + 4.0, MIN(center.x, bounds.size.width - safe.right - halfW - 4.0));
    center.y = MAX(safe.top + halfH + 4.0, MIN(center.y, bounds.size.height - safe.bottom - halfH - 4.0));

    self.floatingContainer.center = center;
    [gesture setTranslation:CGPointZero inView:self.rootCanvas];

    if (self.panelExpanded) {
        [self repositionPanelNearFloatingButton];
    }
}

- (void)updateDelay:(NSTimeInterval)newDelay {
    double snapped = round(MAX(0.08, MIN(2.00, newDelay)) * 50.0) / 50.0;
    self.scanDelay = snapped;
    [self refreshAppearance];
    [self.delegate floatingMenuDidChangeDelay:snapped];
}

- (void)handleSliderChanged:(UISlider *)slider {
    [self updateDelay:slider.value];
}

- (void)handleDecreaseDelay {
    [self updateDelay:self.scanDelay - 0.04];
}

- (void)handleIncreaseDelay {
    [self updateDelay:self.scanDelay + 0.04];
}

- (void)applyGridDeltaY:(CGFloat)deltaY deltaScale:(CGFloat)deltaScale {
    if (!self.analyzer) return;
    CGRect r = self.analyzer.boardRectRatios;
    r.origin.y = MAX(0.180, MIN(0.350, r.origin.y + deltaY));
    self.analyzer.boardRectRatios = r;
    self.analyzer.cellAspectScale = MAX(0.85, MIN(1.15, self.analyzer.cellAspectScale + deltaScale));
    self.showDebugGrid = YES;
    [self refreshAppearance];
    [self.gridOverlayView setNeedsDisplay];
    [self.delegate floatingMenuDidChangeBoardTopRatio:r.origin.y cellAspectScale:self.analyzer.cellAspectScale];
}

- (void)handleGridTopUp {
    [self applyGridDeltaY:-0.002 deltaScale:0.0];
}

- (void)handleGridTopDown {
    [self applyGridDeltaY:0.002 deltaScale:0.0];
}

- (void)handleCellHeightShrink {
    [self applyGridDeltaY:0.0 deltaScale:-0.01];
}

- (void)handleCellHeightExpand {
    [self applyGridDeltaY:0.0 deltaScale:0.01];
}

- (void)handleGridToggle {
    self.showDebugGrid = !self.showDebugGrid;
    [self refreshAppearance];
    [self.gridOverlayView setNeedsDisplay];
}

- (void)handleQAHudToggle {
    self.showQAHud = !self.showQAHud;
    [self refreshAppearance];
}

- (void)handleResetLoop {
    [self.delegate floatingMenuDidRequestResetBlacklist];
    self.panelStatusLabel.text = @"Status: Anti-loop cleared";
}

- (void)handleRunQACheck {
    [self.delegate floatingMenuDidRequestQACheck];
}

- (void)updateWithStatusText:(NSString *)statusText
                 mergedCount:(NSUInteger)mergedCount
                 ordersCount:(NSUInteger)ordersCount
                genTapsCount:(NSUInteger)genTapsCount
                blockedCount:(NSUInteger)blockedCount
                         fps:(double)fps
                  scanResult:(nullable AMBoardScanResult *)scanResult {
    dispatch_block_t uiUpdate = ^{
        self.panelStatusLabel.text = [NSString stringWithFormat:@"Status: %@", statusText ?: @""];
        NSUInteger primaryBadgeCount = (self.autoPlayMode == AMAutoPlayModeSpamCell) ? genTapsCount : mergedCount;
        if (self.isRunning) {
            if (self.autoPlayMode == AMAutoPlayModeSpamCell) {
                self.miniCountLabel.text = [NSString stringWithFormat:@"⚡ %lu", (unsigned long)primaryBadgeCount];
            } else {
                self.miniCountLabel.text = [NSString stringWithFormat:@"%@ %lu",
                                            (self.autoPlayMode == AMAutoPlayModeFullAuto ? @"AUTO" : @"MRG"),
                                            (unsigned long)primaryBadgeCount];
            }
        } else {
            self.miniCountLabel.text = [NSString stringWithFormat:@"OFF • %lu", (unsigned long)primaryBadgeCount];
        }
        self.statsLabel.text = [NSString stringWithFormat:@"M:%lu • Ord:%lu • Gen:%lu • Blk:%lu",
                                (unsigned long)mergedCount,
                                (unsigned long)ordersCount,
                                (unsigned long)genTapsCount,
                                (unsigned long)blockedCount];

        if (scanResult) {
            self.gridOverlayView.scanResult = scanResult;
            if (!self.gridOverlayView.hidden) {
                [self.gridOverlayView setNeedsDisplay];
            }
            NSString *hudLine = [NSString stringWithFormat:@"FPS:%.0f | Scan:%.1fms | E:%ld I:%ld G:%ld W:%ld B:%ld\n%@ | M:%lu O:%lu Blk:%lu",
                                 fps,
                                 scanResult.analysisDurationMs,
                                 (long)scanResult.emptyCount,
                                 (long)scanResult.itemCount,
                                 (long)scanResult.generatorCount,
                                 (long)scanResult.cobwebCount,
                                 (long)scanResult.bubbleCount,
                                 statusText ?: @"",
                                 (unsigned long)mergedCount,
                                 (unsigned long)ordersCount,
                                 (unsigned long)blockedCount];
            self.qaHudLabel.text = hudLine;
        }
    };

    if ([NSThread isMainThread]) {
        uiUpdate();
    } else {
        dispatch_async(dispatch_get_main_queue(), uiUpdate);
    }
}

- (void)updateQABannerText:(NSString *)bannerText {
    dispatch_block_t block = ^{
        self.showQAHud = YES;
        [self refreshAppearance];
        self.qaHudLabel.text = bannerText ?: @"";
    };
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

#pragma mark - Cat Paw Visual Touch Feedback

- (void)spawnTapRippleAtPoint:(CGPoint)point {
    if (!self.rootCanvas) return;
    CGFloat size = 26.0;
    UIView *ripple = [[UIView alloc] initWithFrame:CGRectMake(point.x - size * 0.5, point.y - size * 0.5, size, size)];
    ripple.backgroundColor = [UIColor colorWithRed:1.0 green:0.55 blue:0.75 alpha:0.28];
    ripple.layer.cornerRadius = size * 0.5;
    ripple.layer.borderWidth = 2.4;
    ripple.layer.borderColor = [UIColor colorWithRed:1.0 green:0.45 blue:0.70 alpha:0.95].CGColor;
    ripple.userInteractionEnabled = NO;
    [self.rootCanvas insertSubview:ripple belowSubview:self.catPawImageView];

    ripple.transform = CGAffineTransformMakeScale(0.45, 0.45);
    [UIView animateWithDuration:0.28 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        ripple.transform = CGAffineTransformMakeScale(1.85, 1.85);
        ripple.alpha = 0.0;
    } completion:^(BOOL finished) {
        (void)finished;
        [ripple removeFromSuperview];
    }];
}

- (void)updateDragTrailFromPoint:(CGPoint)startPoint toPoint:(CGPoint)endPoint {
    if (!self.pawDragTrailLayer) return;
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:startPoint];
    [path addLineToPoint:endPoint];
    [path moveToPoint:CGPointMake(endPoint.x + 8.0, endPoint.y)];
    [path addArcWithCenter:endPoint radius:8.0 startAngle:0.0 endAngle:(CGFloat)(M_PI * 2.0) clockwise:YES];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.pawDragTrailLayer.frame = self.rootCanvas.bounds;
    self.pawDragTrailLayer.path = path.CGPath;
    self.pawDragTrailLayer.hidden = NO;
    [CATransaction commit];
}

- (void)handleVisualTouchPhase:(AMVisualTouchPhase)phase
                         point:(CGPoint)point
              destinationPoint:(CGPoint)destinationPoint {
    if (!self.rootCanvas || !self.catPawImageView) return;

    [self.rootCanvas insertSubview:self.catPawImageView belowSubview:self.floatingContainer];

    if (phase == AMVisualTouchPhasePrepareTap || phase == AMVisualTouchPhasePrepareDrag) {
        self.pawHideToken++;
        BOOL isDrag = (phase == AMVisualTouchPhasePrepareDrag);
        self.lastVisualWasDrag = isDrag;

        if (isDrag) {
            [self updateDragTrailFromPoint:point toPoint:destinationPoint];
        } else {
            self.pawDragTrailLayer.hidden = YES;
            self.pawDragTrailLayer.path = NULL;
        }

        [self.catPawImageView.layer removeAllAnimations];
        BOOL wasHidden = (self.catPawImageView.hidden || self.catPawImageView.alpha < 0.15);
        self.catPawImageView.hidden = NO;

        if (wasHidden) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.catPawImageView.layer.position = CGPointMake(point.x + 18.0, point.y + 22.0);
            self.catPawImageView.alpha = 0.0;
            self.catPawImageView.transform = CGAffineTransformScale(CGAffineTransformMakeRotation(0.10), 1.22, 1.22);
            [CATransaction commit];
        }

        [UIView animateWithDuration:0.065
                              delay:0
                            options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState)
                         animations:^{
            self.catPawImageView.layer.position = CGPointMake(point.x + 3.0, point.y + 4.0);
            self.catPawImageView.alpha = 1.0;
            self.catPawImageView.transform = CGAffineTransformMakeScale(1.06, 1.06);
        } completion:nil];
        return;
    }

    if (phase == AMVisualTouchPhaseTapDown) {
        self.pawHideToken++;
        BOOL wasHidden = (self.catPawImageView.hidden || self.catPawImageView.alpha < 0.15);
        self.catPawImageView.hidden = NO;
        if (wasHidden) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.catPawImageView.layer.position = CGPointMake(point.x + 10.0, point.y + 12.0);
            self.catPawImageView.alpha = 0.7;
            self.catPawImageView.transform = CGAffineTransformMakeScale(1.12, 1.12);
            [CATransaction commit];
        }

        [self spawnTapRippleAtPoint:point];
        [UIView animateWithDuration:0.04
                              delay:0
                            options:(UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState)
                         animations:^{
            self.catPawImageView.layer.position = point;
            self.catPawImageView.alpha = 1.0;
            self.catPawImageView.transform = CGAffineTransformScale(CGAffineTransformMakeRotation(-0.07), 0.85, 0.85);
        } completion:nil];
        return;
    }

    if (phase == AMVisualTouchPhaseDragMove) {
        self.pawHideToken++;
        self.lastVisualWasDrag = YES;
        self.catPawImageView.hidden = NO;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.catPawImageView.layer.position = point;
        self.catPawImageView.alpha = 1.0;
        self.catPawImageView.transform = CGAffineTransformScale(CGAffineTransformMakeRotation(-0.04), 0.88, 0.88);
        [CATransaction commit];
        [self updateDragTrailFromPoint:point toPoint:destinationPoint];
        return;
    }

    if (phase == AMVisualTouchPhaseEnded || phase == AMVisualTouchPhaseCancelled) {
        self.pawDragTrailLayer.hidden = YES;
        self.pawDragTrailLayer.path = NULL;
        if (phase == AMVisualTouchPhaseEnded && self.lastVisualWasDrag) {
            [self spawnTapRippleAtPoint:point];
        }
        self.lastVisualWasDrag = NO;

        NSUInteger token = self.pawHideToken;
        [UIView animateWithDuration:0.06
                              delay:0
                            options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState)
                         animations:^{
            if (phase == AMVisualTouchPhaseEnded) {
                self.catPawImageView.layer.position = CGPointMake(point.x + 6.0, point.y + 8.0);
            }
            self.catPawImageView.transform = CGAffineTransformMakeScale(1.04, 1.04);
        } completion:nil];

        NSTimeInterval linger = (phase == AMVisualTouchPhaseCancelled) ? 0.02 : 0.14;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(linger * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.pawHideToken != token) return;
            [UIView animateWithDuration:0.14
                                  delay:0
                                options:(UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState)
                             animations:^{
                self.catPawImageView.alpha = 0.0;
                self.catPawImageView.transform = CGAffineTransformScale(CGAffineTransformMakeRotation(0.08), 1.18, 1.18);
            } completion:^(BOOL finished) {
                (void)finished;
                if (self.pawHideToken == token) {
                    self.catPawImageView.hidden = YES;
                }
            }];
        });
    }
}

@end
