---
name: travel-town-gameplay-brain
description: Priority-driven state machine for Travel Town auto-play and anti-loop recovery across Merge Only and Full Auto modes. Use when adjusting move priority, cobweb unlocking order, generator round-robin tapping, cooldown backoff, or full-board softlock handling.
---

# Travel Town Gameplay Brain

## Ba chế độ vận hành (`AMAutoPlayMode`)
1. **`AMAutoPlayModeMergeOnly` (`Merge`):**
   - Chỉ phát sinh `AMActionMergeDrag` giữa 2 ô `AMCellStatusItem` giống nhau.
   - Bỏ qua hoàn toàn Generator, Bubble, Locked, Cobweb, Order và Popup.
2. **`AMAutoPlayModeFullAuto` (`Full Auto`):**
   Chạy State Machine theo thứ tự ưu tiên từ trên xuống:
   - **P1 — Đóng / Claim Popup (`AMActionTapPopup`):** Giải phóng màn hình khi xuất hiện modal Level-Up, thưởng rương hoặc nhắc nhở.
   - **P2 — Giao đơn hàng hoàn thành (`AMActionTapOrder`):** Nếu thanh Order có nút xanh sẵn sàng giao → Tap trước khi sinh thêm đồ tránh đầy bàn cờ.
   - **P3 — Gộp mở khóa mạng nhện (`AMActionMergeDrag` với `isCobwebUnlock = YES`):** Ưu tiên kéo `Item` thường đè lên ô `Cobweb` khớp `dHash`/`aHash` (trừ `4.0` điểm score để ưu tiên trước).
   - **P4 — Gộp cặp vật phẩm thường (`AMActionMergeDrag`):** So khớp `dHash <= 10`, `aHash <= 10`, `(dDist+aDist) <= 18`, `histOverlap >= 0.72`, `colorDist <= 30.0`, ưu tiên cặp gần nhau.
   - **P5 — Tap Generator xoay vòng (`AMActionTapGenerator`):** Chỉ kích hoạt khi hết cặp ghép, còn ít nhất `>= 2` ô trống (`emptyCount >= 2`), và chọn Generator active theo `generatorRoundRobinCursor`.
3. **`AMAutoPlayModeSpamCell` (`Spam ⚡`):**
   - Người dùng chạm nút badge **⚡** cạnh nút tròn nổi rồi chạm trực tiếp vào ô tia sét trên bàn cờ (`lockedSpamCellIndex`).
   - Bot khóa cố định tọa độ trung tâm ô đó (`centerPointForCellIndex:viewportSize:`) và tap liên tục **chỉ vào ô đã chọn** không cần chụp frame lại, tối ưu cho thao tác xả Energy vào 1 Generator cụ thể (delay tối thiểu `0.08s`).

## Cơ chế chống lặp vô hạn (Anti-Loop)
- **Swap Max-Level:** Nếu sau khi kéo `A -> B`, `A` và `B` đổi chỗ cho nhau → khóa cặp `(min(A,B), max(A,B))` trong `15` chu kỳ (gấp đôi mỗi lần lặp tới tối đa `60` chu kỳ).
- **Kéo bất động (Immobile/Hard-lock):** Nếu `A` và `B` giữ nguyên vị trí → khóa cặp + đánh dấu `A` là `AMCellStatusImmobile` trong `12` chu kỳ.
- **Generator hết lượt / hết Energy:** Nếu tap cùng 1 Generator 2 lần liên tiếp mà `emptyCount` và `boardDigest` không đổi → đánh dấu `AMCellStatusGeneratorCooldown` trong `10` chu kỳ.
- **Tự động mở khóa sớm:** Nếu một trong hai ô thay đổi nội dung hoặc thành ô trống, entry blacklist tự động bị xóa ngay.
