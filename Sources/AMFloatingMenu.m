#import "AMFloatingMenu.h"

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
@property (nonatomic, strong, nullable) AMBoardScanResult *scanResult;
@property (nonatomic, assign) CGRect boardRectRatios;
@end

@implementation AMGridOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        _boardRectRatios = CGRectMake(0.015, 0.265, 0.970, 0.570);
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    CGRect boardRect = CGRectMake(
        self.bounds.size.width * self.boardRectRatios.origin.x,
        self.bounds.size.height * self.boardRectRatios.origin.y,
        self.bounds.size.width * self.boardRectRatios.size.width,
        self.bounds.size.height * self.boardRectRatios.size.height
    );

    // Khung bao bàn cờ 7x9
    CGContextSetStrokeColorWithColor(ctx, [[UIColor cyanColor] colorWithAlphaComponent:0.85].CGColor);
    CGContextSetLineWidth(ctx, 1.5);
    CGContextStrokeRect(ctx, boardRect);

    if (self.scanResult && (NSInteger)self.scanResult.cells.count == kAMBoardCellCount) {
        for (AMBoardCellInfo *cell in self.scanResult.cells) {
            UIColor *color = [UIColor colorWithWhite:0.65 alpha:0.35];
            switch (cell.status) {
                case AMCellStatusItem:
                    color = [UIColor colorWithRed:0.18 green:0.85 blue:0.45 alpha:0.55];
                    break;
                case AMCellStatusGenerator:
                    color = [UIColor colorWithRed:1.0 green:0.80 blue:0.10 alpha:0.75];
                    break;
                case AMCellStatusLockedOrCobweb:
                case AMCellStatusImmobile:
                    color = [UIColor colorWithRed:0.95 green:0.25 blue:0.25 alpha:0.70];
                    break;
                case AMCellStatusEmpty:
                default:
                    color = [UIColor colorWithWhite:0.55 alpha:0.22];
                    break;
            }
            CGContextSetStrokeColorWithColor(ctx, color.CGColor);
            CGContextSetLineWidth(ctx, 1.0);
            CGContextStrokeRect(ctx, CGRectInset(cell.rectInPoints, 1.5, 1.5));
        }

        AMMergeMove *move = self.scanResult.suggestedMove;
        if (move) {
            CGContextSetStrokeColorWithColor(ctx, [UIColor systemTealColor].CGColor);
            CGContextSetLineWidth(ctx, 2.5);
            CGContextMoveToPoint(ctx, move.sourcePoint.x, move.sourcePoint.y);
            CGContextAddLineToPoint(ctx, move.destinationPoint.x, move.destinationPoint.y);
            CGContextStrokePath(ctx);
        }
    } else {
        CGFloat cw = boardRect.size.width / (CGFloat)kAMBoardCols;
        CGFloat ch = boardRect.size.height / (CGFloat)kAMBoardRows;
        CGContextSetStrokeColorWithColor(ctx, [[UIColor cyanColor] colorWithAlphaComponent:0.45].CGColor);
        CGContextSetLineWidth(ctx, 0.8);
        for (NSInteger r = 0; r < kAMBoardRows; r++) {
            for (NSInteger c = 0; c < kAMBoardCols; c++) {
                CGRect cellRect = CGRectMake(boardRect.origin.x + c * cw, boardRect.origin.y + r * ch, cw, ch);
                CGContextStrokeRect(ctx, cellRect);
            }
        }
    }
}

@end

@interface AMFloatingRootViewController : UIViewController
@end

@implementation AMFloatingRootViewController
- (BOOL)prefersStatusBarHidden {
    return YES;
}
@end

@interface AMFloatingMenuController ()

@property (nonatomic, strong, readwrite) AMOverlayWindow *overlayWindow;
@property (nonatomic, strong) UIView *rootCanvas;
@property (nonatomic, strong) AMGridOverlayView *gridOverlayView;

@property (nonatomic, strong) UIView *floatingContainer;
@property (nonatomic, strong) UIButton *mainToggleButton;
@property (nonatomic, strong) UIButton *settingsBadgeButton;
@property (nonatomic, strong) UILabel *miniCountLabel;

