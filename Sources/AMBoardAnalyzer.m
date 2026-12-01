#import "AMBoardAnalyzer.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>

enum {
    kAMBinsPerChannel = 16,
    kAMHistBins = 48, // 16 bins R + 16 bins G + 16 bins B (smoothed)
    kAMDefaultSwapBlacklistCycles = 15,
    kAMMaxBlacklistCycles = 60,
    kAMImmobileBlacklistCycles = 12,
    kAMGeneratorCooldownCycles = 10
};

typedef struct {
    BOOL valid;
    AMCellStatus status;
    uint64_t dHash;
    uint64_t aHash;
    double meanR;
    double meanG;
    double meanB;
    double stdDevLuma;
    float hist[kAMHistBins];
} AMCellFeature;

@interface AMBlacklistedPairEntry : NSObject
@property (nonatomic, copy) NSString *pairKey;
@property (nonatomic, assign) NSUInteger expiresAtCycle;
@property (nonatomic, assign) NSInteger currentTTL;
@property (nonatomic, assign) uint64_t hashA;
@property (nonatomic, assign) uint64_t hashB;
@end

@implementation AMBlacklistedPairEntry
@end

@interface AMBoardCellInfo ()
@property (nonatomic, strong) NSData *histogramData;
@end

@implementation AMBoardCellInfo
@end

@implementation AMMergeMove
@end

@implementation AMGameplayAction
@end

@implementation AMBoardScanResult
@end

@interface AMBoardAnalyzer ()

@property (nonatomic, strong) NSMutableDictionary<NSString *, AMBlacklistedPairEntry *> *pairBlacklist;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *immobileUntilCycle;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *generatorCooldownUntilCycle;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *generatorNoSpawnStreak;

@property (nonatomic, assign) BOOL hasPendingVerification;
@property (nonatomic, assign) AMActionType lastActionType;
@property (nonatomic, assign) NSInteger lastSrcIndex;
@property (nonatomic, assign) NSInteger lastDstIndex;
@property (nonatomic, assign) NSInteger lastEmptyCount;
@property (nonatomic, assign) uint64_t lastBoardDigest;
@property (nonatomic, assign) AMCellFeature lastSrcFeature;
@property (nonatomic, assign) AMCellFeature lastDstFeature;
@property (nonatomic, assign) NSInteger generatorRoundRobinCursor;

@property (nonatomic, assign, readwrite) NSUInteger scanCycle;
@property (nonatomic, assign, readwrite) NSUInteger mergedCount;
@property (nonatomic, assign, readwrite) NSUInteger ordersCompletedCount;
@property (nonatomic, assign, readwrite) NSUInteger generatorTapsCount;
@property (nonatomic, assign, readwrite) NSUInteger antiLoopBlockCount;

@end

@implementation AMBoardAnalyzer

- (instancetype)init {
    self = [super init];
    if (self) {
        _boardRectRatios = CGRectMake(0.015, 0.262, 0.970, 0.585);
        _useSquareCells = YES;
        _cellAspectScale = 1.00;
        _autoPlayMode = AMAutoPlayModeMergeOnly;
        _pairBlacklist = [NSMutableDictionary dictionary];
        _immobileUntilCycle = [NSMutableArray arrayWithCapacity:kAMBoardCellCount];
        _generatorCooldownUntilCycle = [NSMutableArray arrayWithCapacity:kAMBoardCellCount];
        _generatorNoSpawnStreak = [NSMutableArray arrayWithCapacity:kAMBoardCellCount];
        for (NSInteger i = 0; i < kAMBoardCellCount; i++) {
            [_immobileUntilCycle addObject:@(0)];
            [_generatorCooldownUntilCycle addObject:@(0)];
            [_generatorNoSpawnStreak addObject:@(0)];
        }
    }
    return self;
}

- (CGRect)boardRectForViewportSize:(CGSize)viewportSize {
    if (viewportSize.width <= 1.0 || viewportSize.height <= 1.0) {
        return CGRectZero;
    }
    CGFloat scale = (self.cellAspectScale > 0.5 && self.cellAspectScale < 1.5) ? self.cellAspectScale : 1.0;

    if (viewportSize.width > viewportSize.height) {
        // Màn hình xoay ngang (Landscape): ưu tiên căn vừa chiều cao để không bị tràn đáy
        CGFloat topRatio = MAX(0.06, MIN(0.25, self.boardRectRatios.origin.y * 0.55));
        CGFloat y = viewportSize.height * topRatio;
        CGFloat maxH = viewportSize.height * 0.80;
        CGFloat baseCell = maxH / (CGFloat)kAMBoardRows;
        CGFloat cellW = self.useSquareCells ? baseCell : ((viewportSize.width * 0.55) / (CGFloat)kAMBoardCols);
        CGFloat cellH = baseCell * scale;
        if (cellW * (CGFloat)kAMBoardCols > viewportSize.width * 0.92) {
            CGFloat fit = (viewportSize.width * 0.92) / (cellW * (CGFloat)kAMBoardCols);
            cellW *= fit;
            cellH *= fit;
        }
        CGFloat w = cellW * (CGFloat)kAMBoardCols;
        CGFloat h = cellH * (CGFloat)kAMBoardRows;
        if (y + h > viewportSize.height * 0.98) {
            h = MAX(9.0, viewportSize.height * 0.98 - y);
        }
        CGFloat x = (viewportSize.width - w) * 0.5;
        return CGRectMake(x, y, w, h);
    }

    // Màn hình dọc (Portrait)
    CGFloat x = viewportSize.width * self.boardRectRatios.origin.x;
    CGFloat y = viewportSize.height * self.boardRectRatios.origin.y;
    CGFloat w = viewportSize.width * self.boardRectRatios.size.width;
    CGFloat h = 0.0;
    if (self.useSquareCells) {
        CGFloat cellW = w / (CGFloat)kAMBoardCols;
        h = cellW * (CGFloat)kAMBoardRows * scale;
    } else {
        h = viewportSize.height * self.boardRectRatios.size.height;
    }
    if (y + h > viewportSize.height * 0.99 && self.useSquareCells && h > 9.0) {
        CGFloat maxAllowedH = viewportSize.height * 0.99 - y;
        CGFloat ratio = maxAllowedH / h;
        if (ratio > 0.4 && ratio < 1.0) {
            w *= ratio;
            h = maxAllowedH;
            x = (viewportSize.width - w) * 0.5;
        }
    }
    return CGRectMake(x, y, w, h);
}

