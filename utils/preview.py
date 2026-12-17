"""The French script in Bōsōzoku, laid out as the build lays it out, drawn in the game's fonts.

    uv run --with-editable ~/Projects/bosozoku \
        bosozoku utils.preview:game   # then http://127.0.0.1:8732 (needs build/gen fonts: katsuji build)

The script side is Bōsōzoku's `ScriptGame`: the `sn:script` files of `text/fr` (originals in `text/jp`), keyed
`file:id` (a map's message `bank2:area.index`); saving writes the message's file. A dialog message (bank1, bank2) is
laid out by `utils.dialog_layout`, as the build lays it out, into windows of 4 lines (`[new]` turns one); a battle
message is its line, in the battle window's menu font (sumi/8); any other message its line, in a window of one.
Each line is drawn in the fonts the game switches through (`FE n`), a character's name at its default spelling.
"""

from __future__ import annotations

import re
from functools import cached_property
from pathlib import Path

import numpy as np
from bosozoku import Frame, Hit, Probe
from bosozoku.script_game import ScriptGame
from katsuji.dialog import Window
from katsuji.flow import Judge, Laid
from katsuji.formats import VwfFont
from katsuji.layout import TextLayout
from katsuji.png import Pixels
from katsuji.render import render
from katsuji.script import Table
from katsuji.script.sn import Message

from utils.dialog_layout import (
    FONTS,
    FORCE_NEW,
    NEW_WINDOW,
    WINDOW,
    DialogLayout,
    dialog_layout,
)
from utils.metrics import FF4_CONTROLS, NAME

TEXT = Path("text")
LOADERS = {  # the patch's loader per script bank (src/dialog/patches.s): the file, the first id it loads
    0x00B404: ("bank1-1", 0),
    0x00B41D: ("bank1-1", 0x100),
    0x00B436: ("bank1-2", 0),
}
PAGE = (0x7E0000, 0x2000)  # the low WRAM the direct page sits in
MESSAGE = 0xB2  # direct page: the message's number
DIALOG = ("bank1-1", "bank1-2", "bank2")  # the files laid out into dialog windows
LINE = Window(WINDOW.width, 1)  # a message outside the dialog banks: one line
BATTLE = (
    "battle_messages",
    "battle_text",
)  # drawn in the menu font (sumi/8), the battle window's line
MENU_FONT = Path("build/gen/menu_font.dat")
MENU_TABLE = Path("text/ff4_menus.tbl")
BATTLE_LINE = Window(
    30 * 8 - 4, 1
)  # the battle window's inside, a glyph's spacing short of the border
ARGUMENT = re.compile(r"\[0x6\]\d")  # an item or a number spliced in
ARGUMENT_WIDE = "XXXXXXXX"  # as tests/test_battle_message_widths.py stands one in: a wide 8 characters
SPACE = 0xFF
TURNS = re.compile(
    f"(?:{re.escape(NEW_WINDOW)}|{re.escape(FORCE_NEW)})\n"
)  # a window turn: the game's, an editor's


