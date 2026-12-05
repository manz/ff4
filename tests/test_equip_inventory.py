"""Equip screen inventory list: a rolling list over the whole inventory.

Once a slot is picked, the list under the equip screen must walk the
inventory in order, one item per row, and render the rows a scroll
reveals - vanilla drew it once, two items per row, which the
single-column item rows turned into every second item and a single
page.
"""
from __future__ import annotations

from itertools import pairwise
from pathlib import Path

import pytest
from _ff4kintsuki import (
    assert_screenshot_matches_golden,
    kss_path,
    load_emu_from_kss,
    tap,
)
from kintsuki import Button

KSS = kss_path("ff4-before-field-inventory.kss")
GOLDENS = Path(__file__).parent / "goldens" / "equip_inventory"
INVENTORY = 0x7E1440
INVENTORY_SLOTS = 48
VISIBLE_ROWS = 6
SCROLL_POS = 0x7E1B2A
CURSOR_ROW = 0x7E1B28
DRAW_ITEM_NAME = 0x019060  # every rendered row's name goes through here
EQUIP_ITEM_PICK = 0x01BF61  # `lda $1440,x` on A, X = picked slot * 2


def _open_list():
    e = load_emu_from_kss(KSS, settle_frames=60)
    tap(e, Button.X, gap=150)  # the savestate is in the field: open the menu
    tap(e, Button.DOWN, gap=20)
    tap(e, Button.DOWN, gap=20)
    tap(e, Button.A, gap=60)  # Equiper
    tap(e, Button.A, gap=120)  # first character
    return e


@pytest.fixture
def list_emu():
    e = _open_list()
    yield e
    e.close()


def _inventory_ids(emu) -> list[int]:
    return [emu.read(INVENTORY + 2 * i) for i in range(INVENTORY_SLOTS)]


def test_every_item_renders_while_scrolling_down(list_emu):
    rendered: list[int] = []
    list_emu.add_exec_callback(
        DRAW_ITEM_NAME, DRAW_ITEM_NAME, lambda _pc, _op: rendered.append(list_emu.get_state().a & 0xFF)
    )
    tap(list_emu, Button.A, gap=90)  # first slot -> list
    for _ in range(INVENTORY_SLOTS):
        tap(list_emu, Button.DOWN, gap=16)
    expected = {i for i in _inventory_ids(list_emu) if i}
    assert expected <= set(rendered)


def test_a_picks_the_item_under_the_cursor(list_emu):
    picked: list[int] = []
    list_emu.add_exec_callback(
        EQUIP_ITEM_PICK, EQUIP_ITEM_PICK, lambda _pc, _op: picked.append(list_emu.get_state().x & 0xFFFF)
    )
    tap(list_emu, Button.A, gap=90)
    for _ in range(VISIBLE_ROWS + 9):  # five row moves, then ten scrolls
        tap(list_emu, Button.DOWN, gap=16)
    slot = list_emu.read(SCROLL_POS) + list_emu.read(CURSOR_ROW)
    tap(list_emu, Button.A, gap=30)
    assert picked and picked[0] == slot * 2


def test_list_never_halts(list_emu):
    tap(list_emu, Button.A, gap=90)
    for button in [Button.DOWN] * INVENTORY_SLOTS + [Button.UP] * INVENTORY_SLOTS + [Button.B]:
        tap(list_emu, button, gap=12)
    assert list_emu.get_state().stp == 0


@pytest.mark.parametrize("downs, name", [(0, "open"), (5, "last_row"), (14, "scrolled")])
def test_list_golden(list_emu, downs, name):
    """The rows where vanilla draws them, the hand on its row, the bottom border under the last row and the
    prefetch row hidden below it."""
    tap(list_emu, Button.A, gap=90)
    for _ in range(downs):
        tap(list_emu, Button.DOWN, gap=16)
    list_emu.run_frames(30)
    assert_screenshot_matches_golden(list_emu, GOLDENS / f"{name}.png")


SLOT_CURSOR = 0x0000  # OAM entry 0: the equip slot cursor ("Droite"), above the windows (priority 3)
PRIORITY_3 = 0x30


def _slot_cursor_attr(emu) -> int:
    return bytes(emu.oam_read_range())[SLOT_CURSOR + 3] & 0x30


def test_scrolling_keeps_the_slot_cursor(list_emu):
    """The engine's finish ran the item menu's DrawItemCursors, which put its cursor in OAM entry 0 behind the
    windows: the slot cursor vanished and B did not bring it back."""
    tap(list_emu, Button.A, gap=90)
    for _ in range(VISIBLE_ROWS + 2):
        tap(list_emu, Button.DOWN, gap=16)
    tap(list_emu, Button.B, gap=30)
    assert _slot_cursor_attr(list_emu) == PRIORITY_3


def test_held_down_scrolls_at_vanillas_pace(list_emu):
    """Vanilla moves an item every 8 frames with DOWN held; a second vblank wait per step made it 17."""
    tap(list_emu, Button.A, gap=90)
    list_emu.press(0, Button.DOWN)
    steps, last = [], list_emu.read(SCROLL_POS)
    for frame in range(120):
        list_emu.run_frames(1)
        if list_emu.read(SCROLL_POS) != last:
            steps.append(frame)
            last = list_emu.read(SCROLL_POS)
    list_emu.release(0, Button.DOWN)
    assert max(b - a for a, b in pairwise(steps)) <= 10


def test_the_left_hand_list_renders_every_item(list_emu):
    """Each hand keeps its own list state ($1B28-$1B2A right, $1B2B-$1B2D left, through vanilla's ($51) / ($57)):
    read from the right hand's, the left hand's scrolls redrew one item over and over."""
    rendered: list[int] = []
    list_emu.add_exec_callback(
        DRAW_ITEM_NAME, DRAW_ITEM_NAME, lambda _pc, _op: rendered.append(list_emu.get_state().a & 0xFF)
    )
    tap(list_emu, Button.DOWN, gap=20)  # Gauche
    tap(list_emu, Button.A, gap=90)
    for _ in range(INVENTORY_SLOTS):
        tap(list_emu, Button.DOWN, gap=16)
    expected = {i for i in _inventory_ids(list_emu) if i}
    assert expected <= set(rendered)