- (CGPoint)centerPointForCellIndex:(NSInteger)cellIndex viewportSize:(CGSize)viewportSize {
    if (cellIndex < 0 || cellIndex >= kAMBoardCellCount) {
        return CGPointZero;
    }
    CGRect board = [self boardRectForViewportSize:viewportSize];
    CGFloat cw = board.size.width / (CGFloat)kAMBoardCols;
    CGFloat ch = board.size.height / (CGFloat)kAMBoardRows;
    NSInteger row = cellIndex / kAMBoardCols;
    NSInteger col = cellIndex % kAMBoardCols;
    return CGPointMake(board.origin.x + (col + 0.5) * cw,
                       board.origin.y + (row + 0.5) * ch);
}

- (void)resetAntiLoopHistory {
    @synchronized (self) {
        [self.pairBlacklist removeAllObjects];
        for (NSInteger i = 0; i < kAMBoardCellCount; i++) {
            self.immobileUntilCycle[i] = @(0);
            self.generatorCooldownUntilCycle[i] = @(0);
            self.generatorNoSpawnStreak[i] = @(0);
        }
        self.hasPendingVerification = NO;
        self.lastActionType = AMActionNone;
        self.lastSrcIndex = -1;
        self.lastDstIndex = -1;
    }
}

- (void)resetCounters {
    @synchronized (self) {
        self.scanCycle = 0;
        self.mergedCount = 0;
        self.ordersCompletedCount = 0;
        self.generatorTapsCount = 0;
        self.antiLoopBlockCount = 0;
        self.generatorRoundRobinCursor = 0;
        [self resetAntiLoopHistory];
    }
}

static inline void AMRGBToHSV(uint8_t r8, uint8_t g8, uint8_t b8, double *outH, double *outS, double *outV) {
    double r = r8 / 255.0;
    double g = g8 / 255.0;
    double b = b8 / 255.0;

    double maxC = fmax(r, fmax(g, b));
    double minC = fmin(r, fmin(g, b));
    double delta = maxC - minC;

    double h = 0.0;
    if (delta > 1e-6) {
        if (maxC == r) {
            h = 60.0 * fmod(((g - b) / delta), 6.0);
        } else if (maxC == g) {
            h = 60.0 * (((b - r) / delta) + 2.0);
        } else {
            h = 60.0 * (((r - g) / delta) + 4.0);
        }
        if (h < 0.0) h += 360.0;
    }

    double s = (maxC > 1e-6) ? (delta / maxC) : 0.0;
    *outH = h;
    *outS = s;
    *outV = maxC;
}

static inline uint8_t AMLumaFromRGB(uint8_t r, uint8_t g, uint8_t b) {
    int l = (299 * r + 587 * g + 114 * b) / 1000;
    if (l < 0) l = 0;
    if (l > 255) l = 255;
    return (uint8_t)l;
}

static inline NSInteger AMHammingDistance(uint64_t a, uint64_t b) {
    return (NSInteger)__builtin_popcountll(a ^ b);
}

static inline double AMHistogramIntersection(const float *h1, const float *h2) {
    double sum = 0.0;
    for (NSInteger i = 0; i < kAMHistBins; i++) {
        sum += (h1[i] < h2[i]) ? h1[i] : h2[i];
    }
    return sum / 3.0;
}

static inline double AMMeanColorDistance(const AMCellFeature *a, const AMCellFeature *b) {
    double dr = a->meanR - b->meanR;
    double dg = a->meanG - b->meanG;
    double db = a->meanB - b->meanB;
    return sqrt(dr * dr + dg * dg + db * db);
}

static BOOL AMFeaturesMatch(const AMCellFeature *a, const AMCellFeature *b, double *outScore) {
    if (!a->valid || !b->valid) return NO;
    if (a->status != AMCellStatusItem || b->status != AMCellStatusItem) return NO;

    NSInteger dDist = AMHammingDistance(a->dHash, b->dHash);
    NSInteger aDist = AMHammingDistance(a->aHash, b->aHash);
    double histOverlap = AMHistogramIntersection(a->hist, b->hist);
    double colorDist = AMMeanColorDistance(a, b);

    if (dDist <= 10 && aDist <= 10 && (dDist + aDist) <= 18 && histOverlap >= 0.72 && colorDist <= 30.0) {
        if (outScore) {
            *outScore = (double)(dDist + aDist) + (1.0 - histOverlap) * 40.0 + colorDist * 0.25;
        }
        return YES;
    }
    return NO;
}

static BOOL AMFeaturesMatchCobwebTarget(const AMCellFeature *itemFeat, const AMCellFeature *cobwebFeat, double *outScore) {
    if (!itemFeat->valid || !cobwebFeat->valid) return NO;
    if (itemFeat->status != AMCellStatusItem || cobwebFeat->status != AMCellStatusCobweb) return NO;

    NSInteger dDist = AMHammingDistance(itemFeat->dHash, cobwebFeat->dHash);
    NSInteger aDist = AMHammingDistance(itemFeat->aHash, cobwebFeat->aHash);
    double histOverlap = AMHistogramIntersection(itemFeat->hist, cobwebFeat->hist);

    // Ô mạng nhện bị phủ lớp mờ xám làm giảm độ sáng & bão hòa màu, nên nới lỏng histogram một chút và ưu tiên dHash/aHash
    if (dDist <= 8 && aDist <= 8 && (dDist + aDist) <= 14 && histOverlap >= 0.45) {
        if (outScore) {
            *outScore = (double)(dDist + aDist) + (1.0 - histOverlap) * 20.0 - 4.0;
        }
        return YES;
    }
    return NO;
}

static BOOL AMFeaturesSimilarIgnoringStatus(const AMCellFeature *a, const AMCellFeature *b) {
    if (!a->valid || !b->valid) return NO;
    NSInteger dDist = AMHammingDistance(a->dHash, b->dHash);
    NSInteger aDist = AMHammingDistance(a->aHash, b->aHash);
    double histOverlap = AMHistogramIntersection(a->hist, b->hist);
    double colorDist = AMMeanColorDistance(a, b);
    return (dDist <= 10 && aDist <= 10 && histOverlap >= 0.70 && colorDist <= 30.0);
}

static inline void AMAddSmoothedBin(float *channelHist, uint8_t value) {
    NSInteger bin = value >> 4;
    NSInteger prevBin = (bin > 0) ? (bin - 1) : 0;
    NSInteger nextBin = (bin < kAMBinsPerChannel - 1) ? (bin + 1) : (kAMBinsPerChannel - 1);
    channelHist[bin] += 0.50f;
    channelHist[prevBin] += 0.25f;
    channelHist[nextBin] += 0.25f;
}

static NSString *AMPairKey(NSInteger idx1, NSInteger idx2) {
    NSInteger lo = MIN(idx1, idx2);
    NSInteger hi = MAX(idx1, idx2);
    return [NSString stringWithFormat:@"%ld-%ld", (long)lo, (long)hi];
}

