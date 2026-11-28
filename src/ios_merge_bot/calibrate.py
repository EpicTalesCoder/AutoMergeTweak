"""Grid calibration and cell template extraction helper for Travel Town / merge boards."""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import cv2

from .config import GridConfig, VisionConfig
from .vision import build_grid, draw_debug_overlay, scan_board
from .wda_client import WDAClient


def _parse_point(raw: str) -> tuple[int, int]:
    parts = [int(p.strip()) for p in raw.split(",")]
    if len(parts) != 2:
        raise ValueError(f"Expected X,Y format, got: {raw!r}")
    return parts[0], parts[1]


def _pick_corners_interactive(frame) -> tuple[tuple[int, int], tuple[int, int]]:
    points: list[tuple[int, int]] = []
    preview = frame.copy()
    win_name = "Click TOP-LEFT then BOTTOM-RIGHT of the merge grid (ESC to cancel)"

    def on_mouse(event, x, y, _flags, _param) -> None:
        if event == cv2.EVENT_LBUTTONDOWN and len(points) < 2:
            points.append((x, y))
            cv2.circle(preview, (x, y), 10, (0, 0, 255), -1)
            cv2.imshow(win_name, preview)

    cv2.namedWindow(win_name, cv2.WINDOW_NORMAL)
    cv2.setMouseCallback(win_name, on_mouse)
    cv2.imshow(win_name, preview)
    while len(points) < 2:
        if (cv2.waitKey(30) & 0xFF) == 27:
            cv2.destroyAllWindows()
            raise RuntimeError("Calibration cancelled by user")
    cv2.destroyAllWindows()
    return points[0], points[1]


def extract_grid_cells(frame, grid_cfg: GridConfig, out_dir: Path) -> list[Path]:
    """Slice inner crops of all cells so users can copy optional custom templates."""
    out_dir.mkdir(parents=True, exist_ok=True)
    cells = build_grid(grid_cfg, frame_shape=frame.shape)
    saved: list[Path] = []
    for cell in cells:
        x1, y1, x2, y2 = cell.inner_box_px
        crop = frame[y1:y2, x1:x2]
        out_path = out_dir / f"r{cell.row}_c{cell.col}.png"
        cv2.imwrite(str(out_path), crop)
        saved.append(out_path)
    return saved


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Calibrate 7x9 Travel Town grid or custom pixel grid.")
    parser.add_argument("--wda-url", default="http://localhost:8100", help="WDA base URL")
    parser.add_argument("--image", default=None, help="Use local screenshot PNG instead of live WDA")
    parser.add_argument("--mode", choices=["ratio_square", "pixel_bounds"], default="ratio_square")
    parser.add_argument("--rows", type=int, default=9, help="Number of grid rows")
    parser.add_argument("--cols", type=int, default=7, help="Number of grid columns")
    parser.add_argument("--x-ratio", type=float, default=0.015, help="Left margin ratio for ratio_square")
    parser.add_argument("--y-ratio", type=float, default=0.262, help="Top margin ratio for ratio_square")
    parser.add_argument("--w-ratio", type=float, default=0.970, help="Width ratio for ratio_square")
    parser.add_argument("--aspect-scale", type=float, default=1.0, help="Square cell height scale factor")
    parser.add_argument("--top-left", default=None, help="Grid top-left X,Y px (forces pixel_bounds)")
    parser.add_argument("--bottom-right", default=None, help="Grid bottom-right X,Y px (forces pixel_bounds)")
    parser.add_argument("--interactive", action="store_true", help="Pick corners via mouse click window")
    parser.add_argument("--inner-crop-ratio", type=float, default=0.72, help="Inner cell crop ratio [0.1..1.0]")
    parser.add_argument("--out-config", default="config.local.json", help="Config output file")
    parser.add_argument("--base-config", default="config.example.json", help="Template config JSON")
    parser.add_argument("--preview-out", default="debug/grid_preview.png", help="Where to save grid preview")
    parser.add_argument("--extract-cells-dir", default="debug/extracted_cells", help="Where to dump cell crops")
    args = parser.parse_args(argv)

    if args.image:
        frame = cv2.imread(args.image, cv2.IMREAD_COLOR)
        if frame is None:
            raise FileNotFoundError(f"Could not read image: {args.image}")
    else:
        wda = WDAClient(base_url=args.wda_url)
        try:
            frame = wda.screenshot()
            win_w, win_h = wda.get_window_size()
            print(f"Captured frame {frame.shape[1]}x{frame.shape[0]} px (WDA window {win_w}x{win_h} pt)")
        finally:
            wda.close()

    if args.top_left and args.bottom_right:
        tl = _parse_point(args.top_left)
        br = _parse_point(args.bottom_right)
        grid_cfg = GridConfig(
            rows=args.rows,
            cols=args.cols,
            mode="pixel_bounds",
            top_left_px=tl,
            bottom_right_px=br,
            inner_crop_ratio=args.inner_crop_ratio,
        )
    elif args.interactive or args.mode == "pixel_bounds":
        tl, br = _pick_corners_interactive(frame)
        grid_cfg = GridConfig(
            rows=args.rows,
            cols=args.cols,
            mode="pixel_bounds",
            top_left_px=tl,
            bottom_right_px=br,
            inner_crop_ratio=args.inner_crop_ratio,
        )
    else:
        grid_cfg = GridConfig(
            rows=args.rows,
            cols=args.cols,
            mode="ratio_square",
            board_rect_ratios=(args.x_ratio, args.y_ratio, args.w_ratio, 0.585),
            use_square_cells=True,
            cell_aspect_scale=args.aspect_scale,
            inner_crop_ratio=args.inner_crop_ratio,
        )

    scan = scan_board(frame, grid_cfg, VisionConfig(), templates={}, empty_templates={}, popup_templates={})
    preview_path = Path(args.preview_out)
    preview_path.parent.mkdir(parents=True, exist_ok=True)
    cv2.imwrite(str(preview_path), draw_debug_overlay(frame, scan))
    print(f"Saved grid preview to {preview_path}")

    extract_grid_cells(frame, grid_cfg, Path(args.extract_cells_dir))
    print(f"Extracted {len(scan.grid_cells)} cell crops to {args.extract_cells_dir}")

    base_path = Path(args.base_config)
    config_data = json.loads(base_path.read_text(encoding="utf-8")) if base_path.exists() else {}
    config_data.setdefault("wda", {})["base_url"] = args.wda_url
    grid_dict = {
        "rows": grid_cfg.rows,
        "cols": grid_cfg.cols,
        "mode": grid_cfg.mode,
        "board_rect_ratios": list(grid_cfg.board_rect_ratios),
        "use_square_cells": grid_cfg.use_square_cells,
        "cell_aspect_scale": grid_cfg.cell_aspect_scale,
        "inner_crop_ratio": grid_cfg.inner_crop_ratio,
    }
    if grid_cfg.top_left_px and grid_cfg.bottom_right_px:
        grid_dict["top_left_px"] = list(grid_cfg.top_left_px)
        grid_dict["bottom_right_px"] = list(grid_cfg.bottom_right_px)
    config_data["grid"] = grid_dict

    Path(args.out_config).write_text(json.dumps(config_data, indent=2) + "\n", encoding="utf-8")
    print(f"Saved calibration to {args.out_config}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
