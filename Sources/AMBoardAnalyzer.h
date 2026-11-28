#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

static const NSInteger kAMBoardCols = 7;
static const NSInteger kAMBoardRows = 9;
static const NSInteger kAMBoardCellCount = 63;

typedef NS_ENUM(NSInteger, AMCellStatus) {
    AMCellStatusEmpty = 0,
    AMCellStatusItem = 1,
    AMCellStatusGenerator = 2,
    AMCellStatusLockedOrCobweb = 3,
    AMCellStatusImmobile = 4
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
@property (nonatomic, assign) double matchScore; // Thấp hơn = khớp chính xác hơn

@end

@interface AMBoardScanResult : NSObject

@property (nonatomic, strong) NSArray<AMBoardCellInfo *> *cells;
@property (nonatomic, strong, nullable) AMMergeMove *suggestedMove;

@property (nonatomic, assign) NSInteger itemCount;
@property (nonatomic, assign) NSInteger emptyCount;
@property (nonatomic, assign) NSInteger generatorCount;
@property (nonatomic, assign) NSInteger lockedCount;
@property (nonatomic, assign) NSInteger activeBlacklistCount;

@property (nonatomic, assign) BOOL previousDragVerified;
@property (nonatomic, assign) BOOL previousDragMerged;
@property (nonatomic, assign) BOOL previousDragSwappedOrBlocked;

@end

@interface AMBoardAnalyzer : NSObject

/// Tỷ lệ khung bàn cờ mặc định: x [1.5%..98.5%], y [26.5%..83.5%]
@property (nonatomic, assign) CGRect boardRectRatios;

@property (nonatomic, assign, readonly) NSUInteger scanCycle;
@property (nonatomic, assign, readonly) NSUInteger mergedCount;
@property (nonatomic, assign, readonly) NSUInteger antiLoopBlockCount;

- (instancetype)init;

/// Phân tích ảnh chụp màn hình (CGImageRef) theo kích thước viewport UIKit (point)
- (AMBoardScanResult *)analyzeCGImage:(CGImageRef)cgImage viewportSize:(CGSize)viewportSize;

/// Ghi nhận nước đi vừa thực hiện để chu kỳ quét kế tiếp kiểm tra kết quả (merge thành công hay swap/kẹt)
- (void)recordAttemptedMove:(AMMergeMove *)move fromScanResult:(AMBoardScanResult *)scanResult;

/// Xóa lịch sử chống lặp tạm thời
- (void)resetAntiLoopHistory;

/// Reset bộ đếm thống kê
- (void)resetCounters;

@end

NS_ASSUME_NONNULL_END