static AMCellFeature AMExtractCellFeature(const uint8_t *rgba,
                                          size_t imgW,
                                          size_t imgH,
                                          size_t bytesPerRow,
                                          CGRect cellPxRect) {
    AMCellFeature feat;
    memset(&feat, 0, sizeof(feat));
    feat.valid = YES;

    NSInteger x0 = (NSInteger)llround(cellPxRect.origin.x);
    NSInteger y0 = (NSInteger)llround(cellPxRect.origin.y);
    NSInteger cw = (NSInteger)llround(cellPxRect.size.width);
    NSInteger ch = (NSInteger)llround(cellPxRect.size.height);

    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x0 + cw > (NSInteger)imgW) cw = (NSInteger)imgW - x0;
    if (y0 + ch > (NSInteger)imgH) ch = (NSInteger)imgH - y0;

    if (cw < 12 || ch < 12) {
        feat.status = AMCellStatusEmpty;
        return feat;
    }

    // 1. Vùng trung tâm ô [20%..80%] ngang x [18%..78%] dọc
    NSInteger cx0 = x0 + (NSInteger)(cw * 0.20);
    NSInteger cx1 = x0 + (NSInteger)(cw * 0.80);
    NSInteger cy0 = y0 + (NSInteger)(ch * 0.18);
    NSInteger cy1 = y0 + (NSInteger)(ch * 0.78);
    NSInteger centerW = MAX(4, cx1 - cx0);
    NSInteger centerH = MAX(4, cy1 - cy0);

    NSInteger stride = (centerW > 96) ? 2 : 1;

    double sumR = 0, sumG = 0, sumB = 0, sumL = 0;
    double sumSqR = 0, sumSqG = 0, sumSqB = 0, sumSqL = 0;
    double sumSat = 0, sumVal = 0;
    double edgeEnergySum = 0;
    NSInteger centerSamples = 0;
    NSInteger edgeSamples = 0;

    for (NSInteger y = cy0; y < cy1; y += stride) {
        const uint8_t *rowPtr = rgba + (size_t)y * bytesPerRow;
        const uint8_t *nextRowPtr = (y + stride < cy1) ? (rgba + (size_t)(y + stride) * bytesPerRow) : NULL;
        for (NSInteger x = cx0; x < cx1; x += stride) {
            const uint8_t *p = rowPtr + (size_t)x * 4;
            uint8_t r = p[0], g = p[1], b = p[2];
            uint8_t l = AMLumaFromRGB(r, g, b);

            sumR += r; sumG += g; sumB += b; sumL += l;
            sumSqR += (double)r * r;
            sumSqG += (double)g * g;
            sumSqB += (double)b * b;
            sumSqL += (double)l * l;

            double h, s, v;
            AMRGBToHSV(r, g, b, &h, &s, &v);
            sumSat += s;
            sumVal += v;

            AMAddSmoothedBin(feat.hist, r);
            AMAddSmoothedBin(feat.hist + kAMBinsPerChannel, g);
            AMAddSmoothedBin(feat.hist + kAMBinsPerChannel * 2, b);

            if (x + stride < cx1 && nextRowPtr) {
                const uint8_t *pxR = rowPtr + (size_t)(x + stride) * 4;
                const uint8_t *pxD = nextRowPtr + (size_t)x * 4;
                uint8_t lR = AMLumaFromRGB(pxR[0], pxR[1], pxR[2]);
                uint8_t lD = AMLumaFromRGB(pxD[0], pxD[1], pxD[2]);
                edgeEnergySum += abs((int)l - (int)lR) + abs((int)l - (int)lD);
                edgeSamples++;
            }

            centerSamples++;
        }
    }

    if (centerSamples == 0) {
        feat.status = AMCellStatusEmpty;
        return feat;
    }

    double invN = 1.0 / (double)centerSamples;
    feat.meanR = sumR * invN;
    feat.meanG = sumG * invN;
    feat.meanB = sumB * invN;
    double meanL = sumL * invN;
    double meanSat = sumSat * invN;
    double meanVal = sumVal * invN;

    double varR = fmax(0.0, sumSqR * invN - feat.meanR * feat.meanR);
    double varG = fmax(0.0, sumSqG * invN - feat.meanG * feat.meanG);
    double varB = fmax(0.0, sumSqB * invN - feat.meanB * feat.meanB);
    double varL = fmax(0.0, sumSqL * invN - meanL * meanL);

    double stdR = sqrt(varR);
    double stdG = sqrt(varG);
    double stdB = sqrt(varB);
    feat.stdDevLuma = sqrt(varL);

    double maxChannelStd = fmax(stdR, fmax(stdG, stdB));
    double avgEdgeEnergy = (edgeSamples > 0) ? (edgeEnergySum / (double)edgeSamples) : 0.0;

    for (NSInteger i = 0; i < kAMHistBins; i++) {
        feat.hist[i] *= (float)invN;
    }

    // 2. Tính dHash (9x8) và aHash (8x8)
    double grid9x8[8][9];
    for (NSInteger gy = 0; gy < 8; gy++) {
        NSInteger sy0 = cy0 + (gy * centerH) / 8;
        NSInteger sy1 = cy0 + ((gy + 1) * centerH) / 8;
        if (sy1 <= sy0) sy1 = sy0 + 1;
        for (NSInteger gx = 0; gx < 9; gx++) {
            NSInteger sx0 = cx0 + (gx * centerW) / 9;
            NSInteger sx1 = cx0 + ((gx + 1) * centerW) / 9;
            if (sx1 <= sx0) sx1 = sx0 + 1;

            double blockSum = 0.0;
            NSInteger blockCount = 0;
            for (NSInteger py = sy0; py < sy1; py++) {
                const uint8_t *rowPtr = rgba + (size_t)py * bytesPerRow;
                for (NSInteger px = sx0; px < sx1; px++) {
                    const uint8_t *p = rowPtr + (size_t)px * 4;
                    blockSum += AMLumaFromRGB(p[0], p[1], p[2]);
                    blockCount++;
                }
            }
            grid9x8[gy][gx] = (blockCount > 0) ? (blockSum / (double)blockCount) : 0.0;
        }
    }

    uint64_t dHash = 0;
    for (NSInteger gy = 0; gy < 8; gy++) {
        for (NSInteger gx = 0; gx < 8; gx++) {
            if (grid9x8[gy][gx] > grid9x8[gy][gx + 1]) {
                dHash |= (1ULL << (gy * 8 + gx));
            }
        }
    }
    feat.dHash = dHash;

    double grid8x8[64];
    double avg8x8 = 0.0;
    for (NSInteger gy = 0; gy < 8; gy++) {
        NSInteger sy0 = cy0 + (gy * centerH) / 8;
        NSInteger sy1 = cy0 + ((gy + 1) * centerH) / 8;
        if (sy1 <= sy0) sy1 = sy0 + 1;
        for (NSInteger gx = 0; gx < 8; gx++) {
            NSInteger sx0 = cx0 + (gx * centerW) / 8;
            NSInteger sx1 = cx0 + ((gx + 1) * centerW) / 8;
            if (sx1 <= sx0) sx1 = sx0 + 1;

            double blockSum = 0.0;
            NSInteger blockCount = 0;
            for (NSInteger py = sy0; py < sy1; py++) {
                const uint8_t *rowPtr = rgba + (size_t)py * bytesPerRow;
                for (NSInteger px = sx0; px < sx1; px++) {
                    const uint8_t *p = rowPtr + (size_t)px * 4;
                    blockSum += AMLumaFromRGB(p[0], p[1], p[2]);
                    blockCount++;
                }
            }
            double val = (blockCount > 0) ? (blockSum / (double)blockCount) : 0.0;
            grid8x8[gy * 8 + gx] = val;
            avg8x8 += val;
        }
    }
    avg8x8 /= 64.0;

    uint64_t aHash = 0;
    for (NSInteger i = 0; i < 64; i++) {
        if (grid8x8[i] >= avg8x8) {
            aHash |= (1ULL << i);
        }
    }
    feat.aHash = aHash;

    // 3. Bộ lọc 1: Ô trống
    if (maxChannelStd < 14.0 && feat.stdDevLuma < 12.5 && avgEdgeEnergy < 6.5) {
        feat.status = AMCellStatusEmpty;
        return feat;
    }

    // 4. Bộ lọc 2: Biểu tượng tia sét màu vàng/cam rực ở góc dưới phải [69%..97%] (Generator)
    // Bao quát cả viền vàng cam (Hue ~20-35) và phần tâm tia sét vàng sáng (Sat >= 0.42),
    // đồng thời kiểm tra mật độ tại vùng lõi góc ngoài [74%..97%] để tránh nhận nhầm vật phẩm vàng ở giữa ô.
    NSInteger brX0 = x0 + (NSInteger)(cw * 0.69);
    NSInteger brX1 = x0 + (NSInteger)(cw * 0.97);
    NSInteger brY0 = y0 + (NSInteger)(ch * 0.69);
    NSInteger brY1 = y0 + (NSInteger)(ch * 0.97);
    NSInteger outerX0 = x0 + (NSInteger)(cw * 0.74);
    NSInteger outerY0 = y0 + (NSInteger)(ch * 0.74);

    NSInteger yellowBoltPixels = 0;
    NSInteger brTotal = 0;
    NSInteger outerYellowPixels = 0;
    NSInteger outerTotal = 0;
    for (NSInteger y = brY0; y < brY1; y++) {
        const uint8_t *rowPtr = rgba + (size_t)y * bytesPerRow;
        for (NSInteger x = brX0; x < brX1; x++) {
            const uint8_t *p = rowPtr + (size_t)x * 4;
            uint8_t r = p[0], g = p[1], b = p[2];
            double h, s, v;
            AMRGBToHSV(r, g, b, &h, &s, &v);

            BOOL isBoltColor = (h >= 20.0 && h <= 66.0 && s >= 0.42 && v >= 0.68 &&
                                r >= 180 && g >= 120 && ((int)r - (int)b) >= 70);
            if (isBoltColor) {
                yellowBoltPixels++;
            }
            brTotal++;

            if (x >= outerX0 && y >= outerY0) {
                if (isBoltColor) {
                    outerYellowPixels++;
                }
                outerTotal++;
            }
        }
    }

    double boltRatio = (brTotal > 0) ? ((double)yellowBoltPixels / (double)brTotal) : 0.0;
    double outerRatio = (outerTotal > 0) ? ((double)outerYellowPixels / (double)outerTotal) : 0.0;
    if (boltRatio >= 0.045 && outerRatio >= 0.025) {
        feat.status = AMCellStatusGenerator;
        return feat;
    }

    // 5. Bộ lọc 3: Phân biệt ô mạng nhện (Cobweb - có thể làm đích mở khóa) vs ô khóa cứng (Locked)
    CGRect cornerBoxes[4] = {
        CGRectMake(x0 + cw * 0.06, y0 + ch * 0.06, cw * 0.18, ch * 0.18),
        CGRectMake(x0 + cw * 0.76, y0 + ch * 0.06, cw * 0.18, ch * 0.18),
        CGRectMake(x0 + cw * 0.06, y0 + ch * 0.76, cw * 0.18, ch * 0.18),
        CGRectMake(x0 + cw * 0.76, y0 + ch * 0.76, cw * 0.18, ch * 0.18)
    };

    NSInteger cobwebBrightCornerPixels = 0;
    NSInteger darkCornerPixels = 0;
    NSInteger cornerTotalPixels = 0;
    for (NSInteger c = 0; c < 4; c++) {
        NSInteger kx0 = (NSInteger)cornerBoxes[c].origin.x;
        NSInteger ky0 = (NSInteger)cornerBoxes[c].origin.y;
        NSInteger kx1 = kx0 + (NSInteger)cornerBoxes[c].size.width;
        NSInteger ky1 = ky0 + (NSInteger)cornerBoxes[c].size.height;
        for (NSInteger y = ky0; y < ky1; y++) {
            const uint8_t *rowPtr = rgba + (size_t)y * bytesPerRow;
            for (NSInteger x = kx0; x < kx1; x++) {
                const uint8_t *p = rowPtr + (size_t)x * 4;
                double h, s, v;
                AMRGBToHSV(p[0], p[1], p[2], &h, &s, &v);
                if (s < 0.20 && v > 0.74) {
                    cobwebBrightCornerPixels++;
                } else if (s < 0.20 && v < 0.42) {
                    darkCornerPixels++;
                }
                cornerTotalPixels++;
            }
        }
    }

    double brightRatio = (cornerTotalPixels > 0) ? ((double)cobwebBrightCornerPixels / (double)cornerTotalPixels) : 0.0;
    double darkRatio = (cornerTotalPixels > 0) ? ((double)darkCornerPixels / (double)cornerTotalPixels) : 0.0;
    BOOL isDarkLockedItem = (meanSat < 0.16 && meanVal < 0.46 && feat.stdDevLuma > 10.0) || (darkRatio >= 0.55 && meanSat < 0.22);
    BOOL isCobwebOverlay = (brightRatio >= 0.42 && meanSat < 0.32);

    if (isDarkLockedItem) {
        feat.status = AMCellStatusLocked;
        return feat;
    }
    if (isCobwebOverlay) {
        feat.status = AMCellStatusCobweb;
        return feat;
    }

    // 6. Bộ lọc 4: Bong bóng (Bubble) có viền phản chiếu sáng xanh/trắng ở góc trên trái & tâm màu rực
    NSInteger bubX0 = x0 + (NSInteger)(cw * 0.12);
    NSInteger bubX1 = x0 + (NSInteger)(cw * 0.34);
    NSInteger bubY0 = y0 + (NSInteger)(ch * 0.12);
    NSInteger bubY1 = y0 + (NSInteger)(ch * 0.34);
    NSInteger specularCyanPixels = 0;
    NSInteger bubSamples = 0;
    for (NSInteger y = bubY0; y < bubY1; y++) {
        const uint8_t *rowPtr = rgba + (size_t)y * bytesPerRow;
        for (NSInteger x = bubX0; x < bubX1; x++) {
            const uint8_t *p = rowPtr + (size_t)x * 4;
            double h, s, v;
            AMRGBToHSV(p[0], p[1], p[2], &h, &s, &v);
            if ((v >= 0.88 && s <= 0.25) || (h >= 175.0 && h <= 215.0 && v >= 0.80 && s >= 0.20)) {
                specularCyanPixels++;
            }
            bubSamples++;
        }
    }
    if (bubSamples > 0 && ((double)specularCyanPixels / (double)bubSamples) >= 0.48 && meanSat >= 0.25) {
        feat.status = AMCellStatusBubble;
        return feat;
    }

    feat.status = AMCellStatusItem;
    return feat;
}

