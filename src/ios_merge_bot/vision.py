"""OpenCV + perceptual-hash board vision ported from AMBoardAnalyzer to run on Mac."""

from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
import math
from pathlib import Path

import cv2
import numpy as np

from .config import GridConfig, VisionConfig

IMAGE_EXTENSIONS = {".png", ".jpg", ".jpeg", ".bmp", ".webp"}


class CellStatus(str, Enum):
    """Travel Town 8-state cell taxonomy."""

    EMPTY = "empty"
    ITEM = "item"
    GENERATOR = "generator"
    GENERATOR_COOLDOWN = "generator_cooldown"
    COBWEB = "cobweb"
    LOCKED = "locked"
    BUBBLE = "bubble"
    IMMOBILE = "immobile"


@dataclass(frozen=True)
class GridCell:
    """Pixel geometry for a single board cell."""

    index: int
    row: int
    col: int
    center_px: tuple[int, int]
    box_px: tuple[int, int, int, int]        # (x1, y1, x2, y2)
    inner_box_px: tuple[int, int, int, int]  # (x1, y1, x2, y2)


@dataclass
class CellFeatures:
    """Extracted perceptual hashes, smoothed RGB histogram, and status metrics for a cell."""

    index: int
    row: int
    col: int
    center_px: tuple[int, int]
    status: CellStatus
    dhash: int
    ahash: int
    mean_rgb: tuple[float, float, float]
    std_luma: float
    hist: np.ndarray  # shape (48,), smoothed 16-bin R/G/B normalized per pixel
    label: str = ""
    confidence: float = 0.0


@dataclass
class BoardScanResult:
    """Complete frame observation produced by Mac vision."""

    frame_shape: tuple[int, ...]
    rows: int
    cols: int
    grid_cells: list[GridCell]
    cells: list[CellFeatures]
    board_digest: int
    order_ready_px: tuple[int, int] | None = None
    popup_tap_px: tuple[int, int] | None = None

    def count_status(self, status: CellStatus) -> int:
        return sum(1 for c in self.cells if c.status == status)


def build_grid(grid_cfg: GridConfig, frame_shape: tuple[int, ...] | None = None) -> list[GridCell]:
    """Compute pixel bounding boxes and centers for every cell in the grid."""
    if grid_cfg.mode == "pixel_bounds" and grid_cfg.top_left_px and grid_cfg.bottom_right_px:
        x1, y1 = float(grid_cfg.top_left_px[0]), float(grid_cfg.top_left_px[1])
        x2, y2 = float(grid_cfg.bottom_right_px[0]), float(grid_cfg.bottom_right_px[1])
    else:
        if frame_shape is None:
            raise ValueError("frame_shape is required when grid.mode == 'ratio_square'")
        img_h, img_w = frame_shape[:2]
        rx, ry, rw, rh = grid_cfg.board_rect_ratios
        x1 = img_w * rx
        y1 = img_h * ry
        board_w = img_w * rw
        if grid_cfg.use_square_cells:
            cell_w = board_w / grid_cfg.cols
            board_h = cell_w * grid_cfg.rows * grid_cfg.cell_aspect_scale
        else:
            board_h = img_h * rh
        x2 = x1 + board_w
        y2 = y1 + board_h

    cell_w = (x2 - x1) / grid_cfg.cols
    cell_h = (y2 - y1) / grid_cfg.rows
    margin_ratio = (1.0 - grid_cfg.inner_crop_ratio) / 2.0

    cells: list[GridCell] = []
    for r in range(grid_cfg.rows):
        for c in range(grid_cfg.cols):
            idx = r * grid_cfg.cols + c
            bx1 = round(x1 + c * cell_w)
            by1 = round(y1 + r * cell_h)
            bx2 = round(x1 + (c + 1) * cell_w)
            by2 = round(y1 + (r + 1) * cell_h)

            pad_x = round(cell_w * margin_ratio)
            pad_y = round(cell_h * margin_ratio)
            ix1 = min(bx2 - 1, bx1 + pad_x)
            iy1 = min(by2 - 1, by1 + pad_y)
            ix2 = max(ix1 + 1, bx2 - pad_x)
            iy2 = max(iy1 + 1, by2 - pad_y)

            cx = round((bx1 + bx2) / 2)
            cy = round((by1 + by2) / 2)
            cells.append(
                GridCell(
                    index=idx,
                    row=r,
                    col=c,
                    center_px=(cx, cy),
                    box_px=(bx1, by1, bx2, by2),
                    inner_box_px=(ix1, iy1, ix2, iy2),
                )
            )
    return cells


