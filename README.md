# AutoMergeTweak (Travel Town QA & Auto-Play Bot)

Tweak iOS (Standalone `.dylib` không phụ thuộc `CydiaSubstrate` + gói `.deb`) tích hợp bộ **5 QA & Auto-Play Skills** cho game Merge 7×9 (tối ưu theo kiến trúc **Travel Town `2.12.1841`**).

## Tải trực tiếp trên điện thoại (iPhone / Safari / GitHub App)

👉 **[Nhấn vào đây để mở mục Releases (bản mới nhất)](https://github.com/EpicTalesCoder/AutoMergeTweak/releases/latest)**

Trong mục **Assets** của bản Release mới nhất:
- **`AutoMerge.dylib`** — Bản standalone không phụ thuộc `CydiaSubstrate`, `LC_ID_DYLIB` chuẩn `@executable_path/Frameworks/AutoMerge.dylib`, dùng inject trực tiếp vào `.ipa` (Sideloadly, ESign, Feather, Azule, Cyan...).
- **`com.automerge.tweak_1.0.0_iphoneos-arm.deb`** — Dùng cho máy Jailbreak.
- **`AutoMerge.plist`** — Filter Bundle ID (`io.randomco.travel`).
- **`AutoMerge-iOS-Build.zip`** — Gói nén toàn bộ các file trên.

## Tính năng & Cơ chế QA đã bổ sung
- **Hai chế độ:** `Merge Only` (chỉ kéo gộp cặp hợp lệ) và `Full Auto` (tự xử lý Popup → Giao đơn hàng xanh trên Order Bar → Kéo mở khóa ô mạng nhện → Gộp cặp thường → Tap Generator xoay vòng có tự động Cooldown).
- **Bộ lọc đầy đủ:** Bỏ qua ô trống nền cát xen kẽ, Generator tia sét vàng, Bubble viền phản chiếu sáng, ô khóa tối và cặp swap/kẹt (Anti-loop).
- **QA Tools trong Menu nổi:** `Grid: ON/OFF` (vẽ lưới 7×9 + dải Order Bar), `QA HUD: ON/OFF` (hiển thị FPS, Scan ms, số ô theo loại), `Run QA Check`, và ghi log QA vào `Documents/AutoMerge_QA.log`.

## Bộ 5 Agent Skills (`.agents/skills/`)
1. `travel-town-il2cpp-mapper`: Đọc `global-metadata.dat` v29/v31 bằng Python (`scripts/inspect_il2cpp.py`) + bản đồ class thực tế `2.12.1841`.
2. `travel-town-vision-state`: Cảm biến CoreGraphics (dHash/aHash, histogram RGB làm mượt, HSV badge, Order Bar, Popup Scrim).
3. `travel-town-gameplay-brain`: State Machine ưu tiên thao tác & chống lặp vô hạn.
4. `travel-town-touch-and-hud`: Giả lập Tap/Double-Tap/Drag/Swipe (`UITouch`/`IOHIDEvent`), Metal `CAMetalLayer` capture, QA HUD & logger.
5. `travel-town-qa-runner`: Bộ unit test 6 kịch bản QA tự động (`scripts/run_qa_tests.sh`).

## Lưu ý khi tự nhúng vào `.ipa` (Non-Jailbreak)
1. Đặt file vào đúng `Payload/<TenApp>.app/Frameworks/AutoMerge.dylib` (viết đúng chữ hoa `Frameworks/` và `AutoMerge.dylib`).
2. Đường dẫn inject vào binary chính là `@executable_path/Frameworks/AutoMerge.dylib`.
3. **Bắt buộc ký lại (Re-sign)** toàn bộ `.ipa` bằng ESign / Sideloadly / Feather / Scarlet trước khi cài lên iPhone.