static BOOL AMDetectOrderReadyButton(const uint8_t *rgba,
                                     size_t imgW,
                                     size_t imgH,
                                     size_t bytesPerRow,
                                     CGSize viewportSize,
                                     CGPoint *outPoint) {
    // Thanh Order nằm phía trên bàn cờ: x [4%..96%], y [13%..25.5%]
    CGFloat scaleX = (CGFloat)imgW / viewportSize.width;
    CGFloat scaleY = (CGFloat)imgH / viewportSize.height;

    NSInteger bandX0 = (NSInteger)(imgW * 0.04);
    NSInteger bandX1 = (NSInteger)(imgW * 0.96);
    NSInteger bandY0 = (NSInteger)(imgH * 0.13);
    NSInteger bandY1 = (NSInteger)(imgH * 0.255);
    if (bandX1 <= bandX0 + 20 || bandY1 <= bandY0 + 16) return NO;

    const NSInteger numSlices = 14;
    NSInteger sliceW = (bandX1 - bandX0) / numSlices;
    double bestRatio = 0.0;
    CGPoint bestPx = CGPointZero;

    for (NSInteger s = 0; s < numSlices; s++) {
        NSInteger sx0 = bandX0 + s * sliceW;
        NSInteger sx1 = sx0 + sliceW;
        NSInteger greenPx = 0;
        NSInteger totalPx = 0;
        double sumX = 0.0, sumY = 0.0;

        for (NSInteger y = bandY0; y < bandY1; y += 2) {
            const uint8_t *rowPtr = rgba + (size_t)y * bytesPerRow;
            for (NSInteger x = sx0; x < sx1; x += 2) {
                const uint8_t *p = rowPtr + (size_t)x * 4;
                uint8_t r = p[0], g = p[1], b = p[2];
                double h, sat, val;
                AMRGBToHSV(r, g, b, &h, &sat, &val);

                if (h >= 95.0 && h <= 155.0 && sat >= 0.45 && val >= 0.50 &&
                    g >= 140 && ((int)g - (int)r) >= 35 && ((int)g - (int)b) >= 30) {
                    greenPx++;
                    sumX += x;
                    sumY += y;
                }
                totalPx++;
            }
        }

        if (totalPx > 0) {
            double ratio = (double)greenPx / (double)totalPx;
            if (ratio > bestRatio) {
                bestRatio = ratio;
                if (greenPx > 0) {
                    bestPx = CGPointMake(sumX / (double)greenPx, sumY / (double)greenPx);
                }
            }
        }
    }

    if (bestRatio >= 0.14 && bestPx.x > 0 && bestPx.y > 0) {
        if (outPoint) {
            *outPoint = CGPointMake(bestPx.x / scaleX, bestPx.y / scaleY);
        }
        return YES;
    }
    return NO;
}

