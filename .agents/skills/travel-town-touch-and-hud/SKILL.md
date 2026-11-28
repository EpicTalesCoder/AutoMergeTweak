---
name: travel-town-touch-and-hud
description: Non-jailbreak iOS touch simulation (Tap, Double-Tap, Smoothstep Drag, Swipe), Metal CAMetalLayer frame capture, and floating QA HUD / logging inside injected dylibs. Use when modifying touch dispatch, fixing iOS UIWindowScene attachment, inspecting FPS/scan telemetry, or packaging standalone Non-Jailbreak dylibs.
---

# Travel Town Touch Simulation & QA HUD

## Giả lập cảm ứng (`Sources/AMTouchSimulator.h/.m`)
- **Không phụ thuộc Jailbreak:** Dùng `UITouch` + `UIApplication _touchesEvent` + `sendEvent:`, kèm `dlopen/dlsym` nạp `IOHIDEventCreateDigitizerFingerEvent` và `IOHIDEventSetIntegerValue(0xB0019)` từ `IOKit.framework`.
- **Thao tác hỗ trợ:**
  - `performTapAtPoint:completion:` (Tap đơn cho Generator / Order / Popup, giữ `45ms`).
  - `performDoubleTapAtPoint:completion:` (Tap đúp cách `90ms` để thu thập tài nguyên).
  - `performDragFromPoint:toPoint:duration:completion:` (`Began` → giữ `45ms` → 14 bước `Moved` theo đường cong `smoothstep` không chặn Main Thread → giữ `45ms` → `Ended`).
  - `performSwipeFromPoint:toPoint:duration:completion:` (Vuốt nhanh thanh Order/Inventory).
  - `cancelCurrentDrag` (Gửi `UITouchPhaseCancelled` khi bấm Stop giữa chừng tránh kẹt item).

## Chụp màn hình Metal & QA Telemetry (`Sources/Tweak.xm`, `Sources/AMFloatingMenu.m`)
- **Metal Hook không dùng CydiaSubstrate:** `AutoMerge_LOGOS_DEFAULT_GENERATOR = internal` trong `Makefile` chuyển `%hook CAMetalLayer` sang Objective-C runtime thuần (`objc_getClass` + `method_setImplementation`), loại bỏ hoàn toàn dependency `CydiaSubstrate.framework`.
- **Hiệu ứng Tay mèo & Bong bóng mèo (`Sources/AMCatAssets.h`, `Resources/cat_bubble.png`, `Resources/cat_paw.png`):**
  - Nút nổi kích cỡ bong bóng chat (`56×56 pt`, `@3x` `168×168`) nhúng trực tiếp qua `NSData` không cần bundle phụ bên ngoài.
  - `visualTouchHandler` truyền `AMVisualTouchPhase` (`PrepareTap`, `TapDown`, `PrepareDrag`, `DragMove`, `Ended`, `Cancelled`) để hiển thị tay mèo lướt tới trước khi chạm/kéo, vẽ đường dẫn nét đứt và gợn hồng mà không chặn sự kiện cảm ứng (`userInteractionEnabled = NO`).
- **QA HUD & Log:**
  - Bật `QA HUD: ON` trong Floating Panel để theo dõi `FPS | Scan ms | E/I/G/W/B | M/O/Blk`.
  - Bấm `Run QA Check` để tự kiểm tra ngay pipeline chụp khung hình (`Metal` vs `UIKit`), kích thước lưới 63 ô và thời gian phân tích.
  - Toàn bộ thao tác và sự kiện QA được ghi tự động vào `<AppSandbox>/Documents/AutoMerge_QA.log` (xoay vòng giới hạn 512 KB).

## Quy tắc đóng gói Non-Jailbreak IPA
- `LC_ID_DYLIB` phải là `@executable_path/Frameworks/AutoMerge.dylib` (đã xử lý tự động trong `.github/workflows/build.yml` qua `install_name_tool -id` + `ldid -S`).
- Kiểm tra bằng `otool -L`: tuyệt đối không có `CydiaSubstrate`, `libsubstrate`, `libroot`, hay `ellekit`.
