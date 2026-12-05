"""The shop lists' hand points at the item's name: the sell list drew its names 8 px under vanilla's hand
(row * 16 + 0x58), where the buy list lines them up (b0 beta). The goldens hold the hand level with the name."""
from __future__ import annotations

from pathlib import Path

import pytest
from _ff4kintsuki import assert_screenshot_matches_golden, kss_path, load_emu_from_kss
from test_showcase import FRESH_SHOP, _play

GOLDENS = Path(__file__).parent / "goldens" / "shop_cursor"


@pytest.mark.parametrize("plays", [[["A"], ["A"]], [["RIGHT", "A"], ["A"]]], ids=["buy", "sell"])
def test_the_hand_is_level_with_the_name(plays: list[list[str]], request: pytest.FixtureRequest) -> None:
    emu = load_emu_from_kss(kss_path("ff4-buggy-item-shop-press-a.kss"))
    try:
        _play(emu, FRESH_SHOP, 40)
        for steps in plays:
            _play(emu, steps, 40)
        assert_screenshot_matches_golden(emu, GOLDENS / f"{request.node.callspec.id}.png")
    finally:
        emu.close()
