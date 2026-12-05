"""Menu labels the small VWF draws into fixed cells: the goldens hold them whole inside their windows."""
from __future__ import annotations

from pathlib import Path

import pytest
from kintsuki import Button

from _ff4kintsuki import assert_screenshot_matches_golden, kss_path, load_emu_from_kss, tap

GOLDENS = Path(__file__).parent / "goldens" / "menu_labels"
SPELL_HEADER = (0, 0, 256, 72)  # the school labels' window and the caster's
ROSA, RYDIA, EDGE = 1, 3, 4  # in ff4-late-field.kss's party


@pytest.mark.parametrize("member, schools", [(ROSA, 0), (RYDIA, 1), (EDGE, 0)], ids=["rosa", "rydia", "edge"])
def test_the_spell_schools_fit_their_window(member: int, schools: int, request: pytest.FixtureRequest) -> None:
    """Rosa's Blanche, Rydia's Rituel then Invocation, Edge's Ninjutsu over Rituel's cells."""
    emu = load_emu_from_kss(kss_path("ff4-late-field.kss"), settle_frames=10)
    try:
        tap(emu, Button.X, gap=60)
        tap(emu, Button.DOWN, gap=16)
        tap(emu, Button.A, gap=60)  # Magie
        for _ in range(member):
            tap(emu, Button.DOWN, gap=16)
        tap(emu, Button.A, gap=80)
        for _ in range(schools):
            tap(emu, Button.DOWN, gap=60)
        assert_screenshot_matches_golden(emu, GOLDENS / f"{request.node.callspec.id}.png", region=SPELL_HEADER)
    finally:
        emu.close()


def test_the_shop_menu_fits_its_window() -> None:
    """Acheter, Vendre and Sortir, one cursor stop every 6 columns; redrawn by a trip to the buy list, since the
    savestate holds the menu as an older build drew it."""
    emu = load_emu_from_kss(kss_path("ff4-buggy-item-shop-press-a.kss"))
    try:
        emu.run_frames(30)
        tap(emu, Button.A, gap=60)
        tap(emu, Button.B, gap=60)
        assert_screenshot_matches_golden(emu, GOLDENS / "shop.png", region=(0, 0, 256, 80))
    finally:
        emu.close()
