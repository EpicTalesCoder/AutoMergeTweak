"""Lightweight WebDriverAgent (WDA) HTTP client with Retina point scaling."""

from __future__ import annotations

import base64
from dataclasses import dataclass
from typing import Any

import cv2
import numpy as np
import requests


class WDAError(RuntimeError):
    """Raised when WebDriverAgent returns an error or unexpected payload."""


@dataclass(frozen=True)
class ScaleFactors:
    """Pixel-to-iOS-point scale factors derived from screenshot vs window size."""

    scale_x: float
    scale_y: float

    def px_to_pt(self, x_px: float, y_px: float) -> tuple[int, int]:
        """Convert raw screenshot pixel coordinates into logical iOS points."""
        return round(x_px / self.scale_x), round(y_px / self.scale_y)


def compute_scale_factors(
    frame_shape: tuple[int, ...],
    window_size_pt: tuple[int, int],
) -> ScaleFactors:
    """Compute screenshot-pixel to WDA-point scale ratios."""
    img_h, img_w = frame_shape[:2]
    win_w, win_h = window_size_pt
    if win_w <= 0 or win_h <= 0:
        raise ValueError(f"Invalid WDA window size: {window_size_pt}")
    return ScaleFactors(scale_x=img_w / win_w, scale_y=img_h / win_h)


