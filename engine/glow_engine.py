#!/usr/bin/env python3
"""Sound Glow engine.

Streams a WAV byte stream from stdin to a HomePod over AirPlay (RAOP, via pyatv)
and sends a striped "album cover" built from a colour palette. HomePod's Sound Glow
takes its colours from that artwork, so the palette decides the glow.

Commands:
  glow_engine.py scan
      -> prints one JSON line: {"event": "devices", "devices": [...]}
  glow_engine.py stream --host IP --state state.json [--name "Spotify"]
      -> reads WAV from stdin until EOF; watches state.json and pushes a new
         cover whenever the palette changes. Emits JSON lines on stdout.

state.json: {"glow": true, "colors": ["#E8453C", "#F0903A", "#F8D44A"]}
"""
import argparse
import asyncio
import json
import logging
import os
import re
import signal
import struct
import sys
import zlib

import pyatv
from pyatv.const import Protocol
from pyatv.interface import MediaMetadata
from pyatv.protocols.raop import stream_client as _sc

# pyatv has no public call to change artwork mid-stream; keep a handle on the
# StreamClient it creates so we can send SET_PARAMETER image updates ourselves.
_clients = []
_orig_init = _sc.StreamClient.__init__


def _capture_init(self, *args, **kwargs):
    _orig_init(self, *args, **kwargs)
    _clients.append(self)


_sc.StreamClient.__init__ = _capture_init

DEFAULT_COLORS = ["#FF4FA3", "#B14CFF", "#4CC9FF"]
# A dark stripe makes the glow's brightness movement easier to see (DualPod's
# blind test: same pink with black scored 4/5 vs 2/5 without).
DARK_STRIPE = "#000000"


def emit(event, **data):
    print(json.dumps({"event": event, **data}), flush=True)


HEX_COLOR = re.compile(r"^#?[0-9A-Fa-f]{6}$")


def hex_to_rgb(value):
    v = value.lstrip("#")
    return tuple(int(v[i:i + 2], 16) for i in (0, 2, 4))


def valid_colors(values):
    """Keep only well-formed #RRGGBB strings (max 5); fall back to the default."""
    good = [v for v in values if isinstance(v, str) and HEX_COLOR.match(v)][:5]
    return good or list(DEFAULT_COLORS)


def palette_png(colors, size=600):
    """Vertical stripes, one per colour, as a PNG (stdlib only)."""
    rgbs = [hex_to_rgb(c) for c in valid_colors(colors) + [DARK_STRIPE]]
    row = bytearray(b"\x00")
    for x in range(size):
        row += bytes(rgbs[min(x * len(rgbs) // size, len(rgbs) - 1)])
    raw = bytes(row) * size

    def chunk(tag, data):
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def read_state(path):
    try:
        with open(path) as f:
            s = json.load(f)
    except (OSError, ValueError):
        s = {}
    colors = s.get("colors")
    return bool(s.get("glow", True)), valid_colors(colors if isinstance(colors, list) else [])


async def scan():
    loop = asyncio.get_running_loop()
    confs = await pyatv.scan(loop, timeout=5, protocol=Protocol.RAOP)
    devices = []
    for c in confs:
        info = c.device_info
        devices.append({
            "id": c.identifier,
            "name": c.name,
            "address": str(c.address),
            "model": info.raw_model or "",
        })
    emit("devices", devices=devices)


async def watch_state(path, glow, colors):
    """Push a new cover when the palette changes while streaming."""
    last_mtime = os.path.getmtime(path) if os.path.exists(path) else 0
    while True:
        await asyncio.sleep(0.3)
        try:
            mtime = os.path.getmtime(path)
        except OSError:
            continue
        if mtime == last_mtime:
            continue
        last_mtime = mtime
        new_glow, new_colors = read_state(path)
        if new_colors == colors and new_glow == glow:
            continue
        glow, colors = new_glow, new_colors
        # Turning glow off cannot retract artwork already sent; it applies on the
        # next playback start (as the UI says).
        if not glow or not _clients:
            emit("palette", colors=colors, glow=glow, applied=False)
            continue
        client = _clients[-1]
        try:
            ctx = client.context
            await client.rtsp.set_artwork(ctx.rtsp_session, ctx.rtpseq, ctx.rtptime,
                                          palette_png(colors))
            emit("palette", colors=colors, glow=glow, applied=True)
        except Exception as exc:  # keep streaming even if an update fails
            emit("error", message=f"artwork update failed: {exc}")


async def stream(args):
    loop = asyncio.get_running_loop()
    glow, colors = read_state(args.state)

    # RAOP only: the AirPlay remote-control channel is not needed for streaming
    # and its setup fails intermittently on HomePod.
    confs = await pyatv.scan(loop, hosts=[args.host], timeout=5, protocol=Protocol.RAOP)
    if not confs:
        emit("error", message=f"HomePod not found at {args.host}")
        return 2
    conf = confs[0]
    try:
        atv = await pyatv.connect(conf, loop)
    except Exception as exc:
        emit("error", message=f"connect failed: {exc}")
        return 1
    # SIGTERM cancels the stream so the finally block can still tear the
    # AirPlay session down; otherwise the HomePod keeps a stale session.
    loop.add_signal_handler(signal.SIGTERM, asyncio.current_task().cancel)
    watcher = asyncio.create_task(watch_state(args.state, glow, colors))
    try:
        metadata = MediaMetadata(
            title=args.name or "Sound Glow",
            artist="Sound Glow",
            album="Sound Glow",
            artwork=palette_png(colors) if glow else None,
        ) if glow else MediaMetadata()  # audio only, no now-playing: glow stays off
        emit("streaming", device=conf.name, colors=colors, glow=glow)
        await atv.stream.stream_file(sys.stdin.buffer, metadata=metadata,
                                     override_missing_metadata=True)
    except asyncio.CancelledError:
        pass  # stopped by SIGTERM
    except Exception as exc:
        emit("error", message=str(exc))
        return 1
    finally:
        watcher.cancel()
        await asyncio.gather(watcher, return_exceptions=True)
        # close() returns the teardown tasks; they must finish before the loop ends.
        await asyncio.gather(*atv.close(), return_exceptions=True)
        emit("stopped")
    return 0


def main():
    logging.basicConfig(level=logging.WARNING, stream=sys.stderr)
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("scan")
    s = sub.add_parser("stream")
    s.add_argument("--host", required=True)
    s.add_argument("--state", required=True)
    s.add_argument("--name", default="")
    args = p.parse_args()
    if args.cmd == "scan":
        asyncio.run(scan())
        return 0
    return asyncio.run(stream(args))


if __name__ == "__main__":
    sys.exit(main())
