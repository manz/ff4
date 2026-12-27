"""The script in Bōsōzoku (utils/preview.py): dialog laid out as the build lays it, drawn in the game's fonts."""

from __future__ import annotations

from pathlib import Path

import pytest

pytest.importorskip(
    "bosozoku",
    reason="Bōsōzoku, on this machine: uv run --with-editable ~/Projects/bosozoku pytest",
)

from bosozoku import Hit, Playable
from katsuji.script.sn import Message

from utils.dialog_layout import FONTS, WINDOW
from utils.preview import BATTLE_LINE, LINE, LOADERS, MENU_FONT, Dialog, game

pytestmark = pytest.mark.skipif(
    not all(Path(font).exists() for font in FONTS), reason="fonts not built (make)"
)

DIALOG = Message("bank1-1", "3", "", {})
BATTLE = Message("battle_messages", "5", "", {})


@pytest.fixture(scope="module")
def dialog() -> Dialog:
    return Dialog()


def test_the_dialog_banks_are_listed() -> None:
    assert {"bank1-1:0", "bank1-2:0", "battle_messages:0"} <= set(game().messages())


def test_a_dialog_message_is_judged_in_the_dialog_window(dialog: Dialog) -> None:
    assert dialog.frame(DIALOG).judge.window == WINDOW


def test_a_battle_message_is_judged_on_the_battle_window_s_line(dialog: Dialog) -> None:
    assert dialog.frame(BATTLE).judge.window == BATTLE_LINE


def test_a_map_message_is_judged_in_the_dialog_window(dialog: Dialog) -> None:
    assert dialog.frame(Message("bank2", "38.0", "", {})).judge.window == WINDOW


def test_a_message_outside_dialog_and_battle_is_judged_on_one_line(
    dialog: Dialog,
) -> None:
    assert dialog.frame(Message("credits", "1", "", {})).judge.window == LINE


menu_font = pytest.mark.skipif(
    not MENU_FONT.exists(), reason="menu font not built (make)"
)


@menu_font
def test_a_battle_message_is_drawn_in_the_menu_font(dialog: Dialog) -> None:
    assert dialog.frame(BATTLE).draw("Cecil attaque!", "").shape[0] == 8


@menu_font
def test_a_spliced_item_is_drawn_eight_characters_wide(dialog: Dialog) -> None:
    draw = dialog.frame(BATTLE).draw
    assert draw("[0x6]1", "").shape == draw("XXXXXXXX", "").shape


@menu_font
def test_a_battle_message_drawing_nothing_is_empty(dialog: Dialog) -> None:
    assert dialog.frame(BATTLE).draw("[end]", "").shape[1] == 0


def test_a_battle_message_is_its_line(dialog: Dialog) -> None:
    assert dialog.lay(BATTLE, "Cecil attaque!") == [["Cecil attaque!"]]


def test_a_long_message_turns_windows(dialog: Dialog) -> None:
    sentence = "Le royaume de Baron envoie ses Ailes Rouges au-delà des mers, et personne ne sait pourquoi. "
    assert len(dialog.lay(DIALOG, sentence * 4 + "[end]")) > 1


def test_a_window_holds_at_most_its_lines(dialog: Dialog) -> None:
    sentence = "Le royaume de Baron envoie ses Ailes Rouges au-delà des mers, et personne ne sait pourquoi. "
    assert (
        max(len(window) for window in dialog.lay(DIALOG, sentence * 4 + "[end]"))
        <= WINDOW.lines
    )


def test_a_line_is_drawn_as_wide_as_it_measures(dialog: Dialog) -> None:
    line = "Un monstre dans le coffre!"
    assert abs(dialog.draw(line, "").shape[1] - dialog.layout.measure(line)) <= 1


def test_a_font_switch_draws_on_in_the_new_font(dialog: Dialog) -> None:
    plain, bold = dialog.draw("Bonjour", ""), dialog.draw("[bold]Bonjour", "")
    assert plain.shape[1] != bold.shape[1]


def test_a_line_starts_in_the_font_the_lines_before_left(dialog: Dialog) -> None:
    assert (
        dialog.draw("Bonjour", "[bold]Cecil").shape
        == dialog.draw("[bold]Bonjour", "").shape
    )


def test_a_name_is_drawn_at_its_default_spelling(dialog: Dialog) -> None:
    assert 0 < dialog.draw("Cecil", "").shape[1] < dialog.layout.measure("Cecil")


def test_a_fixed_code_keeps_its_room(dialog: Dialog) -> None:
    assert dialog.draw("[gils]", "").shape[1] == 4 * 8


def test_nothing_draws_as_nothing(dialog: Dialog) -> None:
    assert dialog.draw("", "").shape == (dialog.fonts[0].height, 0)


def test_every_line_is_as_tall_as_the_dialog_font(dialog: Dialog) -> None:
    assert dialog.draw("[book]Il était une fois", "").shape[0] == dialog.fonts[0].height


def _hit(pc: int, number: int) -> Hit:
    page = bytearray(0x2000)
    page[0x600 + 0xB2] = number
    return Hit(pc, {"d": 0x600}, [bytes(page)])


def test_the_game_is_followed_as_it_plays() -> None:
    assert isinstance(game(), Playable)


def test_the_probe_watches_each_bank1_loader() -> None:
    assert set(game().probe().pcs) == set(LOADERS)


def test_a_loader_names_its_message_by_the_direct_page() -> None:
    assert game().key_at(_hit(0x00B404, 3)) == "bank1-1:3"


def test_the_high_loader_names_bank1_past_its_first_256() -> None:
    assert game().key_at(_hit(0x00B41D, 3)) == "bank1-1:259"


def test_the_third_loader_names_bank1_2() -> None:
    assert game().key_at(_hit(0x00B436, 3)) == "bank1-2:3"


def test_a_rebuild_refreshes_no_ram() -> None:
    assert game().refresh("bank1-1:3") == []


def test_a_message_the_script_does_not_list_is_none(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    played = game()
    monkeypatch.setattr(played, "messages", dict)
    assert played.key_at(_hit(0x00B404, 3)) is None


def test_an_editor_s_window_turn_opens_a_window() -> None:
    laid = Dialog().lay(Message("bank1-1", "18", "", {}), "Un.[force_new]\nDeux.[end]")
    assert laid == [["Un."], ["Deux.[end]"]]
