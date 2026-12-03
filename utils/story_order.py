"""The bank1 messages in story order: the game's event scripts, read in event order, with the messages each one says.

Bank1 pointer ids are not in story order (Damcyan's aftermath is bank1-1#18 and #102-117, Fabul #118-139...), so a
review that walks the script needs the events. The 256 event scripts sit at $12:8200 behind a table of offsets at
$12:8000 (ff4decomp field/event.asm `ExecEvent`); their ids roughly follow the story. Commands (`ExecEvent`'s loader):
below $DB one byte; $DB-$FD two bytes; $E2 three; $FE five; $EB count, length, then a block of commands run count
times; $FF ends the script. Messages: $F0 n is bank1-1 #n, $F1 n and $F8 n (yes/no) bank1-1 #256+n, $F6 n bank1-2 #n.
$FE map x y ... loads a map.

    uv run python -m utils.story_order            # every event that says something, in event order
    uv run python -m utils.story_order --from 18  # from the event that says bank1-1 #18
"""

from __future__ import annotations

import argparse
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path

ROM = Path("build/ff4.sfc")
POINTERS = 0x090000  # $12:8000, LoROM, unheadered
SCRIPTS = 0x090200  # $12:8200
EVENTS = 256
END, BLOCK, LOAD_MAP = 0xFF, 0xEB, 0xFE
MESSAGES = {0xF0: ("bank1-1", 0), 0xF1: ("bank1-1", 256), 0xF8: ("bank1-1", 256), 0xF6: ("bank1-2", 0)}


@dataclass(frozen=True)
class Said:
    """One message an event says, or a map it loads (file empty)."""

    event: int
    file: str
    id: int

    def __str__(self) -> str:
        return f"{self.file}#{self.id}" if self.file else f"map {self.id:#04x}"


def _length(command: int) -> int:
    if command < 0xDB:
        return 1
    return {0xE2: 3, LOAD_MAP: 5}.get(command, 2)


def _commands(rom: bytes, start: int, stop: int | None = None) -> Iterator[tuple[int, int]]:
    """(command, its first parameter) from `start` to the script's end (or `stop`), blocks flattened."""
    position = start
    while stop is None or position < stop:
        command = rom[position]
        if command == END and stop is None:
            return
        if command == BLOCK:
            length = rom[position + 2]
            yield from _commands(rom, position + 3, position + 3 + length)
            position += 3 + length
            continue
        size = _length(command)
        yield command, rom[position + 1] if size > 1 else 0
        position += size


def said(rom: bytes, event: int) -> list[Said]:
    """What `event` says and where it goes, in script order."""
    offset = int.from_bytes(rom[POINTERS + 2 * event : POINTERS + 2 * event + 2], "little")
    out = []
    for command, parameter in _commands(rom, SCRIPTS + offset):
        if command in MESSAGES:
            file, base = MESSAGES[command]
            out.append(Said(event, file, base + parameter))
        elif command == LOAD_MAP:
            out.append(Said(event, "", parameter))
    return out


def story(rom: bytes) -> list[Said]:
    """Every event's messages and map loads, events in id order."""
    return [item for event in range(EVENTS) for item in said(rom, event)]


def main() -> None:
    parser = argparse.ArgumentParser(description="The bank1 messages in story order, from the event scripts.")
    parser.add_argument("--rom", type=Path, default=ROM)
    parser.add_argument("--from", dest="start", type=int, help="start at the event that says bank1-1 #N")
    args = parser.parse_args()
    items = story(args.rom.read_bytes())
    if args.start is not None:
        first = next(item.event for item in items if item.file == "bank1-1" and item.id == args.start)
        items = [item for item in items if item.event >= first]
    event = -1
    for item in items:
        if item.event != event:
            event = item.event
            print(f"\nevent {event}:", end="")
        print(f" {item}", end="")
    print()


if __name__ == "__main__":
    main()