static BOOL AMDetectPopupOverlay(const uint8_t *rgba,
                                 size_t imgW,
                                 size_t imgH,
                                 size_t bytesPerRow,
                                 CGSize viewportSize,
                                 CGPoint *outTapPoint) {
    // Kiểm tra độ tối vùng nền xung quanh mép ngoài màn hình (nếu có modal popup làm tối nền)
    CGFloat scaleX = (CGFloat)imgW / viewportSize.width;
    CGFloat scaleY = (CGFloat)imgH / viewportSize.height;

    NSInteger sampleCols[2] = { (NSInteger)(imgW * 0.025), (NSInteger)(imgW * 0.975) };
    NSInteger yStart = (NSInteger)(imgH * 0.30);
    NSInteger yEnd = (NSInteger)(imgH * 0.75);
    NSInteger darkCount = 0;
    NSInteger totalCount = 0;

    for (NSInteger c = 0; c < 2; c++) {
        NSInteger x = sampleCols[c];
        if (x < 0 || x >= (NSInteger)imgW) continue;
        for (NSInteger y = yStart; y < yEnd; y += 6) {
            const uint8_t *p = rgba + (size_t)y * bytesPerRow + (size_t)x * 4;
            uint8_t l = AMLumaFromRGB(p[0], p[1], p[2]);
            if (l < 64) {
                darkCount++;
            }
            totalCount++;
        }
    }

    if (totalCount == 0 || ((double)darkCount / (double)totalCount) < 0.78) {
        return NO;
    }

    // Tìm nút Claim/OK xanh lá ở vùng giữa-dưới popup [25%..75%] x [60%..86%]
    NSInteger bx0 = (NSInteger)(imgW * 0.25);
    NSInteger bx1 = (NSInteger)(imgW * 0.75);
    NSInteger by0 = (NSInteger)(imgH * 0.60);
    NSInteger by1 = (NSInteger)(imgH * 0.86);
    NSInteger greenPx = 0;
    double sumX = 0.0, sumY = 0.0;

    for (NSInteger y = by0; y < by1; y += 3) {
        const uint8_t *rowPtr = rgba + (size_t)y * bytesPerRow;
        for (NSInteger x = bx0; x < bx1; x += 3) {
            const uint8_t *p = rowPtr + (size_t)x * 4;
            uint8_t r = p[0], g = p[1], b = p[2];
            double h, sat, val;
            AMRGBToHSV(r, g, b, &h, &sat, &val);
            if (h >= 95.0 && h <= 155.0 && sat >= 0.45 && val >= 0.50 &&
                g >= 140 && ((int)g - (int)r) >= 35 && ((int)g - (int)b) >= 30) {
                greenPx++;
                sumX += x;
                sumY += y;
            }
        }
    }

    if (greenPx >= 40) {
        if (outTapPoint) {
            *outTapPoint = CGPointMake((sumX / greenPx) / scaleX, (sumY / greenPx) / scaleY);
        }
        return YES;
    }

    // Fallback: tap nút đóng góc trên phải popup nếu không thấy nút xanh
    if (outTapPoint) {
        *outTapPoint = CGPointMake(viewportSize.width * 0.87, viewportSize.height * 0.22);
    }
    return YES;
}

