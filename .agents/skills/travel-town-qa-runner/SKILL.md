---
name: travel-town-qa-runner
description: Automated QA verification suite for AutoMergeTweak (CoreGraphics board vision, cobweb unlock, bubble filtering, order bar CTA, popup scrim, generator cooldown, anti-loop, and compiler -Werror checks) plus CI/device validation steps. Use after modifying analyzer/touch/menu code or before releasing a new dylib.
---

# Travel Town QA Runner

## 1. Chạy bộ kiểm thử tự động trên máy (Offline QA Suite)
Chạy lệnh sau tại thư mục `AutoMergeTweak`:
```bash
bash .agents/skills/travel-town-qa-runner/scripts/run_qa_tests.sh
```
Bộ test (`scripts/test_board_qa.m`) kiểm chứng 7 kịch bản với `-Wall -Wextra -Wgnu-folding-constant -Wvla -Werror`:
- **QA-01 (1:1 Square Geometry & Checkerboard):** Xác minh đủ 63 ô (7×9), mỗi ô vuông đúng `width == height` (`cellH = boardW / 7`), phân biệt chính xác ô trống nền cát xen kẽ sáng/tối.
- **QA-02 (Special Filters):** Xác minh lọc Generator tia sét vàng/cam/vàng nhạt, lọc Bubble viền phản chiếu sáng, lọc ô Locked tối.
- **QA-03 (Cobweb Target Unlock):** Ở chế độ `Full Auto`, xác minh kéo `Item` thường đè lên ô `Cobweb` cùng loại được ưu tiên trước.
- **QA-04 (Order Bar & Popup Scrim):** Xác minh phát hiện nút xanh `Serve/Go` ở thanh Order (`y: 13%..25.5%`) và xử lý màn hình tối scrim có nút `Claim` ở popup.
- **QA-05 (Generator Round-Robin & Cooldown):** Xác minh chuyển sang Tap Generator khi hết cặp ghép và tự đưa Generator vào `Cooldown` sau 2 lần tap không sinh vật phẩm.
- **QA-06 (Anti-Loop & Merge Verification):** Xác minh khóa cặp swap/immobile ngay chu kỳ kế tiếp và tăng `mergedCount` khi ghép thành công.
- **QA-07 (Pale/Amber Lightning Bolt & Spam ⚡ Center):** Xác minh nhận diện tia sét Travel Town màu vàng nhạt/viền cam ở hàng dưới và tính đúng tọa độ tâm ô cho chế độ `AMAutoPlayModeSpamCell`.

## 2. Kiểm tra trên CI & thiết bị iOS thật
1. Push code lên `main` để GitHub Actions (`macos-latest`) biên dịch toàn bộ `.m` + `.xm` với Xcode iPhoneOS SDK, kiểm tra `otool -L AutoMerge.dylib` sạch dependency jailbreak và xuất bản lên **GitHub Releases**.
2. Cài IPA đã inject lên iPhone và bấm **`Run QA Check`** trong menu nổi để xác nhận `QA PASS | Metal` (hoặc `UIKit`), kiểm tra `Grid: ON` khớp 63 ô trên thiết bị thật và đọc `<Documents>/AutoMerge_QA.log` sau phiên chạy dài.
