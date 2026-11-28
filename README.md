# AutoMergeTweak (7×9 Merge Assistant)

Tweak iOS tự động quét bàn cờ 7×9, lọc ô trống / Generator (tia sét vàng) / ô khóa-mạng nhện, chống lặp vô hạn (Anti-loop), giả lập kéo thả mượt mà và điều khiển qua Floating Menu.

## Tải trực tiếp trên điện thoại (iPhone / Safari / GitHub App)

👉 **[Nhấn vào đây để mở mục Releases (bản mới nhất)](https://github.com/EpicTalesCoder/AutoMergeTweak/releases/latest)**

Trong mục **Assets** của bản Release mới nhất, bạn có thể chạm để tải thẳng từng file:
- **`AutoMerge.dylib`** — Bản standalone **không phụ thuộc CydiaSubstrate**, `LC_ID_DYLIB` chuẩn `@executable_path/Frameworks/AutoMerge.dylib`, dùng để inject trực tiếp vào `.ipa` (Sideloadly, ESign, Feather, Azule, Cyan...).
- **`com.automerge.tweak_1.0.0_iphoneos-arm.deb`** — Dùng cho máy Jailbreak.
- **`AutoMerge.plist`** — File cấu hình filter Bundle ID (`io.randomco.travel`).
- **`AutoMerge-iOS-Build.zip`** — Gói nén toàn bộ các file trên.

## Lưu ý khi tự nhúng vào `.ipa` (Non-Jailbreak)
1. Đặt file vào đúng thư mục `Payload/<TenApp>.app/Frameworks/AutoMerge.dylib` (viết đúng chữ hoa `Frameworks/` và `AutoMerge.dylib`).
2. Đường dẫn inject vào file thực thi chính phải là `@executable_path/Frameworks/AutoMerge.dylib`.
3. **Bắt buộc ký lại (Re-sign)** toàn bộ `.ipa` bằng ESign / Sideloadly / Feather / Scarlet trước khi cài lên iPhone.