- (void)pruneBlacklistAtCycle:(NSUInteger)cycle features:(const AMCellFeature *)features {
    NSMutableArray<NSString *> *keysToRemove = [NSMutableArray array];

    [self.pairBlacklist enumerateKeysAndObjectsUsingBlock:^(NSString *key, AMBlacklistedPairEntry *entry, BOOL *stop) {
        (void)stop;
        if (cycle >= entry.expiresAtCycle) {
            [keysToRemove addObject:key];
            return;
        }
        NSArray<NSString *> *parts = [key componentsSeparatedByString:@"-"];
        if (parts.count == 2) {
            NSInteger idxA = [parts[0] integerValue];
            NSInteger idxB = [parts[1] integerValue];
            if (idxA >= 0 && idxA < kAMBoardCellCount && idxB >= 0 && idxB < kAMBoardCellCount) {
                BOOL sameDirect = (AMHammingDistance(features[idxA].dHash, entry.hashA) <= 10 &&
                                   AMHammingDistance(features[idxB].dHash, entry.hashB) <= 10);
                BOOL sameSwapped = (AMHammingDistance(features[idxA].dHash, entry.hashB) <= 10 &&
                                    AMHammingDistance(features[idxB].dHash, entry.hashA) <= 10);
                if (features[idxA].status == AMCellStatusEmpty ||
                    features[idxB].status == AMCellStatusEmpty ||
                    (!sameDirect && !sameSwapped)) {
                    [keysToRemove addObject:key];
                }
            }
        }
    }];

    [self.pairBlacklist removeObjectsForKeys:keysToRemove];
}

- (void)addPairToBlacklistSrc:(NSInteger)srcIdx
                          dst:(NSInteger)dstIdx
                     features:(const AMCellFeature *)features
                        cycle:(NSUInteger)cycle {
    NSString *key = AMPairKey(srcIdx, dstIdx);
    AMBlacklistedPairEntry *existing = self.pairBlacklist[key];
    NSInteger nextTTL = kAMDefaultSwapBlacklistCycles;
    if (existing) {
        nextTTL = MIN(kAMMaxBlacklistCycles, existing.currentTTL * 2);
    }

    AMBlacklistedPairEntry *entry = [[AMBlacklistedPairEntry alloc] init];
    entry.pairKey = key;
    entry.currentTTL = nextTTL;
    entry.expiresAtCycle = cycle + (NSUInteger)nextTTL;
    NSInteger lo = MIN(srcIdx, dstIdx);
    NSInteger hi = MAX(srcIdx, dstIdx);
    entry.hashA = features[lo].dHash;
    entry.hashB = features[hi].dHash;

    self.pairBlacklist[key] = entry;
    self.antiLoopBlockCount++;
}

