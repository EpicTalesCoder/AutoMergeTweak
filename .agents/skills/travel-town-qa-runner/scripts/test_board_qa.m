#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <assert.h>
#import "AMBoardAnalyzer.h"

static void FillRectRGBA(uint8_t *buf, size_t w, size_t h, CGRect rect, uint8_t r, uint8_t g, uint8_t b) {
    NSInteger x0 = MAX(0, (NSInteger)rect.origin.x);
    NSInteger y0 = MAX(0, (NSInteger)rect.origin.y);
    NSInteger x1 = MIN((NSInteger)w, (NSInteger)CGRectGetMaxX(rect));
    NSInteger y1 = MIN((NSInteger)h, (NSInteger)CGRectGetMaxY(rect));
    for (NSInteger y = y0; y < y1; y++) {
        for (NSInteger x = x0; x < x1; x++) {
            uint8_t *p = buf + ((size_t)y * w + (size_t)x) * 4;
            p[0] = r; p[1] = g; p[2] = b; p[3] = 255;
        }
    }
}

static void DrawTestItem(uint8_t *buf, size_t w, size_t h, CGRect cell,
                         uint8_t r1, uint8_t g1, uint8_t b1,
                         uint8_t r2, uint8_t g2, uint8_t b2) {
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.25, cell.origin.y + cell.size.height * 0.22, cell.size.width * 0.50, cell.size.height * 0.25), r1, g1, b1);
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.30, cell.origin.y + cell.size.height * 0.48, cell.size.width * 0.40, cell.size.height * 0.24), r2, g2, b2);
}

static void DrawLightningBadge(uint8_t *buf, size_t w, size_t h, CGRect cell) {
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.72, cell.origin.y + cell.size.height * 0.72, cell.size.width * 0.20, cell.size.height * 0.20), 255, 215, 20);
}

static void DrawTravelTownPaleLightningBadge(uint8_t *buf, size_t w, size_t h, CGRect cell) {
    // Realistic diagonal lightning icon in bottom-right [62%..95%]: amber border + pale-yellow highlight (~5-6% of corner ROI)
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.67, cell.origin.y + cell.size.height * 0.70, cell.size.width * 0.14, cell.size.height * 0.12), 245, 168, 42);
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.72, cell.origin.y + cell.size.height * 0.75, cell.size.width * 0.11, cell.size.height * 0.14), 252, 242, 138);
}

static void DrawBubbleItem(uint8_t *buf, size_t w, size_t h, CGRect cell) {
    DrawTestItem(buf, w, h, cell, 220, 50, 60, 240, 190, 40);
    // Specular cyan-white highlight at top-left bubble rim [12%..34%]
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.13, cell.origin.y + cell.size.height * 0.13, cell.size.width * 0.19, cell.size.height * 0.19), 235, 248, 255);
}

static void DrawCobwebItem(uint8_t *buf, size_t w, size_t h, CGRect cell,
                           uint8_t r1, uint8_t g1, uint8_t b1,
                           uint8_t r2, uint8_t g2, uint8_t b2) {
    // Dimmed item + bright white-gray cobweb corners
    DrawTestItem(buf, w, h, cell, r1, g1, b1, r2, g2, b2);
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.08, cell.origin.y + cell.size.height * 0.08, cell.size.width * 0.16, cell.size.height * 0.16), 225, 225, 225);
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.76, cell.origin.y + cell.size.height * 0.08, cell.size.width * 0.16, cell.size.height * 0.16), 225, 225, 225);
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.08, cell.origin.y + cell.size.height * 0.76, cell.size.width * 0.16, cell.size.height * 0.16), 225, 225, 225);
    FillRectRGBA(buf, w, h, CGRectMake(cell.origin.x + cell.size.width * 0.76, cell.origin.y + cell.size.height * 0.76, cell.size.width * 0.16, cell.size.height * 0.16), 225, 225, 225);
}

