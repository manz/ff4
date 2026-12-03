"""utils.story_order reads the event scripts' messages and map loads, blocks included."""
from __future__ import annotations

from utils.story_order import POINTERS, SCRIPTS, Said, said


def _rom(script: bytes) -> bytes:
    rom = bytearray(SCRIPTS + len(script) + 1)
    rom[POINTERS : POINTERS + 2] = (0).to_bytes(2, "little")
    rom[SCRIPTS : SCRIPTS + len(script)] = script
    return bytes(rom)


def test_an_event_says_its_messages_in_order() -> None:
    script = bytes([0x01, 0xF0, 0x12, 0xF1, 0x05, 0xF6, 0x03, 0xFF])
    assert said(_rom(script), 0) == [Said(0, "bank1-1", 0x12), Said(0, "bank1-1", 256 + 5), Said(0, "bank1-2", 3)]


def test_a_block_and_a_map_load_are_read_through() -> None:
    script = bytes([0xEB, 0x02, 0x04, 0x00, 0x01, 0xF8, 0x07, 0xFE, 0x2A, 0x10, 0x11, 0x00, 0xE2, 0x00, 0x00, 0xF0, 0x09, 0xFF])
    assert [str(item) for item in said(_rom(script), 0)] == ["bank1-1#263", "map 0x2a", "bank1-1#9"]