- (AMBoardScanResult *)analyzeCGImage:(CGImageRef)cgImage viewportSize:(CGSize)viewportSize {
    NSTimeInterval startT = [[NSProcessInfo processInfo] systemUptime];
    AMBoardScanResult *result = [[AMBoardScanResult alloc] init];
    result.recommendedAction = [[AMGameplayAction alloc] init];
    result.recommendedAction.type = AMActionNone;
    result.recommendedAction.targetCellIndex = -1;
    result.recommendedAction.reason = @"No action";

    if (!cgImage || viewportSize.width <= 1.0 || viewportSize.height <= 1.0) {
        result.cells = @[];
        return result;
    }

    size_t imgW = CGImageGetWidth(cgImage);
    size_t imgH = CGImageGetHeight(cgImage);
    if (imgW < 64 || imgH < 64) {
        result.cells = @[];
        return result;
    }

    size_t bytesPerRow = imgW * 4;
    uint8_t *rgbaBuffer = (uint8_t *)calloc(imgH, bytesPerRow);
    if (!rgbaBuffer) {
        result.cells = @[];
        return result;
    }

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        rgbaBuffer,
        imgW,
        imgH,
        8,
        bytesPerRow,
        colorSpace,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big
    );
    CGColorSpaceRelease(colorSpace);

    if (!ctx) {
        free(rgbaBuffer);
        result.cells = @[];
        return result;
    }

    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)imgW, (CGFloat)imgH), cgImage);
    CGContextRelease(ctx);

    AMCellFeature features[kAMBoardCellCount];
    NSMutableArray<AMBoardCellInfo *> *cellInfos = [NSMutableArray arrayWithCapacity:kAMBoardCellCount];

    CGRect boardPtRect = [self boardRectForViewportSize:viewportSize];
    CGFloat cellPtW = boardPtRect.size.width / (CGFloat)kAMBoardCols;
    CGFloat cellPtH = boardPtRect.size.height / (CGFloat)kAMBoardRows;

    CGFloat scaleX = (CGFloat)imgW / viewportSize.width;
    CGFloat scaleY = (CGFloat)imgH / viewportSize.height;

    // Kiểm tra thanh Order và Popup overlay (nếu ở chế độ Full Auto)
    CGPoint orderPt = CGPointZero;
    BOOL hasOrderReady = AMDetectOrderReadyButton(rgbaBuffer, imgW, imgH, bytesPerRow, viewportSize, &orderPt);
    CGPoint popupPt = CGPointZero;
    BOOL hasPopupOverlay = AMDetectPopupOverlay(rgbaBuffer, imgW, imgH, bytesPerRow, viewportSize, &popupPt);

    result.orderReadyDetected = hasOrderReady;
    result.orderTapPoint = orderPt;
    result.overlayPopupDetected = hasPopupOverlay;
    result.popupTapPoint = popupPt;

    @synchronized (self) {
        self.scanCycle++;
        NSUInteger cycle = self.scanCycle;
        uint64_t boardDigest = 14695981039346656037ULL;

        for (NSInteger r = 0; r < kAMBoardRows; r++) {
            for (NSInteger c = 0; c < kAMBoardCols; c++) {
                NSInteger idx = r * kAMBoardCols + c;
                CGRect ptRect = CGRectMake(
                    boardPtRect.origin.x + c * cellPtW,
                    boardPtRect.origin.y + r * cellPtH,
                    cellPtW,
                    cellPtH
                );
                CGRect pxRect = CGRectMake(
                    ptRect.origin.x * scaleX,
                    ptRect.origin.y * scaleY,
                    ptRect.size.width * scaleX,
                    ptRect.size.height * scaleY
                );

                features[idx] = AMExtractCellFeature(rgbaBuffer, imgW, imgH, bytesPerRow, pxRect);

                if (features[idx].status == AMCellStatusItem &&
                    cycle < [self.immobileUntilCycle[idx] unsignedIntegerValue]) {
                    features[idx].status = AMCellStatusImmobile;
                } else if (features[idx].status == AMCellStatusGenerator &&
                           cycle < [self.generatorCooldownUntilCycle[idx] unsignedIntegerValue]) {
                    features[idx].status = AMCellStatusGeneratorCooldown;
                }

                boardDigest ^= features[idx].dHash + (uint64_t)features[idx].status * 0x9e3779b97f4a7c15ULL;
                boardDigest *= 1099511628211ULL;

                AMBoardCellInfo *info = [[AMBoardCellInfo alloc] init];
                info.index = idx;
                info.row = r;
                info.col = c;
                info.rectInPoints = ptRect;
                info.centerInPoints = CGPointMake(CGRectGetMidX(ptRect), CGRectGetMidY(ptRect));
                info.status = features[idx].status;
                info.dHash = features[idx].dHash;
                info.aHash = features[idx].aHash;
                info.meanR = features[idx].meanR;
                info.meanG = features[idx].meanG;
                info.meanB = features[idx].meanB;
                info.stdDevLuma = features[idx].stdDevLuma;
                info.histogramData = [NSData dataWithBytes:features[idx].hist length:sizeof(features[idx].hist)];
                [cellInfos addObject:info];

                switch (info.status) {
                    case AMCellStatusEmpty: result.emptyCount++; break;
                    case AMCellStatusItem: result.itemCount++; break;
                    case AMCellStatusGenerator: result.generatorCount++; break;
                    case AMCellStatusGeneratorCooldown: result.generatorCooldownCount++; break;
                    case AMCellStatusCobweb: result.cobwebCount++; break;
                    case AMCellStatusLocked: result.lockedCount++; break;
                    case AMCellStatusBubble: result.bubbleCount++; break;
                    case AMCellStatusImmobile: result.lockedCount++; break;
                }
            }
        }

        // Bước kiểm chứng kết quả hành động ở chu kỳ trước
        if (self.hasPendingVerification) {
            if (self.lastActionType == AMActionMergeDrag &&
                self.lastSrcIndex >= 0 && self.lastSrcIndex < kAMBoardCellCount &&
                self.lastDstIndex >= 0 && self.lastDstIndex < kAMBoardCellCount) {
                result.previousDragVerified = YES;

                AMCellFeature curSrc = features[self.lastSrcIndex];
                AMCellFeature curDst = features[self.lastDstIndex];

                BOOL swapped = (AMFeaturesSimilarIgnoringStatus(&curSrc, &_lastDstFeature) &&
                                AMFeaturesSimilarIgnoringStatus(&curDst, &_lastSrcFeature));
                BOOL unchanged = (AMFeaturesSimilarIgnoringStatus(&curSrc, &_lastSrcFeature) &&
                                  AMFeaturesSimilarIgnoringStatus(&curDst, &_lastDstFeature));

                if (swapped) {
                    result.previousDragSwappedOrBlocked = YES;
                    [self addPairToBlacklistSrc:self.lastSrcIndex
                                            dst:self.lastDstIndex
                                       features:features
                                          cycle:cycle];
                } else if (unchanged) {
                    result.previousDragSwappedOrBlocked = YES;
                    [self addPairToBlacklistSrc:self.lastSrcIndex
                                            dst:self.lastDstIndex
                                       features:features
                                          cycle:cycle];
                    if (curSrc.status == AMCellStatusItem) {
                        self.immobileUntilCycle[self.lastSrcIndex] = @(cycle + kAMImmobileBlacklistCycles);
                    }
                } else if (curSrc.status == AMCellStatusEmpty ||
                           (!AMFeaturesSimilarIgnoringStatus(&curDst, &_lastDstFeature) &&
                            !AMFeaturesSimilarIgnoringStatus(&curDst, &_lastSrcFeature))) {
                    result.previousDragMerged = YES;
                    self.mergedCount++;
                }
            } else if (self.lastActionType == AMActionTapGenerator &&
                       self.lastSrcIndex >= 0 && self.lastSrcIndex < kAMBoardCellCount) {
                BOOL boardChanged = (result.emptyCount != self.lastEmptyCount) || (boardDigest != self.lastBoardDigest);
                if (!boardChanged) {
                    NSInteger streak = [self.generatorNoSpawnStreak[self.lastSrcIndex] integerValue] + 1;
                    self.generatorNoSpawnStreak[self.lastSrcIndex] = @(streak);
                    if (streak >= 2) {
                        self.generatorCooldownUntilCycle[self.lastSrcIndex] = @(cycle + kAMGeneratorCooldownCycles);
                        self.generatorNoSpawnStreak[self.lastSrcIndex] = @(0);
                        if (features[self.lastSrcIndex].status == AMCellStatusGenerator) {
                            features[self.lastSrcIndex].status = AMCellStatusGeneratorCooldown;
                            cellInfos[self.lastSrcIndex].status = AMCellStatusGeneratorCooldown;
                            result.generatorCount = MAX(0, result.generatorCount - 1);
                            result.generatorCooldownCount++;
                        }
                    }
                } else {
                    self.generatorNoSpawnStreak[self.lastSrcIndex] = @(0);
                }
            } else if (self.lastActionType == AMActionTapOrder) {
                if (!hasOrderReady || boardDigest != self.lastBoardDigest) {
                    self.ordersCompletedCount++;
                }
            }

            self.hasPendingVerification = NO;
        }

        [self pruneBlacklistAtCycle:cycle features:features];
        result.activeBlacklistCount = (NSInteger)self.pairBlacklist.count;

        // Tìm cặp đôi khớp nhất (ưu tiên mở khóa ô mạng nhện trước nếu ở chế độ FullAuto, hoặc ghép cặp thường)
        AMMergeMove *bestMove = nil;
        double bestScore = INFINITY;

        for (NSInteger i = 0; i < kAMBoardCellCount; i++) {
            if (features[i].status != AMCellStatusItem) continue;
            for (NSInteger j = 0; j < kAMBoardCellCount; j++) {
                if (i == j) continue;

                if (features[j].status == AMCellStatusItem) {
                    if (j < i) continue; // Tránh xét trùng cặp (i, j) với (j, i)
                    NSString *key = AMPairKey(i, j);
                    if (self.pairBlacklist[key] != nil) continue;

                    double score = 0.0;
                    if (AMFeaturesMatch(&features[i], &features[j], &score)) {
                        NSInteger dr = labs((i / kAMBoardCols) - (j / kAMBoardCols));
                        NSInteger dc = labs((i % kAMBoardCols) - (j % kAMBoardCols));
                        double totalScore = score + (dr + dc) * 0.15;
                        if (totalScore < bestScore) {
                            bestScore = totalScore;
                            bestMove = [[AMMergeMove alloc] init];
                            bestMove.sourceIndex = i;
                            bestMove.destinationIndex = j;
                            bestMove.sourcePoint = cellInfos[i].centerInPoints;
                            bestMove.destinationPoint = cellInfos[j].centerInPoints;
                            bestMove.matchScore = score;
                            bestMove.isCobwebUnlock = NO;
                        }
                    }
                } else if (self.autoPlayMode == AMAutoPlayModeFullAuto &&
                           features[j].status == AMCellStatusCobweb) {
                    NSString *key = AMPairKey(i, j);
                    if (self.pairBlacklist[key] != nil) continue;

                    double score = 0.0;
                    if (AMFeaturesMatchCobwebTarget(&features[i], &features[j], &score)) {
                        NSInteger dr = labs((i / kAMBoardCols) - (j / kAMBoardCols));
                        NSInteger dc = labs((i % kAMBoardCols) - (j % kAMBoardCols));
                        double totalScore = score + (dr + dc) * 0.15;
                        if (totalScore < bestScore) {
                            bestScore = totalScore;
                            bestMove = [[AMMergeMove alloc] init];
                            bestMove.sourceIndex = i;
                            bestMove.destinationIndex = j;
                            bestMove.sourcePoint = cellInfos[i].centerInPoints;
                            bestMove.destinationPoint = cellInfos[j].centerInPoints;
                            bestMove.matchScore = score;
                            bestMove.isCobwebUnlock = YES;
                        }
                    }
                }
            }
        }

        result.cells = [cellInfos copy];
        result.suggestedMove = bestMove;

        // Bộ ra quyết định Gameplay Action theo Mode
        if (self.autoPlayMode == AMAutoPlayModeMergeOnly) {
            if (bestMove) {
                result.recommendedAction.type = AMActionMergeDrag;
                result.recommendedAction.mergeMove = bestMove;
                result.recommendedAction.reason = @"Merge matching pair";
            }
        } else {
            if (hasPopupOverlay) {
                result.recommendedAction.type = AMActionTapPopup;
                result.recommendedAction.targetPoint = popupPt;
                result.recommendedAction.reason = @"Dismiss/Claim popup";
            } else if (hasOrderReady) {
                result.recommendedAction.type = AMActionTapOrder;
                result.recommendedAction.targetPoint = orderPt;
                result.recommendedAction.reason = @"Serve completed order";
            } else if (bestMove) {
                result.recommendedAction.type = AMActionMergeDrag;
                result.recommendedAction.mergeMove = bestMove;
                result.recommendedAction.reason = bestMove.isCobwebUnlock ? @"Unlock cobweb merge" : @"Merge matching pair";
            } else if (result.emptyCount >= 2 && result.generatorCount > 0) {
                // Chọn Generator active theo thứ tự xoay vòng
                for (NSInteger offset = 0; offset < kAMBoardCellCount; offset++) {
                    NSInteger idx = (self.generatorRoundRobinCursor + offset) % kAMBoardCellCount;
                    if (features[idx].status == AMCellStatusGenerator) {
                        self.generatorRoundRobinCursor = (idx + 1) % kAMBoardCellCount;
                        result.recommendedAction.type = AMActionTapGenerator;
                        result.recommendedAction.targetCellIndex = idx;
                        result.recommendedAction.targetPoint = cellInfos[idx].centerInPoints;
                        result.recommendedAction.reason = @"Tap active generator";
                        break;
                    }
                }
            }
        }

        self.lastBoardDigest = boardDigest;
        self.lastEmptyCount = result.emptyCount;
    }

    free(rgbaBuffer);
    result.analysisDurationMs = ([[NSProcessInfo processInfo] systemUptime] - startT) * 1000.0;
    return result;
}