class Dialog:
    """How each message is laid out and drawn."""

    @cached_property
    def layout(self) -> DialogLayout:
        return dialog_layout()

    @cached_property
    def fonts(self) -> list[VwfFont]:
        return [VwfFont.decode(Path(path).read_bytes()) for path in FONTS]

    @cached_property
    def dialog(self) -> Frame:
        return Frame(
            Judge(self.layout.text_layout, WINDOW), self.fonts[0].height, self.draw
        )

    @cached_property
    def line(self) -> Frame:
        measure = TextLayout(self.layout.measure, LINE.width)
        return Frame(Judge(measure, LINE), self.fonts[0].height, self.draw)

    @cached_property
    def battle(self) -> Frame:
        return self._battle.frame

    def frame(self, message: Message) -> Frame:
        if message.file in BATTLE:
            return self.battle
        return self.dialog if message.file in DIALOG else self.line

    @cached_property
    def _battle(self) -> Battle:
        return Battle()

    def lay(self, message: Message, text: str) -> Laid:
        if message.file not in DIALOG:
            return [[text]]
        return [
            [line for line in window.split("\n") if line]
            for window in TURNS.split(self.layout.layout(text))
        ]

    def draw(self, line: str, before: str) -> Pixels:
        """`line` in the fonts it switches through, started in the one the lines `before` it leave in use."""
        metrics = self.layout.metrics
        font = metrics.font_after(before) if before else 0
        codes = metrics.table.to_bytes(line)
        pieces, run, index = [], [], 0
        while index < len(codes):
            code = codes[index]
            if code == FF4_CONTROLS.font_switch and index + 1 < len(codes):
                pieces.append(self._run(font, run))
                run, font, index = [], codes[index + 1], index + 2
            elif code == NAME and index + 1 < len(codes):
                run += list(metrics.names.get(codes[index + 1], b""))
                index += 2
            elif code in FF4_CONTROLS.fixed:
                fixed = FF4_CONTROLS.fixed[code]
                pieces += [self._run(font, run), self._blank(font, fixed.width)]
                run, index = [], index + 1 + fixed.arguments
            elif code < 0x10 and code != SPACE:
                index += 1  # a control code drawing nothing (newline, window turn)
            else:
                run.append(code)
                index += 1
        pieces.append(self._run(font, run))
        drawn = [piece for piece in pieces if piece.shape[1]]
        height = self.fonts[0].height
        return (
            np.concatenate(drawn, axis=1)
            if drawn
            else np.zeros((height, 0), dtype=np.uint8)
        )

    def _run(self, font: int, codes: list[int]) -> Pixels:
        face = self.fonts[min(font, len(self.fonts) - 1)]
        drawn = (
            render(face, codes) if codes else np.zeros((face.height, 0), dtype=np.uint8)
        )
        return self._height(drawn)

    def _blank(self, font: int, width: int) -> Pixels:
        return np.zeros((self.fonts[0].height, width), dtype=np.uint8)

    def _height(self, drawn: Pixels) -> Pixels:
        height = self.fonts[0].height
        if drawn.shape[0] >= height:
            return drawn[:height]
        return np.vstack(
            [drawn, np.zeros((height - drawn.shape[0], drawn.shape[1]), dtype=np.uint8)]
        )


class Battle:
    """A battle message's line, measured and drawn in the menu font as the battle window shows it (character names
    spelled out, a spliced item or number as wide as tests/test_battle_message_widths.py stands one in)."""

    @cached_property
    def font(self) -> VwfFont:
        return VwfFont.decode(MENU_FONT.read_bytes())

    @cached_property
    def table(self) -> Table:
        return Table(str(MENU_TABLE))

    @cached_property
    def frame(self) -> Frame:
        return Frame(
            Judge(TextLayout(self.measure, BATTLE_LINE.width), BATTLE_LINE),
            self.font.height,
            self.draw,
        )

    def measure(self, line: str) -> int:
        return int(self.draw(line, "").shape[1])

    def draw(self, line: str, before: str) -> Pixels:
        plain = ARGUMENT.sub(ARGUMENT_WIDE, line.replace("[end]", ""))
        codes = list(self.table.to_bytes(plain))
        return (
            render(self.font, codes)
            if codes
            else np.zeros((self.font.height, 0), dtype=np.uint8)
        )


class Played(ScriptGame):
    """The script, followed in the game as it plays (`bosozoku.Playable`): a bank1 loader's message is its number
    on the direct page. bank2's (the maps') are edited, not followed."""

    def probe(self) -> Probe:
        return Probe(tuple(LOADERS), ("d",), (PAGE,))

    def key_at(self, hit: Hit) -> str | None:
        file, first = LOADERS[hit.pc]
        key = f"{file}:{first + hit.ram[0][hit.registers['d'] + MESSAGE]}"
        return key if key in self.messages() else None

    def refresh(self, key: str) -> list[tuple[int, bytes]]:
        """Nothing: the loader reads the message out of the patched ROM each time it is said."""
        return []


def game() -> Played:
    """`bosozoku utils.preview:game`."""
    dialog = Dialog()
    return Played(TEXT / "fr", dialog.frame, dialog.lay, TEXT / "jp")
