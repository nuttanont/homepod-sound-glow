"""Test: does Sound Glow light up when streaming via pyatv (RAOP) with artwork?

Usage: .venv/bin/python tools/test_glow.py HOMEPOD_IP [red|green|blue]
"""
import asyncio
import logging
import math
import struct
import sys
import tempfile
import wave
import zlib
from pathlib import Path

import pyatv
from pyatv.interface import MediaMetadata

if len(sys.argv) < 2:
    sys.exit(__doc__)
OUT = Path(tempfile.gettempdir()) / "soundglow-test"
OUT.mkdir(exist_ok=True)
IP = sys.argv[1]
COLOR = sys.argv[2] if len(sys.argv) > 2 else "red"
RGB = {"red": (230, 20, 20), "green": (20, 200, 40), "blue": (20, 60, 230)}[COLOR]


def make_png(rgb, size=600) -> bytes:
    """Solid-colour PNG using only the stdlib."""
    row = b"\x00" + bytes(rgb) * size
    raw = row * size

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def make_wav(path: Path, seconds=40, rate=44100):
    """Simple arpeggio with a kick so it sounds like music, not a test tone."""
    notes = [261.63, 329.63, 392.00, 523.25]  # C major
    frames = bytearray()
    for i in range(seconds * rate):
        t = i / rate
        beat = t % 0.5
        f = notes[int(t * 4) % len(notes)]
        env = math.exp(-beat * 6)
        s = 0.3 * env * math.sin(2 * math.pi * f * t)
        s += 0.5 * math.exp(-beat * 30) * math.sin(2 * math.pi * 60 * beat)  # kick
        v = int(max(-1, min(1, s)) * 32000)
        frames += struct.pack("<hh", v, v)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(bytes(frames))


async def main():
    logging.basicConfig(level=logging.WARNING)
    logging.getLogger("pyatv.protocols.raop").setLevel(logging.DEBUG)

    wav = OUT / "test_tone.wav"
    if not wav.exists():
        make_wav(wav)
    art = make_png(RGB)

    loop = asyncio.get_running_loop()
    confs = await pyatv.scan(loop, hosts=[IP], timeout=5)
    if not confs:
        sys.exit(f"HomePod not found at {IP}")
    atv = await pyatv.connect(confs[0], loop)
    try:
        md = MediaMetadata(title=f"Glow Test ({COLOR})", artist="homepodmini2",
                           album="Sound Glow Test", artwork=art)
        print(f">>> streaming to {confs[0].name} with {COLOR} artwork — watch the top of the HomePod")
        await atv.stream.stream_file(str(wav), metadata=md, override_missing_metadata=True)
    finally:
        atv.close()


asyncio.run(main())