def load_templates(
    templates_dir: str | Path,
    exclude_subdirs: tuple[str, ...] = ("empty", "popups"),
) -> dict[str, np.ndarray]:
    """Load optional template images recursively; ignore excluded directories."""
    root = Path(templates_dir)
    if not root.exists():
        return {}

    templates: dict[str, np.ndarray] = {}
    for file_path in sorted(root.rglob("*")):
        if not file_path.is_file() or file_path.suffix.lower() not in IMAGE_EXTENSIONS:
            continue
        rel_parts = file_path.relative_to(root).parts
        if rel_parts and rel_parts[0] in exclude_subdirs:
            continue
        img = cv2.imread(str(file_path), cv2.IMREAD_COLOR)
        if img is None:
            continue
        key = file_path.relative_to(root).with_suffix("").as_posix()
        templates[key] = img
    return templates


def _canonical_item_label(template_key: str) -> str:
    return template_key.split("__", 1)[0] if "__" in template_key else template_key


def _match_template_score(crop_bgr: np.ndarray, tmpl_bgr: np.ndarray) -> float:
    ch, cw = crop_bgr.shape[:2]
    th, tw = tmpl_bgr.shape[:2]
    if th > ch or tw > cw:
        scale = min(cw / tw, ch / th)
        tmpl_bgr = cv2.resize(
            tmpl_bgr,
            (max(1, int(tw * scale)), max(1, int(th * scale))),
            interpolation=cv2.INTER_AREA,
        )
    res = cv2.matchTemplate(crop_bgr, tmpl_bgr, cv2.TM_CCOEFF_NORMED)
    _, max_val, _, _ = cv2.minMaxLoc(res)
    return float(max_val)