- (void)recordAttemptedMove:(AMMergeMove *)move fromScanResult:(AMBoardScanResult *)scanResult {
    if (!move || !scanResult) return;
    AMGameplayAction *action = [[AMGameplayAction alloc] init];
    action.type = AMActionMergeDrag;
    action.mergeMove = move;
    [self recordAttemptedAction:action fromScanResult:scanResult];
}

- (void)recordAttemptedAction:(AMGameplayAction *)action fromScanResult:(AMBoardScanResult *)scanResult {
    if (!action || !scanResult) return;
    NSInteger cellCount = (NSInteger)scanResult.cells.count;

    @synchronized (self) {
        self.lastActionType = action.type;
        self.lastEmptyCount = scanResult.emptyCount;

        if (action.type == AMActionMergeDrag && action.mergeMove) {
            AMMergeMove *move = action.mergeMove;
            if (move.sourceIndex < 0 || move.sourceIndex >= cellCount) return;
            if (move.destinationIndex < 0 || move.destinationIndex >= cellCount) return;

            AMBoardCellInfo *srcInfo = scanResult.cells[move.sourceIndex];
            AMBoardCellInfo *dstInfo = scanResult.cells[move.destinationIndex];

            AMCellFeature srcF;
            memset(&srcF, 0, sizeof(srcF));
            srcF.valid = YES;
            srcF.status = srcInfo.status;
            srcF.dHash = srcInfo.dHash;
            srcF.aHash = srcInfo.aHash;
            srcF.meanR = srcInfo.meanR;
            srcF.meanG = srcInfo.meanG;
            srcF.meanB = srcInfo.meanB;
            srcF.stdDevLuma = srcInfo.stdDevLuma;
            if (srcInfo.histogramData.length == sizeof(srcF.hist)) {
                memcpy(srcF.hist, srcInfo.histogramData.bytes, sizeof(srcF.hist));
            }

            AMCellFeature dstF;
            memset(&dstF, 0, sizeof(dstF));
            dstF.valid = YES;
            dstF.status = dstInfo.status;
            dstF.dHash = dstInfo.dHash;
            dstF.aHash = dstInfo.aHash;
            dstF.meanR = dstInfo.meanR;
            dstF.meanG = dstInfo.meanG;
            dstF.meanB = dstInfo.meanB;
            dstF.stdDevLuma = dstInfo.stdDevLuma;
            if (dstInfo.histogramData.length == sizeof(dstF.hist)) {
                memcpy(dstF.hist, dstInfo.histogramData.bytes, sizeof(dstF.hist));
            }

            self.lastSrcIndex = move.sourceIndex;
            self.lastDstIndex = move.destinationIndex;
            self.lastSrcFeature = srcF;
            self.lastDstFeature = dstF;
            self.hasPendingVerification = YES;
        } else if (action.type == AMActionTapGenerator) {
            self.lastSrcIndex = action.targetCellIndex;
            self.lastDstIndex = -1;
            self.generatorTapsCount++;
            self.hasPendingVerification = YES;
        } else if (action.type == AMActionTapOrder || action.type == AMActionTapPopup) {
            self.lastSrcIndex = -1;
            self.lastDstIndex = -1;
            self.hasPendingVerification = YES;
        } else {
            self.hasPendingVerification = NO;
        }
    }
}

@end
