"""The ending's vignettes play through with no button pressed, as vanilla's do.

In vanilla each vignette (bank1-2, said by event command $F6 in the ending) fits a single window and closes itself
([close_window], code $06). The French and English need more windows; their turns are [timed_new] (code $FB), a
page turn on a timer, so the vignette still reaches its close untouched.
"""
from __future__ import annotations

import pytest

from _ff4kintsuki import SPECIAL_RETURN, field_special

EVENT_F6 = 0x00F1FD  # EventCmd_f6 after it stores the message number in $B2 (ff4decomp field/event.asm)
BANK1_2_LOADER = 0x00B436  # the patch's bank1-2 loader (src/dialog/patches.s); it reads the number from $B2
MESSAGE = 0x7E06B2  # $B2 on the field's direct page
LIMIT = 1500  # frames: #116, three timed pages, closes in about 730


def _frames_to_close(message: int) -> int | None:
    emu = field_special(EVENT_F6)
    try:
        # The number is set as the loader runs: the field code between the entry and the loader clears $B2.
        emu.add_exec_callback(BANK1_2_LOADER, BANK1_2_LOADER, lambda _pc, _v: emu.write(MESSAGE, message))
        closed: list[int] = []
        emu.add_exec_callback(SPECIAL_RETURN, SPECIAL_RETURN, lambda _pc, _v: closed.append(emu.frame_count))
        start = emu.frame_count
        for _ in range(LIMIT // 10):
            emu.run_frames(10)
            if closed:
                return closed[0] - start
        return None
    finally:
        emu.close()


@pytest.mark.parametrize("message", [83, 116])  # two windows; three windows and three pauses
def test_an_ending_vignette_closes_with_no_button(message: int) -> None:
    assert _frames_to_close(message) is not None
