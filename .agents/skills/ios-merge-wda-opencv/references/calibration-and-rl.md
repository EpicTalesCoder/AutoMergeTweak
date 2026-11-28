# Travel Town Thresholds, MJPEG Streaming & RL Integration

## 1. Ported Travel Town 7×9 Vision Constants (`src/ios_merge_bot/vision.py`)

These defaults match the tuned parameters from the legacy `AMBoardAnalyzer` tweak:

- **Board Grid (`ratio_square`):** `7 cols × 9 rows`, `board_rect_ratios = [0.015, 0.262, 0.970, 0.585]`, `use_square_cells = True` (`cell_h == cell_w * cell_aspect_scale`).
- **Empty Cell:** Center region `[20%..80%] × [18%..78%]` with `max_channel_std < 14.0`, `std_luma < 12.5`, `avg_edge_energy < 6.5` (or matches `templates/empty/`).
- **Generator (`⚡`):** Bottom-right `[69%..97%] × [69%..97%]` yellow/orange bolt ratio `>= 4.5%` and outer `[74%..97%]` ratio `>= 2.5%` (`H: 20..66°, S >= 0.42, V >= 0.68, R >= 180, G >= 120, R-B >= 70`).
- **Cobweb vs Locked:** 4 corner boxes (`6%..24%`, `76%..94%`); bright low-sat corners (`>= 42%`) $\rightarrow$ `COBWEB` (valid merge unlock target in `full_auto`), dark corners/interior $\rightarrow$ `LOCKED`.
- **Bubble:** Top-left `[12%..34%]` specular white/cyan highlight `>= 48%` with `mean_sat >= 0.25`.
- **Item Pair Matching:** `dHash <= 10`, `aHash <= 10`, `dHash + aHash <= 18`, `hist_overlap >= 0.72`, `mean_rgb_dist <= 30.0`.
- **Cobweb Unlock Matching:** `dHash <= 8`, `aHash <= 8`, `dHash + aHash <= 14`, `hist_overlap >= 0.45`.
- **Order Bar & Popup Scrim:** Order Bar green CTA scanned in `x [4%..96%], y [13%..25.5%]`; Popup scrim checks `luma < 64` along side strips (`x = 2.5%, 97.5%`, `y = 30%..75%`) and taps green CTA in `[25%..75%] × [60%..86%]` or fallback `(0.87, 0.22)`.

## 2. Faster Frame Capture via WDA MJPEG

`GET /screenshot` over USB typically takes ~100–300 ms. To stream faster:

1. Forward the MJPEG port alongside 8100:
   ```bash
   iproxy 9100 9100
   ```
2. Set `"use_mjpeg": true` and `"mjpeg_url": "http://localhost:9100"` in `config.local.json`.
3. `WDAClient.screenshot()` automatically falls back to HTTP `/screenshot` if the MJPEG connection drops.

## 3. Running a Mac-Hosted RL Agent (`export_rl_state`)

Do **not** train RL online against real iPhone taps/drags (real drag + game animation takes ~0.5–1.0 s per step). Instead:

1. Train your `gymnasium` / `PPO` policy on a fast Python board simulator.
2. At runtime on the Mac, call `scan_board()` + `export_rl_state(scan, brain)` from `ios_merge_bot.brain` to obtain the 9×7 `status_grid`, `dhash_grid`, `order_ready`, and `popup_active` observation dictionary, then execute the chosen action through `WDAClient`.