class WDAClient:
    """Direct W3C WebDriver client for iOS WebDriverAgent over USB/iproxy."""

    def __init__(
        self,
        base_url: str = "http://localhost:8100",
        mjpeg_url: str = "http://localhost:9100",
        use_mjpeg: bool = False,
        timeout_sec: float = 10.0,
        session: requests.Session | None = None,
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.mjpeg_url = mjpeg_url
        self.use_mjpeg = use_mjpeg
        self.timeout_sec = timeout_sec
        self._http = session or requests.Session()
        self._session_id: str | None = None
        self._window_size_pt: tuple[int, int] | None = None
        self._mjpeg_cap: cv2.VideoCapture | None = None

    def _request(self, method: str, path: str, json_body: dict[str, Any] | None = None) -> dict[str, Any]:
        url = f"{self.base_url}{path}"
        resp = self._http.request(method, url, json=json_body, timeout=self.timeout_sec)
        try:
            payload = resp.json()
        except ValueError as exc:
            raise WDAError(f"Non-JSON response from WDA ({resp.status_code}) at {path}: {resp.text[:200]}") from exc
        if resp.status_code >= 400:
            raise WDAError(f"WDA HTTP {resp.status_code} at {path}: {payload}")
        return payload

    def status(self) -> dict[str, Any]:
        """Query WDA /status endpoint to verify device readiness."""
        return self._request("GET", "/status")

    def ensure_session(self, force_new: bool = False) -> str:
        """Return an active WDA session ID, reusing /status or creating one."""
        if self._session_id and not force_new:
            return self._session_id

        if not force_new:
            status_payload = self.status()
            existing_sid = status_payload.get("sessionId")
            if existing_sid:
                self._session_id = str(existing_sid)
                return self._session_id

        created = self._request("POST", "/session", {"capabilities": {}})
        sid = created.get("sessionId") or created.get("value", {}).get("sessionId")
        if not sid:
            raise WDAError(f"Could not obtain WDA sessionId from response: {created}")
        self._session_id = str(sid)
        self._window_size_pt = None
        return self._session_id

    def get_window_size(self, refresh: bool = False) -> tuple[int, int]:
        """Fetch logical screen dimensions (width, height) in iOS points."""
        if self._window_size_pt is not None and not refresh:
            return self._window_size_pt

        sid = self.ensure_session()
        try:
            res = self._request("GET", f"/session/{sid}/window/size")
        except WDAError:
            sid = self.ensure_session(force_new=True)
            res = self._request("GET", f"/session/{sid}/window/size")

        val = res.get("value", {})
        width = int(val["width"])
        height = int(val["height"])
        self._window_size_pt = (width, height)
        return self._window_size_pt

    def _read_mjpeg_frame(self) -> np.ndarray | None:
        if self._mjpeg_cap is None or not self._mjpeg_cap.isOpened():
            self._mjpeg_cap = cv2.VideoCapture(self.mjpeg_url)
        if not self._mjpeg_cap.isOpened():
            return None
        # Drain stale buffered frames when possible so vision sees fresh UI state.
        ok, frame = self._mjpeg_cap.read()
        if not ok or frame is None:
            self._mjpeg_cap.release()
            self._mjpeg_cap = None
            return None
        return frame

    def screenshot(self) -> np.ndarray:
        """Capture current iPhone frame as an OpenCV BGR image."""
        if self.use_mjpeg:
            frame = self._read_mjpeg_frame()
            if frame is not None:
                return frame

        payload = self._request("GET", "/screenshot")
        b64_png = payload.get("value")
        if not isinstance(b64_png, str) or not b64_png:
            raise WDAError("WDA /screenshot returned empty image data")
        img_bytes = base64.b64decode(b64_png)
        arr = np.frombuffer(img_bytes, dtype=np.uint8)
        frame = cv2.imdecode(arr, cv2.IMREAD_COLOR)
        if frame is None:
            raise WDAError("Failed to decode PNG returned by WDA /screenshot")
        return frame

    def _perform_touch_actions(self, actions: list[dict[str, Any]]) -> None:
        body = {
            "actions": [
                {
                    "type": "pointer",
                    "id": "finger1",
                    "parameters": {"pointerType": "touch"},
                    "actions": actions,
                }
            ]
        }
        sid = self.ensure_session()
        try:
            self._request("POST", f"/session/{sid}/actions", body)
        except WDAError:
            # Session may expire if the game or WDA restarted; retry once with a fresh session.
            sid = self.ensure_session(force_new=True)
            self._request("POST", f"/session/{sid}/actions", body)

    def tap_point(self, x_pt: int, y_pt: int) -> None:
        """Tap at logical iOS point coordinates."""
        self._perform_touch_actions(
            [
                {"type": "pointerMove", "duration": 0, "origin": "viewport", "x": int(x_pt), "y": int(y_pt)},
                {"type": "pointerDown", "button": 0},
                {"type": "pause", "duration": 40},
                {"type": "pointerUp", "button": 0},
            ]
        )

    def drag_points(
        self,
        x1_pt: int,
        y1_pt: int,
        x2_pt: int,
        y2_pt: int,
        duration_sec: float = 0.30,
        hold_sec: float = 0.05,
    ) -> None:
        """Drag an item from one logical iOS point to another."""
        hold_ms = max(0, round(hold_sec * 1000))
        move_ms = max(50, round(duration_sec * 1000))
        sequence: list[dict[str, Any]] = [
            {"type": "pointerMove", "duration": 0, "origin": "viewport", "x": int(x1_pt), "y": int(y1_pt)},
            {"type": "pointerDown", "button": 0},
        ]
        if hold_ms > 0:
            sequence.append({"type": "pause", "duration": hold_ms})
        sequence.extend(
            [
                {"type": "pointerMove", "duration": move_ms, "origin": "viewport", "x": int(x2_pt), "y": int(y2_pt)},
                {"type": "pointerUp", "button": 0},
            ]
        )
        self._perform_touch_actions(sequence)

    def tap_pixel(self, x_px: float, y_px: float, frame_shape: tuple[int, ...]) -> tuple[int, int]:
        """Convert screenshot pixel coordinates to iOS points and tap."""
        scale = compute_scale_factors(frame_shape, self.get_window_size())
        x_pt, y_pt = scale.px_to_pt(x_px, y_px)
        self.tap_point(x_pt, y_pt)
        return x_pt, y_pt

    def drag_pixels(
        self,
        from_px: tuple[float, float],
        to_px: tuple[float, float],
        frame_shape: tuple[int, ...],
        duration_sec: float = 0.30,
        hold_sec: float = 0.05,
    ) -> tuple[tuple[int, int], tuple[int, int]]:
        """Convert pixel coordinates to iOS points and drag between them."""
        scale = compute_scale_factors(frame_shape, self.get_window_size())
        src_pt = scale.px_to_pt(from_px[0], from_px[1])
        dst_pt = scale.px_to_pt(to_px[0], to_px[1])
        self.drag_points(
            src_pt[0],
            src_pt[1],
            dst_pt[0],
            dst_pt[1],
            duration_sec=duration_sec,
            hold_sec=hold_sec,
        )
        return src_pt, dst_pt

    def close(self) -> None:
        """Release open HTTP and MJPEG stream resources."""
        if self._mjpeg_cap is not None:
            self._mjpeg_cap.release()
            self._mjpeg_cap = None
        self._http.close()