def rgb_to_hsv_norm(rgb_u8: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Vectorized exact RGB->HSV returning Hue in [0, 360), Sat in [0, 1], Val in [0, 1]."""
    rgb = rgb_u8.astype(np.float32) / 255.0
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    max_c = np.maximum(np.maximum(r, g), b)
    min_c = np.minimum(np.minimum(r, g), b)
    delta = max_c - min_c

    h = np.zeros_like(max_c)
    nz = delta > 1e-6
    r_mask = nz & (max_c == r)
    g_mask = nz & (max_c == g) & (~r_mask)
    b_mask = nz & (~r_mask) & (~g_mask)

    h[r_mask] = 60.0 * np.mod((g[r_mask] - b[r_mask]) / delta[r_mask], 6.0)
    h[g_mask] = 60.0 * (((b[g_mask] - r[g_mask]) / delta[g_mask]) + 2.0)
    h[b_mask] = 60.0 * (((r[b_mask] - g[b_mask]) / delta[b_mask]) + 4.0)
    h = np.where(h < 0.0, h + 360.0, h)

    s = np.where(max_c > 1e-6, delta / np.maximum(max_c, 1e-6), 0.0)
    return h, s, max_c


def _luma_from_rgb(rgb_u8: np.ndarray) -> np.ndarray:
    r = rgb_u8[..., 0].astype(np.int32)
    g = rgb_u8[..., 1].astype(np.int32)
    b = rgb_u8[..., 2].astype(np.int32)
    return np.clip((299 * r + 587 * g + 114 * b) // 1000, 0, 255).astype(np.float32)


def _block_means(arr: np.ndarray, rows: int, cols: int) -> np.ndarray:
    h, w = arr.shape[:2]
    out = np.zeros((rows, cols), dtype=np.float64)
    for gy in range(rows):
        sy0 = (gy * h) // rows
        sy1 = max(sy0 + 1, ((gy + 1) * h) // rows)
        for gx in range(cols):
            sx0 = (gx * w) // cols
            sx1 = max(sx0 + 1, ((gx + 1) * w) // cols)
            out[gy, gx] = float(arr[sy0:sy1, sx0:sx1].mean())
    return out


def compute_dhash(luma: np.ndarray) -> int:
    """Compute 64-bit difference hash (9x8 grid) matching AMBoardAnalyzer."""
    grid = _block_means(luma, 8, 9)
    bits = (grid[:, :8] > grid[:, 1:9]).reshape(-1)
    h = 0
    for idx, flag in enumerate(bits):
        if flag:
            h |= 1 << idx
    return h


def compute_ahash(luma: np.ndarray) -> int:
    """Compute 64-bit average hash (8x8 grid) matching AMBoardAnalyzer."""
    grid = _block_means(luma, 8, 8).reshape(-1)
    avg = float(grid.mean())
    h = 0
    for idx, val in enumerate(grid):
        if val >= avg:
            h |= 1 << idx
    return h


def compute_smoothed_rgb_hist(rgb_u8: np.ndarray) -> np.ndarray:
    """Compute 48-bin (16 R + 16 G + 16 B) smoothed normalized histogram."""
    hist = np.zeros(48, dtype=np.float32)
    n = float(rgb_u8.shape[0] * rgb_u8.shape[1])
    if n <= 0:
        return hist
    for ch_idx in range(3):
        bins = (rgb_u8[..., ch_idx].ravel() >> 4).astype(np.int32)
        counts = np.bincount(bins, minlength=16).astype(np.float32)
        smoothed = 0.50 * counts
        smoothed[1:] += 0.25 * counts[:-1]
        smoothed[0] += 0.25 * counts[0]
        smoothed[:-1] += 0.25 * counts[1:]
        smoothed[-1] += 0.25 * counts[-1]
        offset = ch_idx * 16
        hist[offset : offset + 16] = smoothed / n
    return hist


def hamming_distance(a: int, b: int) -> int:
    """Count differing bits between two 64-bit hashes."""
    return (a ^ b).bit_count()


def histogram_intersection(h1: np.ndarray, h2: np.ndarray) -> float:
    """Compute normalized RGB histogram overlap in [0.0, 1.0]."""
    return float(np.minimum(h1, h2).sum() / 3.0)


def mean_color_distance(rgb_a: tuple[float, float, float], rgb_b: tuple[float, float, float]) -> float:
    """Euclidean distance between two mean RGB triplets."""
    return math.sqrt(
        (rgb_a[0] - rgb_b[0]) ** 2 + (rgb_a[1] - rgb_b[1]) ** 2 + (rgb_a[2] - rgb_b[2]) ** 2
    )


def features_match(
    a: CellFeatures,
    b: CellFeatures,
    vision_cfg: VisionConfig,
    ignore_status: bool = False,
) -> tuple[bool, float]:
    """Compare two cell feature descriptors; returns (matched, lower_is_better_score)."""
    if not ignore_status and (a.status != CellStatus.ITEM or b.status != CellStatus.ITEM):
        return False, float("inf")

    if a.label and b.label:
        if a.label == b.label:
            return True, 0.0
        return False, float("inf")

    d_dist = hamming_distance(a.dhash, b.dhash)
    a_dist = hamming_distance(a.ahash, b.ahash)
    hist_overlap = histogram_intersection(a.hist, b.hist)
    color_dist = mean_color_distance(a.mean_rgb, b.mean_rgb)

    if ignore_status:
        ok = (
            d_dist <= vision_cfg.dhash_max_dist
            and a_dist <= vision_cfg.ahash_max_dist
            and hist_overlap >= max(0.0, vision_cfg.hist_overlap_min - 0.02)
            and color_dist <= vision_cfg.color_dist_max
        )
    else:
        ok = (
            d_dist <= vision_cfg.dhash_max_dist
            and a_dist <= vision_cfg.ahash_max_dist
            and (d_dist + a_dist) <= vision_cfg.combined_hash_max_dist
            and hist_overlap >= vision_cfg.hist_overlap_min
            and color_dist <= vision_cfg.color_dist_max
        )

    if not ok:
        return False, float("inf")
    score = float(d_dist + a_dist) + (1.0 - hist_overlap) * 40.0 + color_dist * 0.25
    return True, score


def features_match_cobweb(
    item_feat: CellFeatures,
    cobweb_feat: CellFeatures,
    vision_cfg: VisionConfig,
) -> tuple[bool, float]:
    """Check if an active ITEM matches a cobwebbed cell (prioritized with -4.0 bonus)."""
    if item_feat.status != CellStatus.ITEM or cobweb_feat.status != CellStatus.COBWEB:
        return False, float("inf")

    d_dist = hamming_distance(item_feat.dhash, cobweb_feat.dhash)
    a_dist = hamming_distance(item_feat.ahash, cobweb_feat.ahash)
    hist_overlap = histogram_intersection(item_feat.hist, cobweb_feat.hist)

    ok = (
        d_dist <= vision_cfg.cobweb_hash_max_dist
        and a_dist <= vision_cfg.cobweb_hash_max_dist
        and (d_dist + a_dist) <= vision_cfg.cobweb_combined_hash_max_dist
        and hist_overlap >= vision_cfg.cobweb_hist_overlap_min
    )
    if not ok:
        return False, float("inf")
    score = float(d_dist + a_dist) + (1.0 - hist_overlap) * 20.0 - 4.0
    return True, score


def extract_cell_features(
    frame_bgr: np.ndarray,
    cell: GridCell,
    vision_cfg: VisionConfig,
    templates: dict[str, np.ndarray],
    empty_templates: dict[str, np.ndarray],
) -> CellFeatures:
    """Classify one board cell (8 statuses) and extract perceptual hash + histogram features."""
    img_h, img_w = frame_bgr.shape[:2]
    x0 = max(0, cell.box_px[0])
    y0 = max(0, cell.box_px[1])
    x1 = min(img_w, cell.box_px[2])
    y1 = min(img_h, cell.box_px[3])
    cw = x1 - x0
    ch = y1 - y0

    zero_hist = np.zeros(48, dtype=np.float32)
    if cw < 12 or ch < 12:
        return CellFeatures(
            index=cell.index,
            row=cell.row,
            col=cell.col,
            center_px=cell.center_px,
            status=CellStatus.EMPTY,
            dhash=0,
            ahash=0,
            mean_rgb=(0.0, 0.0, 0.0),
            std_luma=0.0,
            hist=zero_hist,
        )

    cell_bgr = frame_bgr[y0:y1, x0:x1]
    if vision_cfg.blur_kernel >= 3:
        cell_bgr = cv2.GaussianBlur(cell_bgr, (vision_cfg.blur_kernel, vision_cfg.blur_kernel), 0)
    cell_rgb = cv2.cvtColor(cell_bgr, cv2.COLOR_BGR2RGB)

    # 1. Center crop [20%..80%] x [18%..78%] matching AMBoardAnalyzer.
    cx0 = int(cw * 0.20)
    cx1 = max(cx0 + 4, int(cw * 0.80))
    cy0 = int(ch * 0.18)
    cy1 = max(cy0 + 4, int(ch * 0.78))
    center_rgb = cell_rgb[cy0:cy1, cx0:cx1]
    center_bgr = cell_bgr[cy0:cy1, cx0:cx1]

    luma = _luma_from_rgb(center_rgb)
    mean_r = float(center_rgb[..., 0].mean())
    mean_g = float(center_rgb[..., 1].mean())
    mean_b = float(center_rgb[..., 2].mean())
    max_channel_std = float(max(center_rgb[..., 0].std(), center_rgb[..., 1].std(), center_rgb[..., 2].std()))
    std_luma = float(luma.std())

    edge_dx = np.abs(luma[:, 1:] - luma[:, :-1]).mean() if luma.shape[1] > 1 else 0.0
    edge_dy = np.abs(luma[1:, :] - luma[:-1, :]).mean() if luma.shape[0] > 1 else 0.0
    avg_edge_energy = float(edge_dx + edge_dy)

    _, center_sat, center_val = rgb_to_hsv_norm(center_rgb)
    mean_sat = float(center_sat.mean())
    mean_val = float(center_val.mean())

    dhash = compute_dhash(luma)
    ahash = compute_ahash(luma)
    hist = compute_smoothed_rgb_hist(center_rgb)

    # Filter 1: Empty cell (optional empty templates or low variance/edges).
    for tmpl in empty_templates.values():
        if _match_template_score(center_bgr, tmpl) >= vision_cfg.template_match_threshold:
            return CellFeatures(
                cell.index, cell.row, cell.col, cell.center_px, CellStatus.EMPTY,
                dhash, ahash, (mean_r, mean_g, mean_b), std_luma, hist,
            )

    if (
        max_channel_std < vision_cfg.empty_std_threshold
        and std_luma < vision_cfg.empty_luma_std_threshold
        and avg_edge_energy < vision_cfg.empty_edge_energy_threshold
    ):
        return CellFeatures(
            cell.index, cell.row, cell.col, cell.center_px, CellStatus.EMPTY,
            dhash, ahash, (mean_r, mean_g, mean_b), std_luma, hist,
        )

    # Filter 2: Generator lightning bolt in bottom-right [69%..97%] x [69%..97%].
    br_rgb = cell_rgb[int(ch * 0.69) : int(ch * 0.97), int(cw * 0.69) : int(cw * 0.97)]
    if br_rgb.size > 0:
        bh, bs, bv = rgb_to_hsv_norm(br_rgb)
        br_r = br_rgb[..., 0].astype(np.int32)
        br_g = br_rgb[..., 1].astype(np.int32)
        br_b = br_rgb[..., 2].astype(np.int32)
        bolt_mask = (
            (bh >= 20.0) & (bh <= 66.0)
            & (bs >= 0.42) & (bv >= 0.68)
            & (br_r >= 180) & (br_g >= 120) & ((br_r - br_b) >= 70)
        )
        bolt_ratio = float(bolt_mask.mean())
        oy0 = max(0, int(ch * 0.74) - int(ch * 0.69))
        ox0 = max(0, int(cw * 0.74) - int(cw * 0.69))
        outer_mask = bolt_mask[oy0:, ox0:]
        outer_ratio = float(outer_mask.mean()) if outer_mask.size > 0 else 0.0
        if bolt_ratio >= 0.045 and outer_ratio >= 0.025:
            return CellFeatures(
                cell.index, cell.row, cell.col, cell.center_px, CellStatus.GENERATOR,
                dhash, ahash, (mean_r, mean_g, mean_b), std_luma, hist,
            )

    # Filter 3: Locked (dark) vs Cobweb (bright low-sat overlay on 4 corners).
    corner_specs = [
        (0.06, 0.06), (0.76, 0.06),
        (0.06, 0.76), (0.76, 0.76),
    ]
    bright_px = 0
    dark_px = 0
    corner_total = 0
    for fx, fy in corner_specs:
        kx0, ky0 = int(cw * fx), int(ch * fy)
        kx1, ky1 = max(kx0 + 1, kx0 + int(cw * 0.18)), max(ky0 + 1, ky0 + int(ch * 0.18))
        patch = cell_rgb[ky0:ky1, kx0:kx1]
        if patch.size == 0:
            continue
        _, ps, pv = rgb_to_hsv_norm(patch)
        bright_px += int(((ps < 0.20) & (pv > 0.74)).sum())
        dark_px += int(((ps < 0.20) & (pv < 0.42)).sum())
        corner_total += int(ps.size)

    bright_ratio = bright_px / corner_total if corner_total else 0.0
    dark_ratio = dark_px / corner_total if corner_total else 0.0
    is_dark_locked = (mean_sat < 0.16 and mean_val < 0.46 and std_luma > 10.0) or (
        dark_ratio >= 0.55 and mean_sat < 0.22
    )
    if is_dark_locked:
        return CellFeatures(
            cell.index, cell.row, cell.col, cell.center_px, CellStatus.LOCKED,
            dhash, ahash, (mean_r, mean_g, mean_b), std_luma, hist,
        )
    if bright_ratio >= 0.42 and mean_sat < 0.32:
        return CellFeatures(
            cell.index, cell.row, cell.col, cell.center_px, CellStatus.COBWEB,
            dhash, ahash, (mean_r, mean_g, mean_b), std_luma, hist,
        )

    # Filter 4: Bubble specular highlight in top-left [12%..34%].
    bub_rgb = cell_rgb[int(ch * 0.12) : int(ch * 0.34), int(cw * 0.12) : int(cw * 0.34)]
    if bub_rgb.size > 0:
        bh, bs, bv = rgb_to_hsv_norm(bub_rgb)
        spec_mask = ((bv >= 0.88) & (bs <= 0.25)) | ((bh >= 175.0) & (bh <= 215.0) & (bv >= 0.80) & (bs >= 0.20))
        if float(spec_mask.mean()) >= 0.48 and mean_sat >= 0.25:
            return CellFeatures(
                cell.index, cell.row, cell.col, cell.center_px, CellStatus.BUBBLE,
                dhash, ahash, (mean_r, mean_g, mean_b), std_luma, hist,
            )

    # Regular ITEM: check optional labeled templates if provided.
    matched_label = ""
    best_conf = 0.0
    for key, tmpl in templates.items():
        score = _match_template_score(center_bgr, tmpl)
        if score >= vision_cfg.template_match_threshold and score > best_conf:
            best_conf = score
            matched_label = _canonical_item_label(key)

    return CellFeatures(
        index=cell.index,
        row=cell.row,
        col=cell.col,
        center_px=cell.center_px,
        status=CellStatus.ITEM,
        dhash=dhash,
        ahash=ahash,
        mean_rgb=(mean_r, mean_g, mean_b),
        std_luma=std_luma,
        hist=hist,
        label=matched_label,
        confidence=best_conf,
    )


def _green_cta_mask(rgb_u8: np.ndarray) -> np.ndarray:
    h, s, v = rgb_to_hsv_norm(rgb_u8)
    r = rgb_u8[..., 0].astype(np.int32)
    g = rgb_u8[..., 1].astype(np.int32)
    b = rgb_u8[..., 2].astype(np.int32)
    return (
        (h >= 95.0) & (h <= 155.0)
        & (s >= 0.45) & (v >= 0.50)
        & (g >= 140) & ((g - r) >= 35) & ((g - b) >= 30)
    )


def detect_order_ready_button(frame_bgr: np.ndarray) -> tuple[int, int] | None:
    """Detect green ready-to-deliver order button in Travel Town Order Bar (x 4%..96%, y 13%..25.5%)."""
    img_h, img_w = frame_bgr.shape[:2]
    x0, x1 = int(img_w * 0.04), int(img_w * 0.96)
    y0, y1 = int(img_h * 0.13), int(img_h * 0.255)
    if x1 <= x0 + 20 or y1 <= y0 + 16:
        return None

    band_rgb = cv2.cvtColor(frame_bgr[y0:y1:2, x0:x1:2], cv2.COLOR_BGR2RGB)
    mask = _green_cta_mask(band_rgb)
    num_slices = 14
    slice_w = max(1, mask.shape[1] // num_slices)

    best_ratio = 0.0
    best_pt: tuple[int, int] | None = None
    for s in range(num_slices):
        sx0 = s * slice_w
        sx1 = mask.shape[1] if s == num_slices - 1 else min(mask.shape[1], (s + 1) * slice_w)
        sub = mask[:, sx0:sx1]
        if sub.size == 0:
            continue
        ratio = float(sub.mean())
        if ratio > best_ratio:
            best_ratio = ratio
            ys, xs = np.where(sub)
            if ys.size > 0:
                cx = x0 + (sx0 + float(xs.mean())) * 2.0
                cy = y0 + float(ys.mean()) * 2.0
                best_pt = (round(cx), round(cy))

    return best_pt if best_ratio >= 0.14 else None


def detect_popup_overlay(frame_bgr: np.ndarray) -> tuple[int, int] | None:
    """Detect darkened modal scrim at screen edges and return green CTA or top-right close pixel."""
    img_h, img_w = frame_bgr.shape[:2]
    if img_w < 64 or img_h < 64:
        return None

    cols = [max(0, min(img_w - 1, int(img_w * 0.025))), max(0, min(img_w - 1, int(img_w * 0.975)))]
    ys = slice(int(img_h * 0.30), int(img_h * 0.75), 6)
    samples_bgr = frame_bgr[ys, cols]
    samples_rgb = samples_bgr[..., ::-1]
    luma = _luma_from_rgb(samples_rgb)
    if luma.size == 0 or float((luma < 64.0).mean()) < 0.78:
        return None

    bx0, bx1 = int(img_w * 0.25), int(img_w * 0.75)
    by0, by1 = int(img_h * 0.60), int(img_h * 0.86)
    cta_rgb = cv2.cvtColor(frame_bgr[by0:by1:3, bx0:bx1:3], cv2.COLOR_BGR2RGB)
    mask = _green_cta_mask(cta_rgb)
    if int(mask.sum()) >= 40:
        mys, mxs = np.where(mask)
        cx = bx0 + float(mxs.mean()) * 3.0
        cy = by0 + float(mys.mean()) * 3.0
        return round(cx), round(cy)

    return round(img_w * 0.87), round(img_h * 0.22)


def find_template_in_frame(
    frame_bgr: np.ndarray,
    templates: dict[str, np.ndarray],
    threshold: float = 0.82,
) -> tuple[str, tuple[int, int], float] | None:
    """Search full frame for optional explicit popup/button templates."""
    fh, fw = frame_bgr.shape[:2]
    best_hit: tuple[str, tuple[int, int], float] | None = None
    for name, tmpl in templates.items():
        th, tw = tmpl.shape[:2]
        if th > fh or tw > fw:
            continue
        res = cv2.matchTemplate(frame_bgr, tmpl, cv2.TM_CCOEFF_NORMED)
        _, max_val, _, max_loc = cv2.minMaxLoc(res)
        if max_val >= threshold and (best_hit is None or max_val > best_hit[2]):
            cx = max_loc[0] + tw // 2
            cy = max_loc[1] + th // 2
            best_hit = (name, (cx, cy), float(max_val))
    return best_hit


def compute_board_digest(cells: list[CellFeatures]) -> int:
    """Compute FNV-1a board fingerprint to detect whether an action changed board state."""
    digest = 14695981039346656037
    mask64 = (1 << 64) - 1
    status_ord = {s: idx for idx, s in enumerate(CellStatus)}
    for cell in cells:
        digest ^= (cell.dhash + status_ord[cell.status] * 0x9E3779B97F4A7C15) & mask64
        digest = (digest * 1099511628211) & mask64
    return digest


def scan_board(
    frame_bgr: np.ndarray,
    grid_cfg: GridConfig,
    vision_cfg: VisionConfig,
    templates: dict[str, np.ndarray] | None = None,
    empty_templates: dict[str, np.ndarray] | None = None,
    popup_templates: dict[str, np.ndarray] | None = None,
) -> BoardScanResult:
    """Run full Travel Town 7x9 frame analysis on Mac."""
    if templates is None:
        templates = load_templates(vision_cfg.templates_dir)
    if empty_templates is None:
        empty_templates = load_templates(vision_cfg.empty_templates_dir, exclude_subdirs=())

    grid_cells = build_grid(grid_cfg, frame_shape=frame_bgr.shape)
    cells = [
        extract_cell_features(frame_bgr, gc, vision_cfg, templates, empty_templates)
        for gc in grid_cells
    ]

    order_px = detect_order_ready_button(frame_bgr) if vision_cfg.enable_order_detector else None
    popup_px: tuple[int, int] | None = None
    if popup_templates:
        hit = find_template_in_frame(frame_bgr, popup_templates, vision_cfg.template_match_threshold)
        if hit is not None:
            popup_px = hit[1]
    if popup_px is None and vision_cfg.enable_popup_scrim_detector:
        popup_px = detect_popup_overlay(frame_bgr)

    return BoardScanResult(
        frame_shape=frame_bgr.shape,
        rows=grid_cfg.rows,
        cols=grid_cfg.cols,
        grid_cells=grid_cells,
        cells=cells,
        board_digest=compute_board_digest(cells),
        order_ready_px=order_px,
        popup_tap_px=popup_px,
    )


_STATUS_COLORS_BGR: dict[CellStatus, tuple[int, int, int]] = {
    CellStatus.EMPTY: (140, 140, 140),
    CellStatus.ITEM: (0, 210, 0),
    CellStatus.GENERATOR: (0, 220, 255),
    CellStatus.GENERATOR_COOLDOWN: (0, 140, 255),
    CellStatus.COBWEB: (210, 80, 210),
    CellStatus.BUBBLE: (255, 200, 0),
    CellStatus.LOCKED: (0, 0, 220),
    CellStatus.IMMOBILE: (0, 0, 170),
}


def draw_debug_overlay(
    frame_bgr: np.ndarray,
    scan: BoardScanResult,
    move_pair: tuple[tuple[int, int], tuple[int, int]] | None = None,
    tap_px: tuple[int, int] | None = None,
) -> np.ndarray:
    """Render 7x9 grid status colors, Order/Popup targets, and planned move vector."""
    vis = frame_bgr.copy()
    for gc, cell in zip(scan.grid_cells, scan.cells):
        x1, y1, x2, y2 = gc.box_px
        color = _STATUS_COLORS_BGR.get(cell.status, (255, 255, 255))
        cv2.rectangle(vis, (x1, y1), (x2, y2), color, 2)
        tag = cell.label.split("/")[-1][:10] if cell.label else cell.status.value[:4]
        if cell.status != CellStatus.EMPTY:
            cv2.putText(vis, tag, (x1 + 3, y1 + 16), cv2.FONT_HERSHEY_SIMPLEX, 0.42, color, 1)

    if scan.order_ready_px is not None:
        cv2.circle(vis, scan.order_ready_px, 14, (0, 255, 0), 3)
    if scan.popup_tap_px is not None:
        cv2.circle(vis, scan.popup_tap_px, 14, (255, 0, 255), 3)
    if move_pair is not None:
        cv2.arrowedLine(vis, move_pair[0], move_pair[1], (0, 80, 255), 3, tipLength=0.2)
    elif tap_px is not None:
        cv2.circle(vis, tap_px, 16, (0, 165, 255), 3)
    return vis