@property (nonatomic, strong) UIView *panelView;
@property (nonatomic, strong) UILabel *panelStatusLabel;
@property (nonatomic, strong) UIButton *panelStartStopButton;
@property (nonatomic, strong) UILabel *delayValueLabel;
@property (nonatomic, strong) UISlider *delaySlider;
@property (nonatomic, strong) UILabel *statsLabel;
@property (nonatomic, strong) UIButton *gridToggleButton;
@property (nonatomic, strong) UIButton *resetLoopButton;

@property (nonatomic, assign) BOOL panelExpanded;

@end

@implementation AMFloatingMenuController

- (instancetype)initWithDelegate:(nullable id<AMFloatingMenuDelegate>)delegate {
    self = [super init];
    if (self) {
        _delegate = delegate;
        _scanDelay = 0.50;
        _isRunning = NO;
        _showDebugGrid = NO;
        _panelExpanded = NO;
    }
    return self;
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
    window.rootViewController = vc;
    window.hidden = NO;

    self.overlayWindow = window;
    self.rootCanvas = vc.view;

    [self buildUI];
    [self refreshAppearance];
}

- (void)buildUI {
    CGRect bounds = self.rootCanvas.bounds;

    // 1. Lớp vẽ lưới debug 7x9 (không nhận cảm ứng)
    self.gridOverlayView = [[AMGridOverlayView alloc] initWithFrame:bounds];
    self.gridOverlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.gridOverlayView.hidden = YES;
    [self.rootCanvas addSubview:self.gridOverlayView];

    // 2. Nút tròn nổi có thể kéo thả
    CGFloat btnSize = 56.0;
    CGFloat startX = bounds.size.width - btnSize - 14.0;
    CGFloat startY = MAX(90.0, bounds.size.height * 0.22);

    self.floatingContainer = [[UIView alloc] initWithFrame:CGRectMake(startX, startY, btnSize + 10.0, btnSize + 10.0)];
    self.floatingContainer.backgroundColor = [UIColor clearColor];
    [self.rootCanvas addSubview:self.floatingContainer];

    self.mainToggleButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.mainToggleButton.frame = CGRectMake(0, 6.0, btnSize, btnSize);
    self.mainToggleButton.layer.cornerRadius = btnSize * 0.5;
    self.mainToggleButton.layer.borderWidth = 2.2;
    self.mainToggleButton.layer.shadowColor = [UIColor blackColor].CGColor;
    self.mainToggleButton.layer.shadowOffset = CGSizeMake(0, 3);
    self.mainToggleButton.layer.shadowOpacity = 0.45;
    self.mainToggleButton.layer.shadowRadius = 5.0;
    self.mainToggleButton.titleLabel.numberOfLines = 2;
    self.mainToggleButton.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.mainToggleButton.titleLabel.font = [UIFont boldSystemFontOfSize:11.0];
    [self.mainToggleButton addTarget:self action:@selector(handleMainButtonTap) forControlEvents:UIControlEventTouchUpInside];
    [self.floatingContainer addSubview:self.mainToggleButton];

    self.miniCountLabel = [[UILabel alloc] initWithFrame:CGRectMake(4.0, btnSize - 10.0, btnSize - 8.0, 14.0)];
    self.miniCountLabel.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.88];
    self.miniCountLabel.textColor = [UIColor whiteColor];
    self.miniCountLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.5 weight:UIFontWeightSemibold];
    self.miniCountLabel.textAlignment = NSTextAlignmentCenter;
    self.miniCountLabel.layer.cornerRadius = 7.0;
    self.miniCountLabel.layer.masksToBounds = YES;
    self.miniCountLabel.text = @"0";
    self.miniCountLabel.userInteractionEnabled = NO;
    [self.mainToggleButton addSubview:self.miniCountLabel];

    // Nút bánh răng nhỏ mở/đóng panel điều chỉnh tốc độ
    self.settingsBadgeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.settingsBadgeButton.frame = CGRectMake(btnSize - 14.0, 0.0, 24.0, 24.0);
    self.settingsBadgeButton.layer.cornerRadius = 12.0;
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

    // 3. Panel điều khiển tốc độ & cấu hình
    CGFloat panelW = 242.0;
    CGFloat panelH = 212.0;
    self.panelView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, panelW, panelH)];
    self.panelView.backgroundColor = [UIColor colorWithRed:0.09 green:0.11 blue:0.15 alpha:0.92];
    self.panelView.layer.cornerRadius = 14.0;
    self.panelView.layer.borderWidth = 1.0;
    self.panelView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    self.panelView.layer.shadowColor = [UIColor blackColor].CGColor;
    self.panelView.layer.shadowOpacity = 0.5;
    self.panelView.layer.shadowRadius = 10.0;
    self.panelView.layer.shadowOffset = CGSizeMake(0, 4);
    self.panelView.hidden = YES;
    [self.rootCanvas addSubview:self.panelView];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 10, 130, 20)];
    titleLabel.text = @"AutoMerge 7×9";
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

    self.delayValueLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 96, panelW - 24, 16)];
    self.delayValueLabel.textColor = [UIColor whiteColor];
    self.delayValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightMedium];
    self.delayValueLabel.text = [NSString stringWithFormat:@"Delay giữa các lần kéo: %.2fs", self.scanDelay];
    [self.panelView addSubview:self.delayValueLabel];

    UIButton *minusBtn = [self createMiniStepButtonWithTitle:@"−" frame:CGRectMake(12, 118, 28, 28) action:@selector(handleDecreaseDelay)];
    [self.panelView addSubview:minusBtn];

    self.delaySlider = [[UISlider alloc] initWithFrame:CGRectMake(46, 117, panelW - 92, 30)];
    self.delaySlider.minimumValue = 0.15f;
    self.delaySlider.maximumValue = 2.00f;
    self.delaySlider.value = (float)self.scanDelay;
    self.delaySlider.minimumTrackTintColor = [UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1.0];
    [self.delaySlider addTarget:self action:@selector(handleSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.panelView addSubview:self.delaySlider];

    UIButton *plusBtn = [self createMiniStepButtonWithTitle:@"+" frame:CGRectMake(panelW - 40, 118, 28, 28) action:@selector(handleIncreaseDelay)];
    [self.panelView addSubview:plusBtn];

    self.statsLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 152, panelW - 24, 16)];
    self.statsLabel.textColor = [UIColor colorWithRed:0.62 green:0.84 blue:1.0 alpha:1.0];
    self.statsLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    self.statsLabel.text = @"Merged: 0  •  LoopBlk: 0";
    [self.panelView addSubview:self.statsLabel];

    CGFloat halfBtnW = (panelW - 30) * 0.5;
    self.gridToggleButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.gridToggleButton.frame = CGRectMake(12, 174, halfBtnW, 28);
    self.gridToggleButton.layer.cornerRadius = 7.0;
    self.gridToggleButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    self.gridToggleButton.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    [self.gridToggleButton setTitle:@"Grid: OFF" forState:UIControlStateNormal];
    [self.gridToggleButton addTarget:self action:@selector(handleGridToggle) forControlEvents:UIControlEventTouchUpInside];
    [self.panelView addSubview:self.gridToggleButton];

    self.resetLoopButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.resetLoopButton.frame = CGRectMake(18 + halfBtnW, 174, halfBtnW, 28);
    self.resetLoopButton.layer.cornerRadius = 7.0;
    self.resetLoopButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    self.resetLoopButton.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    [self.resetLoopButton setTitle:@"Reset Loop" forState:UIControlStateNormal];
    [self.resetLoopButton addTarget:self action:@selector(handleResetLoop) forControlEvents:UIControlEventTouchUpInside];
    [self.panelView addSubview:self.resetLoopButton];

    [self repositionPanelNearFloatingButton];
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

