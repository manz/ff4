"""Banned French forms: calques and foreign interjections the script review settled (~/translations_rules/RULES.md §3,
GLOSSARY.md "Stiff phrasing"). Each form, once swept, stays out of every French script file."""
from __future__ import annotations

import re
from pathlib import Path

import pytest

SCRIPTS = sorted(Path("text/fr").glob("*.xml"))
BANNED = {  # form: why it is out, and what is written instead
    r"\b(Ugh|Guh|Gugh|Wow|Hmph|Heh|Mwa)\b": "English interjection: Kof, Grrr, Tss, Hé, Ouah, Ha ha ha",
    r"\b[Kk]euf\b": "cough is « Kof »",
    r"\bHIC\b": "a hiccup, not a groan",
    r"[Jj]'ai entendu (dire )?qu": "hearsay calque: « Il paraît que »",
    r"\b[Ii]l est dit que": "written hearsay: « On dit que »",
    r"[Cc]omme on pouvait s'y attendre": "さすが calque: « Digne de... »",
    r"une certaine chose": "ある calque: un, une",
    r"n'est pas français": "names France in a fantasy world",
    r"\bM\. [A-Z]": "a spoken title is written in full: « monsieur Cecil »",
    r"\b(Kukaka|Hyahya|Wahaha|Kya-ho|Fufufu)": "romaji laugh: a French one, spaced (« Krê krê krê », « Ha ha ha »)",
    r"\bHéhé": "laughs are spaced: « Hé hé »",
    r"!\?": "shock is « ?! », never « !? »",
    r"[A-ZÀ-Ý]{4,}[ ,.!?']+[A-ZÀ-Ý]{4,}": "no shouting capitals: a katakana voice goes into the wording or a font",
    r"\[wicked\]": "the layout strips [wicked]: write [force_wicked]...[force_normal]",
    r"(?<!Grotte du )Dieu des Chimères": "a title in prose is lower case, as « le roi des Chimères »: « le dieu des Chimères »",
    r"\[new\]\n?\[delay\]\[0x[0-9a-f]+\]\[close_window\]\[end\]": "no empty trailing window: the pause follows the text",
}


@pytest.mark.parametrize("form", BANNED)
def test_the_french_script_has_no_banned_form(form: str) -> None:
    pattern = re.compile(form)
    hits = [f"{script.name}: {match.group(0)}" for script in SCRIPTS for match in pattern.finditer(script.read_text())]
    assert hits == [], BANNED[form]


def test_each_banned_form_catches_what_it_bans() -> None:
    samples = ["Ugh...", "Gugh!", "keuf", "HIC", "J'ai entendu dire qu'il", "Il est dit que", "Comme on pouvait s'y attendre",
               "une certaine chose", "impossible n'est pas français", "Hmph.", "Heh", "Wow!", "Mwa ha ha",
               "M. Cecil", "Kukaka...", "Hyahyahya!", "Wahaha", "Kya-ho-ho", "Fufufu", "Héhé!", "Quoi!?", "CE BRUIT DÉSAGRÉABLE", "[wicked]énorme", "le Dieu des Chimères", "»[new]\n[delay][0x10][close_window][end]"]
    assert all(any(re.search(form, sample) for form in BANNED) for sample in samples)
