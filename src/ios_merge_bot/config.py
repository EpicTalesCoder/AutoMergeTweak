"""Configuration models and JSON loader for AutoMerge Mac brain (WDA + OpenCV)."""

from __future__ import annotations

from dataclasses import dataclass, field
import json
from pathlib import Path


VALID_GRID_MODES = {"ratio_square", "pixel_bounds"}
VALID_PLAY_MODES = {"merge", "full_auto", "spam_cell"}


@dataclass(frozen=True)
class WDAConfig:
    """Connection and touch gesture timing settings for WebDriverAgent."""

    base_url: str = "http://localhost:8100"
    mjpeg_url: str = "http://localhost:9100"
    use_mjpeg: bool = False
    timeout_sec: float = 10.0
    drag_duration_sec: float = 0.30
    drag_hold_sec: float = 0.05


@dataclass(frozen=True)
class GridConfig:
    """Board grid layout using either Travel Town square ratios or explicit pixels."""

    rows: int = 9
    cols: int = 7
    mode: str = "ratio_square"
    board_rect_ratios: tuple[float, float, float, float] = (0.015, 0.262, 0.970, 0.585)
    use_square_cells: bool = True
    cell_aspect_scale: float = 1.0
    top_left_px: tuple[int, int] | None = None
    bottom_right_px: tuple[int, int] | None = None
    inner_crop_ratio: float = 0.72


@dataclass(frozen=True)
class VisionConfig:
    """Travel Town 7x9 perceptual hashing, HSV badge, and optional template thresholds."""

    templates_dir: str = "templates"
    empty_templates_dir: str = "templates/empty"
    use_perceptual_hash: bool = True
    empty_std_threshold: float = 14.0
    empty_luma_std_threshold: float = 12.5
    empty_edge_energy_threshold: float = 6.5
    template_match_threshold: float = 0.78
    dhash_max_dist: int = 10
    ahash_max_dist: int = 10
    combined_hash_max_dist: int = 18
    hist_overlap_min: float = 0.72
    color_dist_max: float = 30.0
    cobweb_hash_max_dist: int = 8
    cobweb_combined_hash_max_dist: int = 14
    cobweb_hist_overlap_min: float = 0.45
    enable_order_detector: bool = True
    enable_popup_scrim_detector: bool = True
    blur_kernel: int = 0


@dataclass(frozen=True)
class ActionsConfig:
    """Gameplay mode, fixed fallback buttons, spam cell, and loop timings."""

    mode: str = "full_auto"
    spam_cell: tuple[int, int] | None = None
    min_empty_for_spawn: int = 2
    generator_buttons_px: list[tuple[int, int]] = field(default_factory=list)
    popup_dismiss_templates_dir: str = "templates/popups"
    step_delay_sec: float = 0.35
    after_spawn_delay_sec: float = 0.45
    spam_delay_sec: float = 0.08
    max_steps: int = 0


@dataclass(frozen=True)
class BotConfig:
    """Root configuration bundle."""

    wda: WDAConfig = field(default_factory=WDAConfig)
    grid: GridConfig = field(default_factory=GridConfig)
    vision: VisionConfig = field(default_factory=VisionConfig)
    actions: ActionsConfig = field(default_factory=ActionsConfig)


def _as_point(raw: list[int] | tuple[int, int], field_name: str) -> tuple[int, int]:
    if len(raw) != 2:
        raise ValueError(f"{field_name} must contain exactly 2 integers [x, y]")
    return int(raw[0]), int(raw[1])


def _as_ratios(raw: list[float] | tuple[float, ...]) -> tuple[float, float, float, float]:
    if len(raw) != 4:
        raise ValueError("grid.board_rect_ratios must contain 4 floats [x, y, w, h]")
    return float(raw[0]), float(raw[1]), float(raw[2]), float(raw[3])


def _validate_config(cfg: BotConfig) -> None:
    if cfg.grid.rows <= 0 or cfg.grid.cols <= 0:
        raise ValueError("grid.rows and grid.cols must be positive integers")
    if cfg.grid.mode not in VALID_GRID_MODES:
        raise ValueError(f"grid.mode must be one of {sorted(VALID_GRID_MODES)}")
    if cfg.actions.mode not in VALID_PLAY_MODES:
        raise ValueError(f"actions.mode must be one of {sorted(VALID_PLAY_MODES)}")

    if cfg.grid.mode == "pixel_bounds":
        if cfg.grid.top_left_px is None or cfg.grid.bottom_right_px is None:
            raise ValueError("grid.top_left_px and grid.bottom_right_px are required for pixel_bounds mode")
        x1, y1 = cfg.grid.top_left_px
        x2, y2 = cfg.grid.bottom_right_px
        if x2 <= x1 or y2 <= y1:
            raise ValueError("grid.bottom_right_px must be strictly greater than grid.top_left_px")
    else:
        rx, ry, rw, rh = cfg.grid.board_rect_ratios
        if not (0.0 <= rx < 1.0 and 0.0 <= ry < 1.0 and 0.0 < rw <= 1.0 and 0.0 < rh <= 1.0):
            raise ValueError("grid.board_rect_ratios values must lie within (0, 1]")
        if not (0.5 < cfg.grid.cell_aspect_scale < 1.5):
            raise ValueError("grid.cell_aspect_scale must be in (0.5, 1.5)")

    if not (0.1 <= cfg.grid.inner_crop_ratio <= 1.0):
        raise ValueError("grid.inner_crop_ratio must be in [0.1, 1.0]")
    if cfg.vision.blur_kernel < 0 or (cfg.vision.blur_kernel > 0 and cfg.vision.blur_kernel % 2 == 0):
        raise ValueError("vision.blur_kernel must be 0 or a positive odd integer")
    for name, val in [
        ("vision.template_match_threshold", cfg.vision.template_match_threshold),
        ("vision.hist_overlap_min", cfg.vision.hist_overlap_min),
        ("vision.cobweb_hist_overlap_min", cfg.vision.cobweb_hist_overlap_min),
    ]:
        if not (0.0 < val <= 1.0):
            raise ValueError(f"{name} must be in (0.0, 1.0]")

    if cfg.actions.spam_cell is not None:
        sr, sc = cfg.actions.spam_cell
        if not (0 <= sr < cfg.grid.rows and 0 <= sc < cfg.grid.cols):
            raise ValueError("actions.spam_cell must be within [0..rows-1, 0..cols-1]")


