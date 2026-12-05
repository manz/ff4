"""The game picks a pointer's messages by index: each French and English pointer keeps the Japanese's count of `[end]`s."""
from __future__ import annotations

from pathlib import Path

import pytest

from utils.script_xml import pointer_texts

BANKS = ("bank1-1.xml", "bank1-2.xml", "bank2.xml")


def _ends(text: str) -> int:
    return text.count("[end]")


@pytest.mark.parametrize("lang", ["fr", "en"])
@pytest.mark.parametrize("bank", BANKS)
def test_each_pointer_keeps_the_japanese_message_count(bank: str, lang: str) -> None:
    japanese, translated = pointer_texts(Path("text/jp") / bank), pointer_texts(Path("text") / lang / bank)
    last = max(japanese, key=int)  # the dump's last pointer runs to the bank's end, unterminated
    mismatches = [(pointer, _ends(text), _ends(translated.get(pointer, "")))
                  for pointer, text in japanese.items() if pointer != last and _ends(text) != _ends(translated.get(pointer, ""))]
    assert mismatches == []


def _delays(text: str) -> int:
    return text.count("[delay]")


@pytest.mark.parametrize("lang", ["fr", "en"])
@pytest.mark.parametrize("bank", BANKS)
def test_each_pointer_keeps_the_japanese_pauses(bank: str, lang: str) -> None:
    """A [delay] moves with the « ... » to where the pause falls in the translation, never dropped or added
    (translations_rules RULES.md §7): the same count as the Japanese, pointer by pointer."""
    japanese, translated = pointer_texts(Path("text/jp") / bank), pointer_texts(Path("text") / lang / bank)
    last = max(japanese, key=int)
    mismatches = [(pointer, _delays(text), _delays(translated.get(pointer, "")))
                  for pointer, text in japanese.items() if pointer != last and _delays(text) != _delays(translated.get(pointer, ""))]
    assert mismatches == []


@pytest.mark.parametrize("lang", ["fr", "en"])
def test_the_place_names_keep_the_japanese_count(lang: str) -> None:
    """Map titles are found by index: one entry more or less shifts every later title (an extra « Poumon du Géant »
    showed on the Giant's control room, and the control room's name in the Lunarians' cave)."""
    def count(path: Path) -> int:
        return path.read_text(encoding="utf-8").count("<sn:string")
    assert count(Path("text") / lang / "places-names.xml") == count(Path("text/jp/places.xml"))
