"""Battle names fit their windows: spells their ring slot, commands the command window, attacks the attack-name window.

Item names (test_vwf_asset_widths.py) and monster names (test_bake_names.py) have their own budgets.
"""
from __future__ import annotations

import re
from pathlib import Path

import pytest
from katsuji import VwfFont, render
from katsuji import config as katsuji_config
from kintsuki import Button

from _ff4kintsuki import (
    CECIL_SLOT,
    assert_screenshot_matches_golden,
    kss_path,
    load_emu_from_kss,
    tap,
    wait_for_turn,
    walk_into_battle,
)
from utils.bake_names import SPACE, Glyphs, auto_kern, pointed_records

GEN = Path("build/gen")
SPELL_NAME_TILES = int(re.findall(r"SPELL_NAME_TILES = (\d+)", Path("src/battle/render_defs.i").read_text())[0])
COMMAND_TILES = 6  # the command window's text cells: « Vague noire » fills them, a 7th tile meets the border
ATTACK_NAME_PX = 96  # the attack-name window is 14 cells (battle/magic/patches.s, 0x040e): 12 inside its border
ATTACK_ID_BASE = 0x48  # $34C8 at or past it is an attack name, attack_name_pointers[id - 0x48]
MESSAGE_TYPE, MESSAGE_ID = 0x7E34C7, 0x7E34C8
SHOW_MESSAGE_02 = 0x02CB32  # vanilla's attack-name message
ATTACK_WINDOW = (0, 0, 256, 48)  # the top band: the window, centred
GOLDEN = Path("tests/goldens/battle_attack_name/widest.png")


@pytest.fixture(scope="module")
def font() -> VwfFont:
    if not (GEN / "menu_font.dat").exists():
        pytest.skip("menu_font.dat not built")
    return VwfFont.decode((GEN / "menu_font.dat").read_bytes())


def _widths(font: VwfFont, names: str) -> dict[int, int]:
    """Each named entry's width in pixels, kerned as the baked names are."""
    records = [n.rstrip(bytes([SPACE])) for n in pointed_records((GEN / f"{names}.dat").read_bytes(),
                                                                  (GEN / f"{names}.ptr").read_bytes())]
    kerned = auto_kern(font, Glyphs.of(katsuji_config.load(Path("katsuji.toml")).fonts["menu"]), records)
    return {i: render(kerned, list(n)).shape[1] for i, n in enumerate(records) if n}


def test_every_spell_name_fits_its_ring_slot(font: VwfFont) -> None:
    assert [i for i, w in _widths(font, "magic").items() if w > SPELL_NAME_TILES * 8] == []


def test_every_command_name_fits_the_command_window(font: VwfFont) -> None:
    assert [i for i, w in _widths(font, "battle_commands_nul").items() if w > COMMAND_TILES * 8] == []


def test_every_attack_name_fits_its_window(font: VwfFont) -> None:
    assert [i for i, w in _widths(font, "attack_names").items() if w > ATTACK_NAME_PX] == []


def test_the_widest_attack_name_window_golden(font: VwfFont) -> None:
    """Cecil's spell message, its id swapped for the widest attack name's."""
    widths = _widths(font, "attack_names")
    widest = max(widths, key=widths.__getitem__)
    emu = load_emu_from_kss(kss_path("ff4-before-field-inventory.kss"), settle_frames=60)
    try:
        walk_into_battle(emu)
        wait_for_turn(emu, CECIL_SLOT)
        shown = []

        def swap(_pc: int, _value: int) -> None:
            if emu.read(MESSAGE_TYPE) & 0x70 == 0x40:
                emu.write(MESSAGE_ID, ATTACK_ID_BASE + widest)
                shown.append(emu.frame_count)

        emu.add_exec_callback(SHOW_MESSAGE_02, SHOW_MESSAGE_02, swap)
        tap(emu, Button.DOWN, gap=20)
        for _ in range(3):  # Magie, its school, its first spell
            tap(emu, Button.A, gap=60)
        tap(emu, Button.A, gap=10)  # the target
        for _ in range(40):
            if shown:
                break
            emu.run_frames(10)
        emu.run_frames(25)
        assert shown
        assert_screenshot_matches_golden(emu, GOLDEN, region=ATTACK_WINDOW)
    finally:
        emu.close()
