"""The Chocobo Forest's smell spot (A facing it: «Il y a comme une odeur de chocobo...», then the key-item picker
where the Gysahl goes). b5 playtest note 006: scrolled down, the hand sat on a row other than the cursor's, so A
handed over another item than the one it pointed at. Opened a second time, the window was empty; scrolling, the
old rows showed again for two frames and the row sliding in was blank.

ff4-chocobo-smell.kss: the party in the Mysidia Chocobo Forest (map $D1) at (7, 4), right under the spot, three
Gysahl in the bag.
"""
from __future__ import annotations

import pytest
from _ff4kintsuki import frame_picture, kss_path, load_emu_from_kss, tap
from _rolling_state import addr
from kintsuki import Button

PICKER_OPEN = 0x7E06DA
SLIDE_OPEN = 8  # PICKER_OPEN once the window is fully open
MENU_ID_KEY_ITEM = 3  # ROLLING_MENU_ID_KEY_ITEM
WINDOW_SCROLL = 0x7E06BB  # vanilla's $BB: the window's BG3 scroll, +2 px a frame while it slides
CURSOR_ROW = 0x7E068C  # the cursor's row on screen (0-3)
VISIBLE_ROWS = 4
FIRST_ROW_TOP = 148  # picture line where the first row's band starts
ROW_HEIGHT = 16
HAND_COLUMNS = slice(20, 33)  # the hand, left of the item names
LIT = 500  # an R+G+B sum: the hand's white, not the window's blue
NAMES = slice(33, 120)  # the item names' columns
BODY = slice(142, 213)  # the window's body lines, inside its borders
ABOVE = slice(142, 152)  # where the row above slides in, half way up
BELOW = slice(202, 213)  # where the row below slides in, near the end


def _open_picker(emu) -> None:
    tap(emu, Button.UP, gap=20)  # face the spot
    tap(emu, Button.A, gap=90)  # the smell
    tap(emu, Button.A, gap=90)  # past it to the picker
    assert emu.read(PICKER_OPEN)


def _lit(emu):
    return frame_picture(emu).astype(int).sum(axis=2) > LIT


def _hand_rows(emu) -> list[int]:
    picture = _lit(emu)
    bands = [picture[FIRST_ROW_TOP + row * ROW_HEIGHT:FIRST_ROW_TOP + (row + 1) * ROW_HEIGHT, HAND_COLUMNS]
             for row in range(VISIBLE_ROWS)]
    return [row for row, band in enumerate(bands) if band.any()]


@pytest.mark.parametrize("moves", [
    [],
    ["DOWN"] * 3,
    ["DOWN"] * 4,
    ["DOWN"] * 5,
    ["DOWN"] * 6,
    ["DOWN"] * 6 + ["UP"] * 3,
    ["DOWN"] * 6 + ["UP"] * 5,
], ids=["opened", "last-row", "scrolled-1", "scrolled-2", "scrolled-3", "back-to-top-row", "scrolled-back"])
def test_the_hand_is_on_the_cursor_s_row(moves: list[str]) -> None:
    emu = load_emu_from_kss(kss_path("ff4-chocobo-smell.kss"))
    try:
        _open_picker(emu)
        for move in moves:
            tap(emu, getattr(Button, move), gap=20)
        emu.run_frames(10)
        assert _hand_rows(emu) == [emu.read(CURSOR_ROW)]
    finally:
        emu.close()


def test_a_second_opening_lists_the_items() -> None:
    emu = load_emu_from_kss(kss_path("ff4-chocobo-smell.kss"))
    try:
        _open_picker(emu)
        tap(emu, Button.B, gap=90)  # put nothing down
        emu.run_frames(60)
        tap(emu, Button.A, gap=90)  # the smell again
        tap(emu, Button.A, gap=90)
        assert emu.read(PICKER_OPEN)
        assert _lit(emu)[BODY, NAMES].any()
    finally:
        emu.close()


def test_an_opening_trusts_nothing_left_in_ram() -> None:
    """A savestate from an older build: the slide marker says open, the last scroll differs, and the ring's hooks
    point into code that moved. Opening the picker jumped through them into a BRK."""
    emu = load_emu_from_kss(kss_path("ff4-chocobo-smell.kss"))
    try:
        brk_handler = emu.lookup_symbol_addr("brk_handler")
        crashes = []
        emu.add_exec_callback(brk_handler, brk_handler, lambda pc, _: crashes.append(pc))
        emu.write(addr("key_item_picker", "open_slide_seen"), SLIDE_OPEN)
        emu.write(addr("key_item_picker", "last_scroll"), 1)
        emu.write(addr("key_item_rolling", "menu_id"), MENU_ID_KEY_ITEM)
        for hook in ("fn_render_slot", "fn_update_hdma", "fn_draw_window"):
            emu.write_range(addr("key_item_rolling", hook), brk_handler.to_bytes(3, "little"))
        _open_picker(emu)
        assert not crashes
        assert _lit(emu)[BODY, NAMES].any()
    finally:
        emu.close()


def _slide(emu, button: int) -> list:
    """Every frame of one scroll, from the press until the window rests again."""
    rest = emu.read(WINDOW_SCROLL)
    frames = []
    emu.press(0, button, True)
    for frame in range(40):
        emu.run_frames(1)
        if frame == 3:
            emu.press(0, button, False)
        frames.append((emu.read(WINDOW_SCROLL), _lit(emu)[BODY, NAMES]))
    assert frames[-1][0] == rest
    return frames


@pytest.mark.parametrize("button", ["DOWN", "UP"])
def test_a_scroll_never_shows_the_old_rows_again(button: str) -> None:
    emu = load_emu_from_kss(kss_path("ff4-chocobo-smell.kss"))
    try:
        _open_picker(emu)
        for move in ["DOWN"] * 3 + (["DOWN", "UP", "UP", "UP"] if button == "UP" else []):
            tap(emu, Button.DOWN if move == "DOWN" else Button.UP, gap=20)
        emu.run_frames(10)
        before = _lit(emu)[BODY, NAMES]
        frames = [body for _, body in _slide(emu, getattr(Button, button))]
        moved = next(i for i, body in enumerate(frames) if not (body == before).all())
        assert not any((body == before).all() for body in frames[moved:])
    finally:
        emu.close()


@pytest.mark.parametrize(("button", "offset", "band"), [("DOWN", 14, BELOW), ("UP", 8, ABOVE)])
def test_the_row_sliding_in_is_drawn(button: str, offset: int, band: slice) -> None:
    emu = load_emu_from_kss(kss_path("ff4-chocobo-smell.kss"))
    try:
        _open_picker(emu)
        for move in ["DOWN"] * 3 + (["DOWN", "UP", "UP", "UP"] if button == "UP" else []):
            tap(emu, Button.DOWN if move == "DOWN" else Button.UP, gap=20)
        emu.run_frames(10)
        rest = emu.read(WINDOW_SCROLL)
        emu.press(0, getattr(Button, button), True)
        for frame in range(40):
            emu.run_frames(1)
            if frame == 3:
                emu.press(0, getattr(Button, button), False)
            if abs(emu.read(WINDOW_SCROLL) - rest) == offset:
                break
        else:
            pytest.fail(f"the window never scrolled to {offset} px")
        assert _lit(emu)[band, NAMES].any()
    finally:
        emu.close()
