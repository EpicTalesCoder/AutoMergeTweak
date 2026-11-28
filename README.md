# AutoMergeTweak (Mac Brain + iPhone WDA Architecture)

Dự án auto-play & RL cho **Travel Town (lưới vuông 7×9)**, chuyển hướng kiến trúc sang **"Máy tính suy nghĩ — Điện thoại chỉ cài app + WDA"**:

- **Trên iPhone:** Chỉ cần cài app game bình thường (App Store / IPA) và chạy **WebDriverAgent (WDA)** qua cáp Lightning — **không cần nhúng code suy luận hay sửa IPA game** mỗi khi nâng cấp thuật toán.
- **Trên máy Mac (`src/ios_merge_bot/`):** Chạy toàn bộ thị giác máy tính (OpenCV + dHash/aHash + Histogram RGB + nhận diện 8 trạng thái ô + Order Bar + Popup Scrim), bộ não ưu tiên & chống lặp (Anti-loop), và sẵn sàng xuất ma trận trạng thái cho mô hình Reinforcement Learning (`export_rl_state`).

> **Lưu ý:** Phiên bản Tweak nhúng `.dylib`/`.deb` cũ (`v1.0.9`) vẫn được lưu giữ nguyên vẹn trong thư mục `Sources/` và mục [Releases](https://github.com/EpicTalesCoder/AutoMergeTweak/releases) để tham khảo hoặc dùng lại khi cần chạy độc lập trên điện thoại.

---

## Kiến trúc mới: Mac Brain $\leftrightarrow$ iPhone WDA

```text
iPhone (App Travel Town + WDA :8100)
   ▲   │
   │   └── Screenshot PNG / MJPEG (:9100) qua Lightning USB (iproxy)
   │
   └── W3C Touch Actions (Tap / Drag theo iOS Points đã quy đổi từ Retina Pixels)
   │
Mac (Python + OpenCV — src/ios_merge_bot/)
   ├── wda_client.py  : Chụp ảnh, tự quy đổi pixel Retina <-> iOS point, Tap & Drag
   ├── vision.py      : Cắt lưới 7×9 (tỷ lệ 1:1), dHash/aHash + RGB Hist, 8 trạng thái ô, Order/Popup
   ├── brain.py       : State Machine (merge / full_auto / spam_cell), Anti-loop & export_rl_state
   └── calibrate.py   : Kiểm tra khung lưới & trích xuất ảnh từng ô (tùy chọn template riêng)
```

### 3 Chế độ chạy từ Mac (`--mode`)
1. `full_auto` *(Mặc định)*: `Popup` $\rightarrow$ `Order xanh` $\rightarrow$ `Ghép mở khóa Cobweb` $\rightarrow$ `Ghép cặp thường` $\rightarrow$ `Tap Generator (tia sét ⚡)` xoay vòng khi còn $\ge 2$ ô trống.
2. `merge`: Chỉ kéo gộp các cặp vật phẩm thường giống nhau.
3. `spam_cell`: Khóa 1 ô bất kỳ trên lưới (`--spam-cell ROW,COL`) và tap liên tục với tốc độ cao (`0.08s`).

---

## Cài đặt & Kết nối trên máy Mac mới

1. **Clone repo & tạo môi trường Python:**
   ```bash
   git clone https://github.com/EpicTalesCoder/AutoMergeTweak.git
   cd AutoMergeTweak
   brew install libimobiledevice   # cung cấp lệnh iproxy
   python3 -m venv .venv
   .venv/bin/pip install -r requirements.txt
   ```

2. **Cắm cáp Lightning & chuyển tiếp cổng WDA:**
   Mở **WebDriverAgent** trên iPhone, sau đó chạy trên Mac:
   ```bash
   iproxy 8100 8100
   # Tùy chọn thêm MJPEG stream nhanh hơn:
   # iproxy 9100 9100
   ```
   Kiểm tra WDA phản hồi:
   ```bash
   curl -s http://localhost:8100/status
   ```

3. **Kiểm tra khớp lưới 7×9 (Calibration):**
   Mở Travel Town ở màn hình bàn chơi 7×9 trên iPhone, rồi chạy:
   ```bash
   PYTHONPATH=src .venv/bin/python -m ios_merge_bot.calibrate --out-config config.local.json
   ```
   - Mở `debug/grid_preview.png` để kiểm tra 63 ô vuông có ôm sát bàn cờ chưa.
   - Nếu bị lệch nhẹ theo dòng máy, tinh chỉnh `--y-ratio` (mặc định `0.262`) hoặc `--aspect-scale` (mặc định `1.0`).
   - Bot tự nhận diện item bằng `dHash + aHash + Histogram RGB` nên **không cần cắt trước hàng trăm template**; bạn chỉ cần thêm ảnh vào `templates/popups/` nếu gặp popup đặc biệt mà bộ dò scrim tối chưa bắt được.

4. **Chạy thử (`--dry-run`) trước khi điều khiển thật:**
   ```bash
   PYTHONPATH=src .venv/bin/python -m ios_merge_bot.bot \
     --config config.local.json --dry-run --max-steps 5 --debug-dir debug
   ```
   Xem `debug/step_0001.png` để chắc chắn mũi tên ghép và trạng thái ô (`ITEM`, `GENERATOR`, `COBWEB`, `BUBBLE`, `LOCKED`) hiển thị đúng.

5. **Chạy thật:**
   ```bash
   PYTHONPATH=src .venv/bin/python -m ios_merge_bot.bot \
     --config config.local.json --mode full_auto --debug-dir debug
   ```

---

## Agent Skills đi kèm (`.agents/skills/`)

Khi mở repository này bằng Antigravity hoặc AI coding agent khác, hệ thống sẽ tự nhận diện các Skill:
- **`ios-merge-wda-opencv`** *(Mới)*: Hướng dẫn đầy đủ kiến trúc Mac-Brain + iPhone WDA, quy đổi Retina Pixel $\rightarrow$ iOS Point, calibrate 7×9, anti-loop và tích hợp RL.
- **`travel-town-vision-state` / `travel-town-gameplay-brain` / `travel-town-il2cpp-mapper` / `travel-town-touch-and-hud` / `travel-town-qa-runner`**: Bộ 5 skill tham khảo logic Travel Town & bản tweak Objective-C gốc (`Sources/`).

---

## Kiểm thử tự động (Offline)

```bash
PYTHONPATH=src .venv/bin/pytest -v
```
