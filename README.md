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
- **Ba chế độ hoạt động:**
  - `Merge`: Chỉ kéo gộp các cặp vật phẩm giống nhau.
  - `Full Auto`: Tự xử lý Popup → Giao đơn hàng xanh trên Order Bar → Kéo mở khóa ô mạng nhện → Gộp cặp thường → Tap Generator xoay vòng có Cooldown.
  - `Spam ⚡` *(Mới)*: Bấm nút badge **⚡** cạnh nút tròn nổi (hoặc chọn `Chọn ô ⚡` trong menu) rồi chạm vào ô tia sét bất kỳ trên bàn cờ để tự động spam liên tục **chỉ vào đúng ô đó** (tốc độ xuống tới `0.08s`).
- **Lưới chuẩn ô vuông 1:1 & Căn chỉnh trực tiếp:** Tự động tính chiều cao 9 hàng theo đúng chiều rộng mỗi ô (`cellH == cellW`) để không bị hụt 1–2mm chiều dọc trên màn hình tỷ lệ 19.5:9, kèm 4 nút `Y− / Y+ / H− / H+` tinh chỉnh trực tiếp khi bật `Grid: ON` (tự lưu).
- **Bộ lọc đầy đủ:** Bỏ qua ô trống nền cát xen kẽ, Generator tia sét vàng/vàng nhạt/cam (`[69%..97%]`), Bubble viền phản chiếu sáng, ô khóa tối và cặp swap/kẹt (Anti-loop).
- **Giao diện Mèo nổi & Tay mèo thao tác (`Resources/` + `Sources/AMCatAssets.h`):**
  - Nút tròn nổi hiển thị icon mặt mèo kích cỡ bong bóng chat (`56×56 pt`), giữ nguyên trạng thái ON/OFF, đếm số lượt & nút nhanh `⚡` / `⚙`.
  - Khi bot chuẩn bị hoặc thực hiện Click / Drag / Swipe, hiện tay mèo (`cat_paw.png`) kèm đường dẫn nét đứt hồng và vòng gợn khi chạm.
- **QA Tools trong Menu nổi:** `Grid: ON/OFF` (vẽ lưới 7×9 vuông 1:1 + ô đang khóa `⚡` + Order Bar), `QA HUD: ON/OFF` (hiển thị FPS, Scan ms, số ô theo loại), `Run QA Check`, và ghi log QA vào `Documents/AutoMerge_QA.log`.

## Bộ 5 Agent Skills (`.agents/skills/`)
1. `travel-town-il2cpp-mapper`: Đọc `global-metadata.dat` v29/v31 bằng Python (`scripts/inspect_il2cpp.py`) + bản đồ class thực tế `2.12.1841`.
2. `travel-town-vision-state`: Cảm biến CoreGraphics (dHash/aHash, histogram RGB làm mượt, HSV badge, Order Bar, Popup Scrim).
3. `travel-town-gameplay-brain`: State Machine ưu tiên thao tác & chống lặp vô hạn.
4. `travel-town-touch-and-hud`: Giả lập Tap/Double-Tap/Drag/Swipe (`UITouch`/`IOHIDEvent`), Metal `CAMetalLayer` capture, QA HUD & logger.
5. `travel-town-qa-runner`: Bộ unit test 7 kịch bản QA tự động (`scripts/run_qa_tests.sh`).

## Lưu ý khi tự nhúng vào `.ipa` (Non-Jailbreak)
1. Đặt file vào đúng `Payload/<TenApp>.app/Frameworks/AutoMerge.dylib` (viết đúng chữ hoa `Frameworks/` và `AutoMerge.dylib`).
2. Đường dẫn inject vào binary chính là `@executable_path/Frameworks/AutoMerge.dylib`.
3. **Bắt buộc ký lại (Re-sign)** toàn bộ `.ipa` bằng ESign / Sideloadly / Feather / Scarlet trước khi cài lên iPhone.
