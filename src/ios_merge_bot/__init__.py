"""iOS Merge Game automation toolkit using WDA + OpenCV."""

__all__ = [
    "BotConfig",
    "WDAClient",
    "load_config",
]

from .config import BotConfig, load_config
from .wda_client import WDAClient
