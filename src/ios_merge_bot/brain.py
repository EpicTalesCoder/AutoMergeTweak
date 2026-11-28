"""Travel Town priority state machine, anti-loop verifier, and RL state exporter."""

from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
from typing import Any

from .config import VisionConfig
from .vision import (
    BoardScanResult,
    CellFeatures,
    CellStatus,
    features_match,
    features_match_cobweb,
    hamming_distance,
)

DEFAULT_SWAP_BLACKLIST_CYCLES = 15
MAX_BLACKLIST_CYCLES = 60
IMMOBILE_BLACKLIST_CYCLES = 12
GENERATOR_COOLDOWN_CYCLES = 10


class ActionType(str, Enum):
    """High-level gameplay actions decided by the Mac brain."""

    NONE = "none"
    MERGE_DRAG = "merge_drag"
    TAP_ORDER = "tap_order"
    TAP_GENERATOR = "tap_generator"
    TAP_POPUP = "tap_popup"
    SPAM_TAP = "spam_tap"


@dataclass(frozen=True)
class GameplayAction:
    """Concrete action to dispatch via WDA."""

    action_type: ActionType
    reason: str
    src_index: int = -1
    dst_index: int = -1
    src_px: tuple[int, int] | None = None
    dst_px: tuple[int, int] | None = None
    is_cobweb_unlock: bool = False
    match_score: float = 0.0


@dataclass
class _BlacklistEntry:
    expires_at_cycle: int
    current_ttl: int
    hash_a: int
    hash_b: int


def _pair_key(idx_a: int, idx_b: int) -> tuple[int, int]:
    return (idx_a, idx_b) if idx_a <= idx_b else (idx_b, idx_a)


