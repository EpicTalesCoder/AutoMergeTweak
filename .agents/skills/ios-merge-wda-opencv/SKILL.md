---
name: ios-merge-wda-opencv
description: >-
  Run and develop AutoMergeTweak under the Mac-Brain / Phone-App-Only architecture
  using WebDriverAgent (WDA) over Lightning USB and OpenCV on macOS. Use this skill
  whenever a developer or agent needs to connect an iPhone with WDA, calibrate the
  Travel Town 7x9 grid, convert Retina screenshot pixels to iOS points, tune board
  vision/anti-loop thresholds, export RL state grids, or run ios_merge_bot.
---

# Mac-Brain Merge Automation (iPhone App + WDA $\leftrightarrow$ Mac OpenCV)

In this architecture, **the iPhone only installs/runs the target game app + WebDriverAgent (WDA)**—no custom tweak injection or on-device gameplay logic is needed. **The Mac performs all screen analysis, decision-making, anti-loop verification, and RL inference** in Python (`src/ios_merge_bot/`).

> Legacy on-device Objective-C tweak files (`Sources/`, `Makefile`) remain in the repo for reference only; new automation and AI/RL work belongs in `src/ios_merge_bot/`.

## System Architecture

```text
iPhone (Travel Town App + WDA :8100)
   │  Lightning USB (iproxy 8100 8100)
   ▼
Mac (src/ios_merge_bot/)
   ├── wda_client.py : GET /screenshot (Retina px) + GET /window/size (iOS pt) + W3C /actions
   ├── vision.py     : 7x9 square grid (ratio 0.015, 0.262, 0.970), 8 cell states,
   │                   dHash/aHash + 48-bin RGB hist, Order Bar green button, Popup scrim
   ├── brain.py      : Priority state machine (merge / full_auto / spam_cell),
   │                   Anti-loop verification & blacklist backoff, export_rl_state()
   └── calibrate.py  : Preview grid alignment & extract cell crops
```

**Critical Coordinate Rule:** WDA `/screenshot` returns **native Retina pixels** (e.g., `1170x2532`), while WDA `/actions` expects **logical iOS points** (e.g., `390x844`). Always divide pixel coordinates by `scale = screenshot_px / window_size_pt` (`WDAClient.tap_pixel` and `WDAClient.drag_pixels` do this automatically).

## Setup & Connection Checklist (Mac)

1. **Install dependencies:**
   ```bash
   brew install libimobiledevice   # provides iproxy
   python3 -m venv .venv
   .venv/bin/pip install -r requirements.txt
   ```

2. **Connect iPhone via Lightning & forward WDA port:**
   Ensure WebDriverAgent is running on the iPhone, then start forwarding:
   ```bash
   iproxy 8100 8100
   # Optional higher-FPS stream:
   # iproxy 9100 9100
   ```
   Verify WDA responds:
   ```bash
   curl -s http://localhost:8100/status
   ```

3. **Verify 7×9 Travel Town grid alignment:**
   Open the game board on the iPhone and run:
   ```bash
   PYTHONPATH=src .venv/bin/python -m ios_merge_bot.calibrate --out-config config.local.json
   ```
   - Inspect `debug/grid_preview.png` to confirm the 7×9 square grid boxes align cleanly.
   - Adjust `--y-ratio` (default `0.262`) or `--aspect-scale` (default `1.0`) if your device notch/aspect ratio shifts the board vertically, or pass `--mode pixel_bounds --interactive` for non-Travel-Town grids.
   - Because `vision.py` uses perceptual hashing (`dHash` + `aHash` + 48-bin RGB histogram), **you do not need pre-cropped item templates to start playing**. Add templates to `templates/popups/` only for special modal close buttons that dark-scrim detection misses, or `templates/` for named RL labels.

4. **Dry-run before live control:**
   ```bash
   PYTHONPATH=src .venv/bin/python -m ios_merge_bot.bot \
     --config config.local.json --dry-run --max-steps 5 --debug-dir debug
   ```
   Check `debug/step_0001.png` to confirm cell status boxes (`ITEM` green, `GENERATOR` yellow, `COBWEB` purple, `BUBBLE` cyan, `LOCKED` red) and orange merge arrows.

5. **Run live on iPhone:**
   ```bash
   # Full Auto (Popup -> Order -> Cobweb unlock -> Merge -> Generator round-robin)
   PYTHONPATH=src .venv/bin/python -m ios_merge_bot.bot --config config.local.json --mode full_auto

   # Merge Only
   PYTHONPATH=src .venv/bin/python -m ios_merge_bot.bot --config config.local.json --mode merge

   # Spam 1 specific lightning generator cell at (row, col)
   PYTHONPATH=src .venv/bin/python -m ios_merge_bot.bot --config config.local.json --mode spam_cell --spam-cell 4,3
   ```

## Validation & Troubleshooting

* **Run offline unit tests:**
  ```bash
  PYTHONPATH=src .venv/bin/pytest -v
  ```
* **Taps/drags miss target:** Check `debug/grid_preview.png` and verify `wda_client.compute_scale_factors` uses the raw WDA screenshot size vs `GET /session/<id>/window/size`.
* **Drag behaves like swipe or drops early:** Increase `wda.drag_duration_sec` (`0.35–0.45`) or `wda.drag_hold_sec` (`0.08–0.12`) in `config.local.json`.
* **Max-level items keep swapping or generator is out of energy:** `GameplayBrain` automatically blacklists swapped pairs (15→60 cycles) and cools down dry generators (10 cycles after 2 no-spawn taps).

See [calibration-and-rl.md](./references/calibration-and-rl.md) for threshold references, MJPEG streaming, and connecting `export_rl_state()` to a Gymnasium RL agent.
