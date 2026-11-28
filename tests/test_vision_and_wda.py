"""Offline unit tests for Travel Town 7x9 Mac-brain vision, state machine, anti-loop, and WDA client."""

from __future__ import annotations

import base64
import json
from pathlib import Path
import sys
from unittest.mock import MagicMock

import cv2
import numpy as np
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from ios_merge_bot.bot import MergeBot
from ios_merge_bot.brain import ActionType, GameplayBrain, export_rl_state
from ios_merge_bot.calibrate import main as calibrate_main
from ios_merge_bot.config import ActionsConfig, BotConfig, GridConfig, VisionConfig, WDAConfig, load_config
from ios_merge_bot.vision import CellStatus, build_grid, detect_popup_overlay, scan_board
from ios_merge_bot.wda_client import WDAClient, WDAError, compute_scale_factors


def _paint_tile(
    frame: np.ndarray,
    box_px: tuple[int, int, int, int],
    bg_bgr: tuple[int, int, int],
    shape: str,
    fg_bgr: tuple[int, int, int],
    badge: str | None = None,
) -> None:
    x1, y1, x2, y2 = box_px
    cw, ch = x2 - x1, y2 - y1
    tile = np.full((ch, cw, 3), bg_bgr, dtype=np.uint8)
    cx, cy = cw // 2, ch // 2

    if shape == "circle":
        cv2.circle(tile, (cx, cy), min(cw, ch) // 4, fg_bgr, -1)
        cv2.circle(tile, (cx, cy), min(cw, ch) // 7, (255, 255, 255), 2)
    elif shape == "square":
        pad = min(cw, ch) // 4
        cv2.rectangle(tile, (pad, pad), (cw - pad, ch - pad), fg_bgr, -1)
        cv2.line(tile, (pad, pad), (cw - pad, ch - pad), (255, 255, 255), 2)
    elif shape == "triangle":
        pts = np.array([[cx, ch // 5], [cw // 5, 4 * ch // 5], [4 * cw // 5, 4 * ch // 5]])
        cv2.fillPoly(tile, [pts], fg_bgr)

    if badge == "generator":
        # Bright yellow/orange lightning patch in bottom-right [69%..97%]
        bx0, by0 = int(cw * 0.71), int(ch * 0.71)
        bx1, by1 = int(cw * 0.95), int(ch * 0.95)
        cv2.rectangle(tile, (bx0, by0), (bx1, by1), (0, 220, 255), -1)  # BGR yellow
    elif badge == "cobweb":
        # Real Travel Town cobweb desaturates the whole tile under a gray-white veil + bright corners
        veil = np.full_like(tile, (225, 225, 225))
        tile = cv2.addWeighted(tile, 0.45, veil, 0.55, 0)
        for fx, fy in [(0.05, 0.05), (0.75, 0.05), (0.05, 0.75), (0.75, 0.75)]:
            kx0, ky0 = int(cw * fx), int(ch * fy)
            kx1, ky1 = int(cw * (fx + 0.20)), int(ch * (fy + 0.20))
            cv2.rectangle(tile, (kx0, ky0), (kx1, ky1), (235, 235, 235), -1)
    elif badge == "bubble":
        # Specular cyan-white highlight in top-left [12%..34%]
        cv2.rectangle(tile, (int(cw * 0.12), int(ch * 0.12)), (int(cw * 0.34), int(ch * 0.34)), (250, 245, 210), -1)
    elif badge == "locked":
        tile[:] = (30, 30, 30)
        cv2.rectangle(tile, (cw // 4, ch // 4), (3 * cw // 4, 3 * ch // 4), (105, 105, 105), 4)
        cv2.line(tile, (cw // 4, ch // 4), (3 * cw // 4, 3 * ch // 4), (105, 105, 105), 4)
        cv2.line(tile, (3 * cw // 4, ch // 4), (cw // 4, 3 * ch // 4), (105, 105, 105), 4)

    frame[y1:y2, x1:x2] = tile


def _encode_png_b64(img: np.ndarray) -> str:
    ok, buf = cv2.imencode(".png", img)
    assert ok
    return base64.b64encode(buf.tobytes()).decode("ascii")


def test_scale_factor_retina_px_to_pt() -> None:
    scale = compute_scale_factors((2532, 1170, 3), (390, 844))
    assert scale.scale_x == pytest.approx(3.0)
    assert scale.scale_y == pytest.approx(3.0)
    assert scale.px_to_pt(585, 1950) == (195, 650)


def test_load_config_validates_modes_and_bounds(tmp_path: Path) -> None:
    cfg_path = tmp_path / "bad.json"
    cfg_path.write_text(
        json.dumps(
            {
                "grid": {
                    "rows": 3,
                    "cols": 3,
                    "top_left_px": [300, 300],
                    "bottom_right_px": [100, 500],
                }
            }
        ),
        encoding="utf-8",
    )
    with pytest.raises(ValueError, match="bottom_right_px"):
        load_config(cfg_path)

    cfg = load_config(Path(__file__).resolve().parents[1] / "config.example.json")
    assert cfg.grid.rows == 9 and cfg.grid.cols == 7
    assert cfg.grid.mode == "ratio_square"
    assert cfg.actions.mode == "full_auto"


def test_travel_town_7x9_vision_statuses_order_and_popup() -> None:
    grid_cfg = GridConfig(rows=9, cols=7, mode="ratio_square")
    vis_cfg = VisionConfig()
    frame = np.full((1688, 780, 3), (170, 195, 210), dtype=np.uint8)
    cells = build_grid(grid_cfg, frame_shape=frame.shape)
    assert len(cells) == 63

    # Verify square cells: cell_h == cell_w within 1px rounding
    c0 = cells[0].box_px
    assert abs((c0[2] - c0[0]) - (c0[3] - c0[1])) <= 1

    # Paint matching items at (0,0) and (2,1), cobwebbed match at (1,0), bubble at (0,2),
    # generator at (3,3), locked at (4,4)
    _paint_tile(frame, cells[0].box_px, (170, 195, 210), "circle", (220, 60, 40))
    _paint_tile(frame, cells[2 * 7 + 1].box_px, (170, 195, 210), "circle", (220, 60, 40))
    _paint_tile(frame, cells[1 * 7 + 0].box_px, (195, 195, 195), "circle", (220, 60, 40), badge="cobweb")
    _paint_tile(frame, cells[0 * 7 + 2].box_px, (170, 195, 210), "circle", (220, 60, 40), badge="bubble")
    _paint_tile(frame, cells[3 * 7 + 3].box_px, (170, 195, 210), "square", (30, 160, 230), badge="generator")
    _paint_tile(frame, cells[4 * 7 + 4].box_px, (170, 195, 210), "triangle", (100, 100, 100), badge="locked")

    # Green ready Order button in Order Bar band (y 13%..25.5%, x 4%..96%)
    cv2.rectangle(frame, (120, 270), (240, 360), (45, 205, 55), -1)

    scan = scan_board(frame, grid_cfg, vis_cfg, templates={}, empty_templates={}, popup_templates={})
    assert scan.cells[0].status == CellStatus.ITEM
    assert scan.cells[15].status == CellStatus.ITEM
    assert scan.cells[7].status == CellStatus.COBWEB
    assert scan.cells[2].status == CellStatus.BUBBLE
    assert scan.cells[24].status == CellStatus.GENERATOR
    assert scan.cells[32].status == CellStatus.LOCKED
    assert scan.count_status(CellStatus.EMPTY) == 63 - 6
    assert scan.order_ready_px is not None
    assert scan.popup_tap_px is None

    rl_state = export_rl_state(scan)
    assert len(rl_state["status_grid"]) == 9 and len(rl_state["status_grid"][0]) == 7
    assert rl_state["order_ready"] is True

    # Test dark scrim popup overlay detection with green Claim button
    popup_frame = frame.copy()
    popup_frame[:, :] = (20, 20, 20)
    cv2.rectangle(popup_frame, (260, 1100), (520, 1220), (40, 210, 50), -1)
    popup_pt = detect_popup_overlay(popup_frame)
    assert popup_pt is not None
    assert 250 <= popup_pt[0] <= 530 and 1090 <= popup_pt[1] <= 1230


def test_gameplay_brain_priority_and_anti_loop() -> None:
    grid_cfg = GridConfig(rows=3, cols=3, mode="pixel_bounds", top_left_px=(0, 0), bottom_right_px=(300, 300))
    vis_cfg = VisionConfig()
    brain = GameplayBrain(vis_cfg, total_cells=9)

    base = np.full((300, 300, 3), (170, 195, 210), dtype=np.uint8)
    cells = build_grid(grid_cfg)
    _paint_tile(base, cells[0].box_px, (170, 195, 210), "circle", (220, 60, 40))
    _paint_tile(base, cells[4].box_px, (170, 195, 210), "circle", (220, 60, 40))
    _paint_tile(base, cells[2].box_px, (170, 195, 210), "square", (30, 160, 230), badge="generator")

    # 1. Merge mode selects the matching pair (0, 4)
    scan1 = scan_board(base, grid_cfg, vis_cfg, templates={}, empty_templates={}, popup_templates={})
    act1 = brain.decide(scan1, mode="full_auto")
    assert act1.action_type == ActionType.MERGE_DRAG
    assert {act1.src_index, act1.dst_index} == {0, 4}
    brain.record_action(act1, scan1)

    # 2. Simulate swap max-level items (unchanged visual contents on 0 and 4) -> anti-loop blacklists pair
    # and falls back to tapping the generator at index 2!
    scan2 = scan_board(base, grid_cfg, vis_cfg, templates={}, empty_templates={}, popup_templates={})
    act2 = brain.decide(scan2, mode="full_auto")
    assert brain.anti_loop_block_count == 1
    assert act2.action_type == ActionType.TAP_GENERATOR
    assert act2.src_index == 2
    brain.record_action(act2, scan2)

    # 3. Tap generator twice with no board change -> generator enters cooldown -> NONE
    scan3 = scan_board(base, grid_cfg, vis_cfg, templates={}, empty_templates={}, popup_templates={})
    act3 = brain.decide(scan3, mode="full_auto")
    assert act3.action_type == ActionType.TAP_GENERATOR
    brain.record_action(act3, scan3)

    scan4 = scan_board(base, grid_cfg, vis_cfg, templates={}, empty_templates={}, popup_templates={})
    act4 = brain.decide(scan4, mode="full_auto")
    assert act4.action_type == ActionType.NONE


def test_wda_client_tap_and_drag_with_session_recovery() -> None:
    session = MagicMock()

    def make_resp(status_code: int, payload: dict):
        r = MagicMock()
        r.status_code = status_code
        r.json.return_value = payload
        r.text = json.dumps(payload)
        return r

    frame = np.zeros((200, 100, 3), dtype=np.uint8)
    b64_png = _encode_png_b64(frame)

    session.request.side_effect = [
        make_resp(200, {"value": b64_png}),
        make_resp(200, {"sessionId": "sid-1"}),
        make_resp(200, {"value": {"width": 50, "height": 100}}),
        make_resp(404, {"value": {"error": "invalid session id"}}),
        make_resp(200, {"sessionId": "sid-2"}),
        make_resp(200, {"value": None}),
    ]

    client = WDAClient(base_url="http://localhost:8100", session=session)
    shot = client.screenshot()
    assert shot.shape == (200, 100, 3)

    src_pt, dst_pt = client.drag_pixels((20, 40), (80, 160), shot.shape, duration_sec=0.25)
    assert src_pt == (10, 20)
    assert dst_pt == (40, 80)

    called_paths = [(c.args[0], c.args[1].replace("http://localhost:8100", "")) for c in session.request.call_args_list]
    assert called_paths == [
        ("GET", "/screenshot"),
        ("GET", "/status"),
        ("GET", "/session/sid-1/window/size"),
        ("POST", "/session/sid-1/actions"),
        ("POST", "/session"),
        ("POST", "/session/sid-2/actions"),
    ]


def test_wda_client_raises_on_non_json() -> None:
    session = MagicMock()
    resp = MagicMock()
    resp.status_code = 502
    resp.json.side_effect = ValueError("not json")
    resp.text = "Bad Gateway"
    session.request.return_value = resp

    client = WDAClient(session=session)
    with pytest.raises(WDAError, match="Non-JSON"):
        client.status()


def test_bot_spam_cell_and_calibrate_cli(tmp_path: Path) -> None:
    img_path = tmp_path / "board.png"
    board = np.full((1688, 780, 3), (210, 210, 210), dtype=np.uint8)
    cv2.imwrite(str(img_path), board)

    out_cfg = tmp_path / "config.local.json"
    preview_out = tmp_path / "preview.png"
    cells_dir = tmp_path / "cells"

    rc = calibrate_main(
        [
            "--image",
            str(img_path),
            "--mode",
            "ratio_square",
            "--out-config",
            str(out_cfg),
            "--preview-out",
            str(preview_out),
            "--extract-cells-dir",
            str(cells_dir),
        ]
    )
    assert rc == 0
    assert preview_out.exists()
    assert len(list(cells_dir.glob("*.png"))) == 63

    cfg = BotConfig(
        wda=WDAConfig(),
        grid=GridConfig(rows=9, cols=7, mode="ratio_square"),
        vision=VisionConfig(),
        actions=ActionsConfig(mode="spam_cell", spam_cell=(2, 3), spam_delay_sec=0.0),
    )
    mock_wda = MagicMock()
    mock_wda.screenshot.return_value = board
    bot = MergeBot(cfg, mock_wda)
    act1 = bot.step(step_num=1)
    act2 = bot.step(step_num=2)
    assert act1.action_type == ActionType.SPAM_TAP
    assert act2.action_type == ActionType.SPAM_TAP
    assert mock_wda.screenshot.call_count == 1  # cached spam target after first capture
    assert mock_wda.tap_pixel.call_count == 2
