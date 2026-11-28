#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

enum {
    kAMBoardCols = 7,
    kAMBoardRows = 9,
    kAMBoardCellCount = 63
};

typedef NS_ENUM(NSInteger, AMCellStatus) {
    AMCellStatusEmpty = 0,
    AMCellStatusItem = 1,
    AMCellStatusGenerator = 2,
    AMCellStatusGeneratorCooldown = 3,
    AMCellStatusCobweb = 4,
    AMCellStatusLocked = 5,
    AMCellStatusBubble = 6,
    AMCellStatusImmobile = 7,
    AMCellStatusLockedOrCobweb = AMCellStatusLocked
};

typedef NS_ENUM(NSInteger, AMAutoPlayMode) {
    AMAutoPlayModeMergeOnly = 0,
    AMAutoPlayModeFullAuto = 1,
    AMAutoPlayModeSpamCell = 2
};

typedef NS_ENUM(NSInteger, AMActionType) {
    AMActionNone = 0,
    AMActionMergeDrag = 1,
    AMActionTapOrder = 2,
    AMActionTapGenerator = 3,
    AMActionTapPopup = 4
};

@interface AMBoardCellInfo : NSObject

@property (nonatomic, assign) NSInteger index;       // 0 .. 62
@property (nonatomic, assign) NSInteger row;         // 0 .. 8
@property (nonatomic, assign) NSInteger col;         // 0 .. 6
@property (nonatomic, assign) CGRect rectInPoints;   // Khung ô theo UIKit point
@property (nonatomic, assign) CGPoint centerInPoints;
@property (nonatomic, assign) AMCellStatus status;

@property (nonatomic, assign) uint64_t dHash;
@property (nonatomic, assign) uint64_t aHash;
@property (nonatomic, assign) double meanR;
@property (nonatomic, assign) double meanG;
@property (nonatomic, assign) double meanB;
@property (nonatomic, assign) double stdDevLuma;

@end

@interface AMMergeMove : NSObject

@property (nonatomic, assign) NSInteger sourceIndex;
@property (nonatomic, assign) NSInteger destinationIndex;
@property (nonatomic, assign) CGPoint sourcePoint;
@property (nonatomic, assign) CGPoint destinationPoint;
@property (nonatomic, assign) double matchScore;
@property (nonatomic, assign) BOOL isCobwebUnlock;

@end

@interface AMGameplayAction : NSObject

@property (nonatomic, assign) AMActionType type;
@property (nonatomic, strong, nullable) AMMergeMove *mergeMove;
@property (nonatomic, assign) NSInteger targetCellIndex;
@property (nonatomic, assign) CGPoint targetPoint;
@property (nonatomic, copy) NSString *reason;

@end

@interface AMBoardScanResult : NSObject

@property (nonatomic, strong) NSArray<AMBoardCellInfo *> *cells;
@property (nonatomic, strong, nullable) AMMergeMove *suggestedMove;
@property (nonatomic, strong) AMGameplayAction *recommendedAction;

@property (nonatomic, assign) NSInteger itemCount;
@property (nonatomic, assign) NSInteger emptyCount;
@property (nonatomic, assign) NSInteger generatorCount;
@property (nonatomic, assign) NSInteger generatorCooldownCount;
@property (nonatomic, assign) NSInteger cobwebCount;
@property (nonatomic, assign) NSInteger lockedCount;
@property (nonatomic, assign) NSInteger bubbleCount;
@property (nonatomic, assign) NSInteger activeBlacklistCount;

@property (nonatomic, assign) BOOL orderReadyDetected;
@property (nonatomic, assign) CGPoint orderTapPoint;
@property (nonatomic, assign) BOOL overlayPopupDetected;
@property (nonatomic, assign) CGPoint popupTapPoint;

@property (nonatomic, assign) BOOL previousDragVerified;
@property (nonatomic, assign) BOOL previousDragMerged;
@property (nonatomic, assign) BOOL previousDragSwappedOrBlocked;
@property (nonatomic, assign) double analysisDurationMs;

@end

@interface AMBoardAnalyzer : NSObject

/// Tỷ lệ ngang và đỉnh bàn cờ: mặc định x=1.5%, width=97%, top=26.2%
@property (nonatomic, assign) CGRect boardRectRatios;

/// Tự động tính chiều cao 9 hàng sao cho mỗi ô vuông chuẩn 1:1 theo chiều rộng (tránh hụt dọc 1-2mm)
@property (nonatomic, assign) BOOL useSquareCells;

/// Tinh chỉnh chiều cao ô (mặc định 1.00 = ô vuông chuẩn; chỉnh +/- trong menu nếu cần)
@property (nonatomic, assign) CGFloat cellAspectScale;

/// Chế độ hoạt động: Merge Only / Full Auto / Spam Cell
@property (nonatomic, assign) AMAutoPlayMode autoPlayMode;

@property (nonatomic, assign, readonly) NSUInteger scanCycle;
@property (nonatomic, assign, readonly) NSUInteger mergedCount;
@property (nonatomic, assign, readonly) NSUInteger ordersCompletedCount;
@property (nonatomic, assign, readonly) NSUInteger generatorTapsCount;
@property (nonatomic, assign, readonly) NSUInteger antiLoopBlockCount;

- (instancetype)init;

/// Tính khung bàn cờ chuẩn theo kích thước màn hình (point)
- (CGRect)boardRectForViewportSize:(CGSize)viewportSize;

/// Lấy tọa độ tâm của một ô (0..62) theo kích thước màn hình (point)
- (CGPoint)centerPointForCellIndex:(NSInteger)cellIndex viewportSize:(CGSize)viewportSize;

/// Phân tích ảnh chụp màn hình (CGImageRef) theo kích thước viewport UIKit (point)
- (AMBoardScanResult *)analyzeCGImage:(CGImageRef)cgImage viewportSize:(CGSize)viewportSize;

/// Ghi nhận nước đi Merge vừa thực hiện (tương thích ngược)
- (void)recordAttemptedMove:(AMMergeMove *)move fromScanResult:(AMBoardScanResult *)scanResult;

/// Ghi nhận bất kỳ hành động gameplay nào vừa thực hiện để kiểm chứng ở chu kỳ kế tiếp
- (void)recordAttemptedAction:(AMGameplayAction *)action fromScanResult:(AMBoardScanResult *)scanResult;

/// Xóa lịch sử chống lặp tạm thời và cooldown generator
- (void)resetAntiLoopHistory;

/// Reset toàn bộ bộ đếm thống kê
- (void)resetCounters;

@end

NS_ASSUME_NONNULL_END