static void DrawDarkLockedItem(uint8_t *buf, size_t w, size_t h, CGRect cell) {
    FillRectRGBA(buf, w, h, cell, 62, 62, 66);
    DrawTestItem(buf, w, h, cell, 92, 92, 96, 52, 52, 55);
}

static CGImageRef CreateImageFromRGBA(uint8_t *buf, size_t w, size_t h) {
    NSData *data = [NSData dataWithBytes:buf length:w * h * 4];
    CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGImageRef img = CGImageCreate(w, h, 8, 32, w * 4, cs,
                                   (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big),
                                   prov, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(prov);
    return img;
}

int main(void) {
    @autoreleasepool {
        CGSize vp = CGSizeMake(390, 844);
        size_t w = 780, h = 1688;
        uint8_t *buf = (uint8_t *)calloc(w * h, 4);
        assert(buf != NULL);

        double bw = w * 0.970;
        double cw = bw / 7.0;
        double ch = cw; // Exact 1:1 square cells matching real board geometry
        CGRect boardPx = CGRectMake(w * 0.015, h * 0.262, bw, ch * 9.0);

        CGRect (^cellRect)(int, int) = ^CGRect(int r, int c) {
            return CGRectMake(boardPx.origin.x + c * cw, boardPx.origin.y + r * ch, cw, ch);
        };

        void (^resetBoard)(void) = ^{
            // Bright outer UI background so popup scrim check stays false
            FillRectRGBA(buf, w, h, CGRectMake(0, 0, w, h), 240, 232, 215);
            for (int r = 0; r < 9; r++) {
                for (int c = 0; c < 7; c++) {
                    BOOL light = ((r + c) % 2 == 0);
                    FillRectRGBA(buf, w, h, cellRect(r, c), light ? 226 : 212, light ? 204 : 190, light ? 168 : 154);
                }
            }
        };

        // QA-01 & QA-02: Checkerboard + Generator + Bubble + Locked + Normal Pair
        resetBoard();
        DrawTestItem(buf, w, h, cellRect(1, 1), 220, 50, 60, 240, 190, 40);
        DrawTestItem(buf, w, h, cellRect(3, 4), 220, 50, 60, 240, 190, 40);
        DrawBubbleItem(buf, w, h, cellRect(1, 4)); // Same item inside bubble -> must NOT merge!
        DrawTestItem(buf, w, h, cellRect(0, 0), 40, 140, 230, 200, 230, 250);
        DrawLightningBadge(buf, w, h, cellRect(0, 0));
        DrawDarkLockedItem(buf, w, h, cellRect(5, 2));

        AMBoardAnalyzer *analyzer = [[AMBoardAnalyzer alloc] init];
        analyzer.autoPlayMode = AMAutoPlayModeMergeOnly;

        CGImageRef img1 = CreateImageFromRGBA(buf, w, h);
        AMBoardScanResult *res1 = [analyzer analyzeCGImage:img1 viewportSize:vp];
        CGImageRelease(img1);

        assert((NSInteger)res1.cells.count == 63);
        // Verify 1:1 square cell geometry across all 63 cells
        for (AMBoardCellInfo *cell in res1.cells) {
            assert(fabs(cell.rectInPoints.size.width - cell.rectInPoints.size.height) < 0.05);
        }
        assert(res1.generatorCount == 1);
        assert(res1.bubbleCount == 1);
        assert(res1.lockedCount == 1);
        assert(res1.itemCount == 2);
        assert(res1.emptyCount == 58);
        assert(res1.recommendedAction.type == AMActionMergeDrag);
        assert(res1.suggestedMove.sourceIndex == 1 * 7 + 1);
        assert(res1.suggestedMove.destinationIndex == 3 * 7 + 4);
        printf("[QA-01/02] PASS: 63 cells, generator=%ld, bubble=%ld, locked=%ld\n",
               (long)res1.generatorCount, (long)res1.bubbleCount, (long)res1.lockedCount);

        // QA-06: Anti-loop verification on swap/no-op
        [analyzer recordAttemptedAction:res1.recommendedAction fromScanResult:res1];
        CGImageRef img2 = CreateImageFromRGBA(buf, w, h);
        AMBoardScanResult *res2 = [analyzer analyzeCGImage:img2 viewportSize:vp];
        CGImageRelease(img2);
        assert(res2.previousDragSwappedOrBlocked == YES);
        assert(res2.activeBlacklistCount == 1);
        assert(res2.recommendedAction.type == AMActionNone);
        printf("[QA-06] PASS: Anti-loop blocked stagnant pair\n");

        // QA-03: Full Auto Cobweb target unlock
        resetBoard();
        [analyzer resetCounters];
        analyzer.autoPlayMode = AMAutoPlayModeFullAuto;
        DrawTestItem(buf, w, h, cellRect(2, 1), 220, 60, 70, 245, 195, 45);
        DrawCobwebItem(buf, w, h, cellRect(4, 3), 175, 128, 130, 195, 180, 135);
        CGImageRef img3 = CreateImageFromRGBA(buf, w, h);
        AMBoardScanResult *res3 = [analyzer analyzeCGImage:img3 viewportSize:vp];
        CGImageRelease(img3);
        assert(res3.cobwebCount == 1);
        assert(res3.recommendedAction.type == AMActionMergeDrag);
        assert(res3.recommendedAction.mergeMove.isCobwebUnlock == YES);
        assert(res3.recommendedAction.mergeMove.sourceIndex == 2 * 7 + 1);
        assert(res3.recommendedAction.mergeMove.destinationIndex == 4 * 7 + 3);
        printf("[QA-03] PASS: Full Auto prioritized Item -> Cobweb unlock\n");

        // QA-04: Order Bar Green Serve Button + Popup Dark Scrim
        resetBoard();
        [analyzer resetCounters];
        // Draw green Serve button in order bar [y: 15%..22%, x: 40%..52%]
        FillRectRGBA(buf, w, h, CGRectMake(w * 0.40, h * 0.16, w * 0.12, h * 0.055), 48, 200, 64);
        CGImageRef img4 = CreateImageFromRGBA(buf, w, h);
        AMBoardScanResult *res4 = [analyzer analyzeCGImage:img4 viewportSize:vp];
        CGImageRelease(img4);
        assert(res4.orderReadyDetected == YES);
        assert(res4.recommendedAction.type == AMActionTapOrder);
        printf("[QA-04a] PASS: Order Bar Serve button detected at (%.1f, %.1f)\n",
               res4.orderTapPoint.x, res4.orderTapPoint.y);

        // Dark scrim popup with green Claim button
        FillRectRGBA(buf, w, h, CGRectMake(0, 0, w, h), 20, 22, 26);
        FillRectRGBA(buf, w, h, CGRectMake(w * 0.35, h * 0.70, w * 0.30, h * 0.07), 50, 210, 70);
        CGImageRef img5 = CreateImageFromRGBA(buf, w, h);
        AMBoardScanResult *res5 = [analyzer analyzeCGImage:img5 viewportSize:vp];
        CGImageRelease(img5);
        assert(res5.overlayPopupDetected == YES);
        assert(res5.recommendedAction.type == AMActionTapPopup);
        printf("[QA-04b] PASS: Popup scrim + Claim CTA detected at (%.1f, %.1f)\n",
               res5.popupTapPoint.x, res5.popupTapPoint.y);

        // QA-05: Generator round-robin tap and cooldown after 2 no-spawn taps
        resetBoard();
        [analyzer resetCounters];
        DrawTestItem(buf, w, h, cellRect(0, 0), 40, 140, 230, 200, 230, 250);
        DrawLightningBadge(buf, w, h, cellRect(0, 0));

        CGImageRef imgGen = CreateImageFromRGBA(buf, w, h);
        AMBoardScanResult *rg1 = [analyzer analyzeCGImage:imgGen viewportSize:vp];
        assert(rg1.recommendedAction.type == AMActionTapGenerator);
        assert(rg1.recommendedAction.targetCellIndex == 0);
        [analyzer recordAttemptedAction:rg1.recommendedAction fromScanResult:rg1];

        AMBoardScanResult *rg2 = [analyzer analyzeCGImage:imgGen viewportSize:vp];
        assert(rg2.recommendedAction.type == AMActionTapGenerator);
        [analyzer recordAttemptedAction:rg2.recommendedAction fromScanResult:rg2];

        AMBoardScanResult *rg3 = [analyzer analyzeCGImage:imgGen viewportSize:vp];
        CGImageRelease(imgGen);
        assert(rg3.generatorCooldownCount == 1);
        assert(rg3.recommendedAction.type == AMActionNone);
        printf("[QA-05] PASS: Generator cooldown triggered after 2 empty taps\n");

        // QA-07: Pale-yellow/amber Travel Town lightning bolt detection at bottom rows + Spam Cell center accuracy
        resetBoard();
        [analyzer resetCounters];
        analyzer.autoPlayMode = AMAutoPlayModeSpamCell;
        DrawTestItem(buf, w, h, cellRect(6, 5), 55, 130, 210, 195, 220, 245);
        DrawTravelTownPaleLightningBadge(buf, w, h, cellRect(6, 5));
        CGImageRef imgPaleBolt = CreateImageFromRGBA(buf, w, h);
        AMBoardScanResult *resPale = [analyzer analyzeCGImage:imgPaleBolt viewportSize:vp];
        CGImageRelease(imgPaleBolt);
        AMBoardCellInfo *boltCell = resPale.cells[(NSUInteger)(6 * 7 + 5)];
        assert(boltCell.status == AMCellStatusGenerator);
        CGPoint spamPt = [analyzer centerPointForCellIndex:(6 * 7 + 5) viewportSize:vp];
        assert(fabs(spamPt.x - CGRectGetMidX(boltCell.rectInPoints)) < 0.05);
        assert(fabs(spamPt.y - CGRectGetMidY(boltCell.rectInPoints)) < 0.05);
        printf("[QA-07] PASS: Travel Town amber/pale lightning bolt detected & 1:1 Spam Cell center verified\n");

        // QA-08: Landscape orientation (896x414) keeps all 63 square cells inside bounds
        CGSize vpLand = CGSizeMake(896, 414);
        size_t lw = 1792, lh = 828;
        uint8_t *lbuf = (uint8_t *)calloc(lw * lh, 4);
        assert(lbuf != NULL);
        FillRectRGBA(lbuf, lw, lh, CGRectMake(0, 0, lw, lh), 225, 205, 170);
        CGImageRef imgLand = CreateImageFromRGBA(lbuf, lw, lh);
        AMBoardScanResult *resLand = [analyzer analyzeCGImage:imgLand viewportSize:vpLand];
        CGImageRelease(imgLand);
        free(lbuf);
        assert((NSInteger)resLand.cells.count == 63);
        for (AMBoardCellInfo *c in resLand.cells) {
            assert(c.rectInPoints.size.width > 10.0 && c.rectInPoints.size.height > 10.0);
            assert(fabs(c.rectInPoints.size.width - c.rectInPoints.size.height) < 0.05);
            assert(c.rectInPoints.origin.x >= 0.0 && CGRectGetMaxX(c.rectInPoints) <= vpLand.width + 0.1);
            assert(c.rectInPoints.origin.y >= 0.0 && CGRectGetMaxY(c.rectInPoints) <= vpLand.height + 0.1);
        }
        printf("[QA-08] PASS: Landscape 896x414 keeps 63 1:1 square cells inside viewport\n");

        free(buf);
        printf("ALL 8 QA SCENARIOS PASSED!\n");
    }
    return 0;
}
