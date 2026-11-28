"""Main Mac-side runner controlling Travel Town on iPhone via WDA + OpenCV."""

from __future__ import annotations

import argparse
from pathlib import Path
import time

import cv2

from .brain import ActionType, GameplayAction, GameplayBrain
from .config import BotConfig, load_config
from .vision import build_grid, draw_debug_overlay, load_templates, scan_board
from .wda_client import WDAClient


def _parse_cell(raw: str) -> tuple[int, int]:
    parts = [int(p.strip()) for p in raw.split(",")]
    if len(parts) != 2:
        raise ValueError(f"Expected ROW,COL format, got {raw!r}")
    return parts[0], parts[1]


class MergeBot:
    """Runs Mac-side vision + brain and dispatches touch actions to iPhone via WDA."""

    def __init__(self, cfg: BotConfig, wda: WDAClient, debug_dir: Path | None = None) -> None:
        self.cfg = cfg
        self.wda = wda
        self.debug_dir = debug_dir
        self.templates = load_templates(cfg.vision.templates_dir)
        self.empty_templates = load_templates(cfg.vision.empty_templates_dir, exclude_subdirs=())
        self.popup_templates = load_templates(cfg.actions.popup_dismiss_templates_dir, exclude_subdirs=())
        self.brain = GameplayBrain(cfg.vision, total_cells=cfg.grid.rows * cfg.grid.cols)
        self._cached_spam_target: tuple[tuple[int, int], tuple[int, ...]] | None = None

        if self.debug_dir is not None:
            self.debug_dir.mkdir(parents=True, exist_ok=True)

    def _save_debug(self, step_num: int, frame, scan, action: GameplayAction) -> None:
        if self.debug_dir is None:
            return
        move_pair = (action.src_px, action.dst_px) if action.src_px and action.dst_px else None
        tap_px = action.src_px if move_pair is None else None
        overlay = draw_debug_overlay(frame, scan, move_pair=move_pair, tap_px=tap_px)
        cv2.imwrite(str(self.debug_dir / f"step_{step_num:04d}.png"), overlay)

    def _step_spam_cell(self, dry_run: bool) -> GameplayAction:
        if self.cfg.actions.spam_cell is None:
            raise ValueError("actions.spam_cell (ROW,COL) must be configured for spam_cell mode")
        if self._cached_spam_target is None:
            frame = self.wda.screenshot()
            cells = build_grid(self.cfg.grid, frame_shape=frame.shape)
            row, col = self.cfg.actions.spam_cell
            target = next(c for c in cells if c.row == row and c.col == col)
            self._cached_spam_target = (target.center_px, frame.shape)

        center_px, frame_shape = self._cached_spam_target
        if not dry_run:
            self.wda.tap_pixel(center_px[0], center_px[1], frame_shape)
            time.sleep(self.cfg.actions.spam_delay_sec)
        return GameplayAction(
            action_type=ActionType.SPAM_TAP,
            reason=f"Spam cell {self.cfg.actions.spam_cell} at {center_px}",
            src_px=center_px,
        )

    def step(self, step_num: int = 0, dry_run: bool = False) -> GameplayAction:
        """Execute a single observe -> think (Mac) -> act (iPhone WDA) cycle."""
        if self.cfg.actions.mode == "spam_cell":
            return self._step_spam_cell(dry_run=dry_run)

        frame = self.wda.screenshot()
        scan = scan_board(
            frame_bgr=frame,
            grid_cfg=self.cfg.grid,
            vision_cfg=self.cfg.vision,
            templates=self.templates,
            empty_templates=self.empty_templates,
            popup_templates=self.popup_templates,
        )
        action = self.brain.decide(
            scan=scan,
            mode=self.cfg.actions.mode,
            generator_buttons_px=self.cfg.actions.generator_buttons_px,
            min_empty_for_spawn=self.cfg.actions.min_empty_for_spawn,
        )
        self._save_debug(step_num, frame, scan, action)

        if not dry_run:
            if action.action_type == ActionType.MERGE_DRAG and action.src_px and action.dst_px:
                self.wda.drag_pixels(
                    action.src_px,
                    action.dst_px,
                    frame.shape,
                    duration_sec=self.cfg.wda.drag_duration_sec,
                    hold_sec=self.cfg.wda.drag_hold_sec,
                )
                self.brain.record_action(action, scan)
                time.sleep(self.cfg.actions.step_delay_sec)
            elif action.action_type in (ActionType.TAP_POPUP, ActionType.TAP_ORDER, ActionType.TAP_GENERATOR) and action.src_px:
                self.wda.tap_pixel(action.src_px[0], action.src_px[1], frame.shape)
                self.brain.record_action(action, scan)
                delay = (
                    self.cfg.actions.after_spawn_delay_sec
                    if action.action_type == ActionType.TAP_GENERATOR
                    else self.cfg.actions.step_delay_sec
                )
                time.sleep(delay)
            else:
                time.sleep(self.cfg.actions.step_delay_sec)

        return action

    def run(self, max_steps: int | None = None, dry_run: bool = False) -> None:
        """Run continuous Mac-brain automation loop until interrupted or max_steps."""
        limit = self.cfg.actions.max_steps if max_steps is None else max_steps
        step_num = 0
        try:
            while limit <= 0 or step_num < limit:
                step_num += 1
                act = self.step(step_num=step_num, dry_run=dry_run)
                print(
                    f"[step {step_num}] {act.action_type.value}: {act.reason} "
                    f"(merged={self.brain.merged_count}, orders={self.brain.orders_completed_count})"
                )
        except KeyboardInterrupt:
            print("\nStopped by user.")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run Travel Town Mac-side brain over iOS WDA.")
    parser.add_argument("--config", default="config.example.json", help="Path to JSON config file")
    parser.add_argument("--mode", choices=["merge", "full_auto", "spam_cell"], default=None, help="Override play mode")
    parser.add_argument("--spam-cell", default=None, help="ROW,COL to spam when mode=spam_cell")
    parser.add_argument("--max-steps", type=int, default=None, help="Override max steps (0 = infinite)")
    parser.add_argument("--dry-run", action="store_true", help="Analyze board without touching iPhone")
    parser.add_argument("--debug-dir", default=None, help="Optional folder to save annotated step PNGs")
    args = parser.parse_args(argv)

    cfg = load_config(args.config)
    if args.mode is not None or args.spam_cell is not None:
        from dataclasses import replace

        actions_cfg = replace(
            cfg.actions,
            mode=args.mode or cfg.actions.mode,
            spam_cell=_parse_cell(args.spam_cell) if args.spam_cell else cfg.actions.spam_cell,
        )
        cfg = replace(cfg, actions=actions_cfg)

    wda = WDAClient(
        base_url=cfg.wda.base_url,
        mjpeg_url=cfg.wda.mjpeg_url,
        use_mjpeg=cfg.wda.use_mjpeg,
        timeout_sec=cfg.wda.timeout_sec,
    )
    debug_path = Path(args.debug_dir) if args.debug_dir else None
    bot = MergeBot(cfg, wda, debug_dir=debug_path)
    try:
        bot.run(max_steps=args.max_steps, dry_run=args.dry_run)
    finally:
        wda.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