- (void)refreshAppearance {
    if (self.isRunning) {
        self.mainToggleButton.backgroundColor = [UIColor colorWithRed:0.12 green:0.68 blue:0.38 alpha:0.94];
        self.mainToggleButton.layer.borderColor = [UIColor colorWithRed:0.45 green:1.0 blue:0.68 alpha:1.0].CGColor;
        [self.mainToggleButton setTitle:@"ON\n▶" forState:UIControlStateNormal];

        self.panelStartStopButton.backgroundColor = [UIColor colorWithRed:0.84 green:0.24 blue:0.24 alpha:1.0];
        [self.panelStartStopButton setTitle:@"STOP AUTO MERGE" forState:UIControlStateNormal];
    } else {
        self.mainToggleButton.backgroundColor = [UIColor colorWithRed:0.14 green:0.16 blue:0.22 alpha:0.92];
        self.mainToggleButton.layer.borderColor = [UIColor colorWithWhite:0.78 alpha:0.75].CGColor;
        [self.mainToggleButton setTitle:@"OFF\n❚❚" forState:UIControlStateNormal];

        self.panelStartStopButton.backgroundColor = [UIColor colorWithRed:0.14 green:0.70 blue:0.40 alpha:1.0];
        [self.panelStartStopButton setTitle:@"START AUTO MERGE" forState:UIControlStateNormal];
    }

    self.delayValueLabel.text = [NSString stringWithFormat:@"Delay giữa các lần kéo: %.2fs", self.scanDelay];
    self.delaySlider.value = (float)self.scanDelay;

    self.gridOverlayView.hidden = !self.showDebugGrid;
    [self.gridToggleButton setTitle:(self.showDebugGrid ? @"Grid: ON" : @"Grid: OFF") forState:UIControlStateNormal];
    self.gridToggleButton.backgroundColor = self.showDebugGrid
        ? [UIColor colorWithRed:0.15 green:0.55 blue:0.78 alpha:0.85]
        : [UIColor colorWithWhite:1.0 alpha:0.12];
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

#pragma mark - Actions

- (void)handleMainButtonTap {
    self.isRunning = !self.isRunning;
    [self refreshAppearance];
    [self.delegate floatingMenuDidToggleRunning:self.isRunning];
}

- (void)handleSettingsBadgeTap {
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
    double snapped = round(MAX(0.15, MIN(2.00, newDelay)) * 20.0) / 20.0;
    self.scanDelay = snapped;
    [self refreshAppearance];
    [self.delegate floatingMenuDidChangeDelay:snapped];
}

- (void)handleSliderChanged:(UISlider *)slider {
    [self updateDelay:slider.value];
}

- (void)handleDecreaseDelay {
    [self updateDelay:self.scanDelay - 0.05];
}

- (void)handleIncreaseDelay {
    [self updateDelay:self.scanDelay + 0.05];
}

- (void)handleGridToggle {
    self.showDebugGrid = !self.showDebugGrid;
    [self refreshAppearance];
    [self.gridOverlayView setNeedsDisplay];
}

- (void)handleResetLoop {
    [self.delegate floatingMenuDidRequestResetBlacklist];
    self.panelStatusLabel.text = @"Status: Anti-loop cleared";
}

- (void)updateWithStatusText:(NSString *)statusText
                 mergedCount:(NSUInteger)mergedCount
                blockedCount:(NSUInteger)blockedCount
                  scanResult:(nullable AMBoardScanResult *)scanResult {
    dispatch_block_t uiUpdate = ^{
        self.panelStatusLabel.text = [NSString stringWithFormat:@"Status: %@", statusText ?: @""];
        self.miniCountLabel.text = [NSString stringWithFormat:@"%lu", (unsigned long)mergedCount];
        self.statsLabel.text = [NSString stringWithFormat:@"Merged: %lu  •  LoopBlk: %lu",
                                (unsigned long)mergedCount,
                                (unsigned long)blockedCount];
        if (scanResult) {
            self.gridOverlayView.scanResult = scanResult;
            if (!self.gridOverlayView.hidden) {
                [self.gridOverlayView setNeedsDisplay];
            }
        }
    };

    if ([NSThread isMainThread]) {
        uiUpdate();
    } else {
        dispatch_async(dispatch_get_main_queue(), uiUpdate);
    }
}

@end
