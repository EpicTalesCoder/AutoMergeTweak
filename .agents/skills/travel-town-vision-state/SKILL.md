---
name: travel-town-vision-state
description: Analyze Travel Town screen frames from Metal/UIKit using CoreGraphics perceptual hashing (dHash + aHash), smoothed RGB histograms, HSV corner badges, and UI overlay detectors for 7x9 merge automation and QA. Use when tuning cell thresholds, board ratios, cobweb/bubble/generator detection, or order bar recognition.
---

# Travel Town Vision & Board State

## Kiến trúc cảm biến (`Sources/AMBoardAnalyzer.h/.m`)
- **Lưới bàn cờ:** `7 × 9` (63 ô vuông chuẩn `1:1`), `x = 0.015`, `y = 0.262`, `w = 0.970`, chiều cao tính theo `cellH = (boardW / 7) * cellAspectScale` (`useSquareCells = YES`) để không bị hụt chiều dọc trên màn hình iPhone 19.5:9. Có thể tinh chỉnh trực tiếp bằng nút `Y−/Y+/H−/H+` trong menu nổi.
- **Vùng Order Bar:** Băng ngang phía trên bàn cờ (`x: 4%..96%`, `y: 13%..25.5%`), tìm cụm nút xanh lá (`H: 95..155`, `S >= 0.45`, `V >= 0.50`, `G - R >= 35`) báo hiệu đơn hàng đủ điều kiện giao.
- **Vùng Popup Overlay:** Kiểm tra độ tối mờ (`luma < 64`) ở hai mép ngoài màn hình (`x: 2.5%` và `97.5%`); nếu bị scrim che tối `>= 78%`, tìm nút CTA xanh lá phía dưới (`[25%..75%] × [60%..86%]`) hoặc nút đóng góc trên phải (`0.87, 0.22`).

## Phân loại 8 trạng thái ô trên bàn cờ
1. `AMCellStatusEmpty`: Độ lệch chuẩn RGB `< 14.0`, `stdDevLuma < 12.5`, `edgeEnergy < 6.5` trên vùng trung tâm `[20%..80%] × [18%..78%]`.
2. `AMCellStatusGenerator`: Góc dưới phải `[69%..97%] × [69%..97%]` chứa `>= 4.5%` pixel tia sét vàng/vàng nhạt/cam (`H: 20..66`, `S >= 0.42`, `V >= 0.68`, `R >= 180`, `G >= 120`, `R - B >= 70`) và vùng lõi góc `[74%..97%]` đạt `>= 2.5%`.
3. `AMCellStatusGeneratorCooldown`: Generator vừa tap 2 lần liên tiếp không làm thay đổi bàn cờ → tạm đưa vào cooldown `10` chu kỳ.
4. `AMCellStatusBubble`: Vùng góc trên trái `[12%..34%]` có highlight phản chiếu trắng/xanh lơ `>= 48%` trong khi tâm vẫn có màu bão hòa (`meanSat >= 0.25`).
5. `AMCellStatusCobweb`: Ô phủ mạng nhện trắng/xám sáng ở 4 góc (`brightRatio >= 0.45`, `meanSat < 0.26`) — **được phép làm đích ghép** trong chế độ `Full Auto`.
6. `AMCellStatusLocked`: Ô bị khóa tối màu hoặc hộp gỗ chưa mở (`meanSat < 0.16 && meanVal < 0.46`, hoặc `darkRatio >= 0.55`).
7. `AMCellStatusImmobile`: Ô bị đánh dấu không di chuyển được bởi Anti-loop sau khi kéo bất động.
8. `AMCellStatusItem`: Vật phẩm thường hợp lệ.

## Quy tắc tinh chỉnh khi đổi độ phân giải
- Bật **Grid: ON** trong Floating Menu để quan sát khung 7×9 + dải Order Bar nét đứt vàng + màu viền từng ô (`Xanh lá` = Item, `Vàng` = Generator, `Cam` = Cooldown, `Tím` = Cobweb, `Xanh dương` = Bubble, `Đỏ` = Locked).