class GameplayBrain:
    """Priority-driven merge decision engine with anti-loop verification."""

    def __init__(self, vision_cfg: VisionConfig, total_cells: int = 63) -> None:
        self.vision_cfg = vision_cfg
        self.total_cells = total_cells
        self.scan_cycle = 0
        self.merged_count = 0
        self.orders_completed_count = 0
        self.generator_taps_count = 0
        self.anti_loop_block_count = 0

        self._pair_blacklist: dict[tuple[int, int], _BlacklistEntry] = {}
        self._immobile_until_cycle: dict[int, int] = {}
        self._generator_cooldown_until_cycle: dict[int, int] = {}
        self._generator_no_spawn_streak: dict[int, int] = {}
        self._generator_cursor = 0
        self._external_button_cursor = 0

        self._pending_action: GameplayAction | None = None
        self._last_src_feat: CellFeatures | None = None
        self._last_dst_feat: CellFeatures | None = None
        self._last_empty_count = 0
        self._last_board_digest = 0

    def reset_anti_loop(self) -> None:
        """Clear temporary blacklists and cooldowns."""
        self._pair_blacklist.clear()
        self._immobile_until_cycle.clear()
        self._generator_cooldown_until_cycle.clear()
        self._generator_no_spawn_streak.clear()
        self._pending_action = None
        self._last_src_feat = None
        self._last_dst_feat = None

    def _blacklist_pair(self, src_idx: int, dst_idx: int, cells: list[CellFeatures]) -> None:
        key = _pair_key(src_idx, dst_idx)
        existing = self._pair_blacklist.get(key)
        ttl = min(MAX_BLACKLIST_CYCLES, existing.current_ttl * 2) if existing else DEFAULT_SWAP_BLACKLIST_CYCLES
        self._pair_blacklist[key] = _BlacklistEntry(
            expires_at_cycle=self.scan_cycle + ttl,
            current_ttl=ttl,
            hash_a=cells[key[0]].dhash,
            hash_b=cells[key[1]].dhash,
        )
        self.anti_loop_block_count += 1

    def _verify_previous_action(self, scan: BoardScanResult) -> None:
        if self._pending_action is None:
            return
        act = self._pending_action
        self._pending_action = None
        cells = scan.cells

        if act.action_type == ActionType.MERGE_DRAG and self._last_src_feat and self._last_dst_feat:
            if 0 <= act.src_index < len(cells) and 0 <= act.dst_index < len(cells):
                cur_src = cells[act.src_index]
                cur_dst = cells[act.dst_index]

                swapped = (
                    features_match(cur_src, self._last_dst_feat, self.vision_cfg, ignore_status=True)[0]
                    and features_match(cur_dst, self._last_src_feat, self.vision_cfg, ignore_status=True)[0]
                )
                unchanged = (
                    features_match(cur_src, self._last_src_feat, self.vision_cfg, ignore_status=True)[0]
                    and features_match(cur_dst, self._last_dst_feat, self.vision_cfg, ignore_status=True)[0]
                )

                if swapped:
                    self._blacklist_pair(act.src_index, act.dst_index, cells)
                elif unchanged:
                    self._blacklist_pair(act.src_index, act.dst_index, cells)
                    if cur_src.status == CellStatus.ITEM:
                        self._immobile_until_cycle[act.src_index] = self.scan_cycle + IMMOBILE_BLACKLIST_CYCLES
                elif (
                    cur_src.status == CellStatus.EMPTY
                    or (
                        not features_match(cur_dst, self._last_dst_feat, self.vision_cfg, ignore_status=True)[0]
                        and not features_match(cur_dst, self._last_src_feat, self.vision_cfg, ignore_status=True)[0]
                    )
                ):
                    self.merged_count += 1

        elif act.action_type == ActionType.TAP_GENERATOR and act.src_index >= 0:
            empty_now = scan.count_status(CellStatus.EMPTY)
            changed = (empty_now != self._last_empty_count) or (scan.board_digest != self._last_board_digest)
            if not changed:
                streak = self._generator_no_spawn_streak.get(act.src_index, 0) + 1
                self._generator_no_spawn_streak[act.src_index] = streak
                if streak >= 2:
                    self._generator_cooldown_until_cycle[act.src_index] = self.scan_cycle + GENERATOR_COOLDOWN_CYCLES
                    self._generator_no_spawn_streak[act.src_index] = 0
            else:
                self._generator_no_spawn_streak[act.src_index] = 0

        elif act.action_type == ActionType.TAP_ORDER:
            if scan.order_ready_px is None or scan.board_digest != self._last_board_digest:
                self.orders_completed_count += 1

    def _apply_status_overrides(self, cells: list[CellFeatures]) -> None:
        for cell in cells:
            if cell.status == CellStatus.ITEM and self.scan_cycle < self._immobile_until_cycle.get(cell.index, 0):
                cell.status = CellStatus.IMMOBILE
            elif (
                cell.status == CellStatus.GENERATOR
                and self.scan_cycle < self._generator_cooldown_until_cycle.get(cell.index, 0)
            ):
                cell.status = CellStatus.GENERATOR_COOLDOWN

    def _prune_blacklist(self, cells: list[CellFeatures]) -> None:
        to_delete: list[tuple[int, int]] = []
        for key, entry in self._pair_blacklist.items():
            if self.scan_cycle >= entry.expires_at_cycle:
                to_delete.append(key)
                continue
            a_idx, b_idx = key
            if a_idx >= len(cells) or b_idx >= len(cells):
                to_delete.append(key)
                continue
            ca, cb = cells[a_idx], cells[b_idx]
            if ca.status == CellStatus.EMPTY or cb.status == CellStatus.EMPTY:
                to_delete.append(key)
                continue
            same_direct = (
                hamming_distance(ca.dhash, entry.hash_a) <= 10
                and hamming_distance(cb.dhash, entry.hash_b) <= 10
            )
            same_swapped = (
                hamming_distance(ca.dhash, entry.hash_b) <= 10
                and hamming_distance(cb.dhash, entry.hash_a) <= 10
            )
            if not same_direct and not same_swapped:
                to_delete.append(key)

        for key in to_delete:
            del self._pair_blacklist[key]

    def find_best_merge(self, scan: BoardScanResult, allow_cobweb: bool) -> GameplayAction | None:
        """Select lowest-cost merge pair across active items and optional cobweb unlock targets."""
        cells = scan.cells
        best_action: GameplayAction | None = None
        best_total_score = float("inf")

        for i, ci in enumerate(cells):
            if ci.status != CellStatus.ITEM:
                continue
            for j, cj in enumerate(cells):
                if i == j:
                    continue
                if cj.status == CellStatus.ITEM:
                    if j < i:
                        continue
                    if _pair_key(i, j) in self._pair_blacklist:
                        continue
                    matched, score = features_match(ci, cj, self.vision_cfg)
                    is_cobweb = False
                elif allow_cobweb and cj.status == CellStatus.COBWEB:
                    if _pair_key(i, j) in self._pair_blacklist:
                        continue
                    matched, score = features_match_cobweb(ci, cj, self.vision_cfg)
                    is_cobweb = True
                else:
                    continue

                if not matched:
                    continue
                dist_penalty = (abs(ci.row - cj.row) + abs(ci.col - cj.col)) * 0.15
                total = score + dist_penalty
                if total < best_total_score:
                    best_total_score = total
                    best_action = GameplayAction(
                        action_type=ActionType.MERGE_DRAG,
                        reason="Unlock cobweb merge" if is_cobweb else "Merge matching pair",
                        src_index=i,
                        dst_index=j,
                        src_px=ci.center_px,
                        dst_px=cj.center_px,
                        is_cobweb_unlock=is_cobweb,
                        match_score=score,
                    )
        return best_action

    def decide(
        self,
        scan: BoardScanResult,
        mode: str = "full_auto",
        generator_buttons_px: list[tuple[int, int]] | None = None,
        min_empty_for_spawn: int = 2,
    ) -> GameplayAction:
        """Verify previous move, update anti-loop state, and choose next gameplay action."""
        self.scan_cycle += 1
        self._verify_previous_action(scan)
        self._apply_status_overrides(scan.cells)
        self._prune_blacklist(scan.cells)

        if mode == "merge":
            move = self.find_best_merge(scan, allow_cobweb=False)
            return move or GameplayAction(ActionType.NONE, "No mergeable pairs found")

        if scan.popup_tap_px is not None:
            return GameplayAction(
                action_type=ActionType.TAP_POPUP,
                reason="Dismiss/Claim popup",
                src_px=scan.popup_tap_px,
            )

        if scan.order_ready_px is not None:
            return GameplayAction(
                action_type=ActionType.TAP_ORDER,
                reason="Serve completed order",
                src_px=scan.order_ready_px,
            )

        move = self.find_best_merge(scan, allow_cobweb=True)
        if move is not None:
            return move

        empty_count = scan.count_status(CellStatus.EMPTY)
        if empty_count >= min_empty_for_spawn:
            n = len(scan.cells)
            for offset in range(n):
                idx = (self._generator_cursor + offset) % n
                if scan.cells[idx].status == CellStatus.GENERATOR:
                    self._generator_cursor = (idx + 1) % n
                    return GameplayAction(
                        action_type=ActionType.TAP_GENERATOR,
                        reason=f"Tap generator at ({scan.cells[idx].row},{scan.cells[idx].col})",
                        src_index=idx,
                        src_px=scan.cells[idx].center_px,
                    )

            if generator_buttons_px:
                btn = generator_buttons_px[self._external_button_cursor]
                self._external_button_cursor = (self._external_button_cursor + 1) % len(generator_buttons_px)
                return GameplayAction(
                    action_type=ActionType.TAP_GENERATOR,
                    reason=f"Tap fixed generator button {btn}",
                    src_px=btn,
                )

        return GameplayAction(ActionType.NONE, "Waiting (no pairs and board full or generators cooling down)")

    def record_action(self, action: GameplayAction, scan: BoardScanResult) -> None:
        """Store snapshot of attempted action for verification on the next frame."""
        self._last_empty_count = scan.count_status(CellStatus.EMPTY)
        self._last_board_digest = scan.board_digest

        if action.action_type == ActionType.MERGE_DRAG and 0 <= action.src_index < len(scan.cells):
            self._pending_action = action
            self._last_src_feat = scan.cells[action.src_index]
            self._last_dst_feat = scan.cells[action.dst_index]
        elif action.action_type == ActionType.TAP_GENERATOR:
            self.generator_taps_count += 1
            self._pending_action = action
        elif action.action_type in (ActionType.TAP_ORDER, ActionType.TAP_POPUP):
            self._pending_action = action
        else:
            self._pending_action = None


def export_rl_state(scan: BoardScanResult, brain: GameplayBrain | None = None) -> dict[str, Any]:
    """Export clean Mac-side state observation for a Gymnasium/PPO RL policy."""
    status_code = {s: idx for idx, s in enumerate(CellStatus)}
    status_grid = [[0 for _ in range(scan.cols)] for _ in range(scan.rows)]
    dhash_grid = [[0 for _ in range(scan.cols)] for _ in range(scan.rows)]
    for cell in scan.cells:
        status_grid[cell.row][cell.col] = status_code[cell.status]
        dhash_grid[cell.row][cell.col] = cell.dhash

    return {
        "rows": scan.rows,
        "cols": scan.cols,
        "status_grid": status_grid,
        "dhash_grid": dhash_grid,
        "empty_count": scan.count_status(CellStatus.EMPTY),
        "item_count": scan.count_status(CellStatus.ITEM),
        "generator_count": scan.count_status(CellStatus.GENERATOR),
        "cobweb_count": scan.count_status(CellStatus.COBWEB),
        "order_ready": scan.order_ready_px is not None,
        "popup_active": scan.popup_tap_px is not None,
        "merged_count": brain.merged_count if brain else 0,
    }