def load_config(path: str | Path) -> BotConfig:
    """Load and validate bot configuration from a JSON file."""
    raw = json.loads(Path(path).read_text(encoding="utf-8"))

    wda_raw = raw.get("wda", {})
    wda = WDAConfig(
        base_url=str(wda_raw.get("base_url", "http://localhost:8100")).rstrip("/"),
        mjpeg_url=str(wda_raw.get("mjpeg_url", "http://localhost:9100")),
        use_mjpeg=bool(wda_raw.get("use_mjpeg", False)),
        timeout_sec=float(wda_raw.get("timeout_sec", 10.0)),
        drag_duration_sec=float(wda_raw.get("drag_duration_sec", 0.30)),
        drag_hold_sec=float(wda_raw.get("drag_hold_sec", 0.05)),
    )

    grid_raw = raw.get("grid", {})
    tl_raw = grid_raw.get("top_left_px")
    br_raw = grid_raw.get("bottom_right_px")
    default_mode = "pixel_bounds" if (tl_raw is not None and br_raw is not None and "mode" not in grid_raw) else "ratio_square"
    grid = GridConfig(
        rows=int(grid_raw.get("rows", 9)),
        cols=int(grid_raw.get("cols", 7)),
        mode=str(grid_raw.get("mode", default_mode)),
        board_rect_ratios=_as_ratios(grid_raw.get("board_rect_ratios", [0.015, 0.262, 0.970, 0.585])),
        use_square_cells=bool(grid_raw.get("use_square_cells", True)),
        cell_aspect_scale=float(grid_raw.get("cell_aspect_scale", 1.0)),
        top_left_px=_as_point(tl_raw, "grid.top_left_px") if tl_raw is not None else None,
        bottom_right_px=_as_point(br_raw, "grid.bottom_right_px") if br_raw is not None else None,
        inner_crop_ratio=float(grid_raw.get("inner_crop_ratio", 0.72)),
    )

    vis_raw = raw.get("vision", {})
    vision = VisionConfig(
        templates_dir=str(vis_raw.get("templates_dir", "templates")),
        empty_templates_dir=str(vis_raw.get("empty_templates_dir", "templates/empty")),
        use_perceptual_hash=bool(vis_raw.get("use_perceptual_hash", True)),
        empty_std_threshold=float(vis_raw.get("empty_std_threshold", 14.0)),
        empty_luma_std_threshold=float(vis_raw.get("empty_luma_std_threshold", 12.5)),
        empty_edge_energy_threshold=float(vis_raw.get("empty_edge_energy_threshold", 6.5)),
        template_match_threshold=float(vis_raw.get("template_match_threshold", 0.78)),
        dhash_max_dist=int(vis_raw.get("dhash_max_dist", 10)),
        ahash_max_dist=int(vis_raw.get("ahash_max_dist", 10)),
        combined_hash_max_dist=int(vis_raw.get("combined_hash_max_dist", 18)),
        hist_overlap_min=float(vis_raw.get("hist_overlap_min", 0.72)),
        color_dist_max=float(vis_raw.get("color_dist_max", 30.0)),
        cobweb_hash_max_dist=int(vis_raw.get("cobweb_hash_max_dist", 8)),
        cobweb_combined_hash_max_dist=int(vis_raw.get("cobweb_combined_hash_max_dist", 14)),
        cobweb_hist_overlap_min=float(vis_raw.get("cobweb_hist_overlap_min", 0.45)),
        enable_order_detector=bool(vis_raw.get("enable_order_detector", True)),
        enable_popup_scrim_detector=bool(vis_raw.get("enable_popup_scrim_detector", True)),
        blur_kernel=int(vis_raw.get("blur_kernel", 0)),
    )

    act_raw = raw.get("actions", {})
    buttons = [
        _as_point(pt, f"actions.generator_buttons_px[{idx}]")
        for idx, pt in enumerate(act_raw.get("generator_buttons_px", []))
    ]
    spam_raw = act_raw.get("spam_cell")
    actions = ActionsConfig(
        mode=str(act_raw.get("mode", "full_auto")),
        spam_cell=_as_point(spam_raw, "actions.spam_cell") if spam_raw is not None else None,
        min_empty_for_spawn=int(act_raw.get("min_empty_for_spawn", 2)),
        generator_buttons_px=buttons,
        popup_dismiss_templates_dir=str(act_raw.get("popup_dismiss_templates_dir", "templates/popups")),
        step_delay_sec=float(act_raw.get("step_delay_sec", 0.35)),
        after_spawn_delay_sec=float(act_raw.get("after_spawn_delay_sec", 0.45)),
        spam_delay_sec=float(act_raw.get("spam_delay_sec", 0.08)),
        max_steps=int(act_raw.get("max_steps", 0)),
    )

    cfg = BotConfig(wda=wda, grid=grid, vision=vision, actions=actions)
    _validate_config(cfg)
    return cfg
