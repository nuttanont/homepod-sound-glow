# Sound Glow for any app (HomePod mini 2)

HomePod's Sound Glow (HomePod software 27.2+) takes its colour from the artwork
of what is playing. Apps like YouTube / YouTube Music send no artwork over
AirPlay, so the light stays off. This Mac app captures any app's audio, streams
it to the HomePod itself, and sends a striped "cover" in the palette you pick.

```
App audio ──ScreenCaptureKit──▶ Sound Glow.app ──WAV on stdin──▶ engine/glow_engine.py ──AirPlay (RAOP) + cover──▶ HomePod
                                     │ state.json (glow on/off, colours) ──watched──▶ engine pushes a new cover live
```

<p>
  <img src="docs/images/glow-tab.png" width="380" alt="Glow tab: Light up the HomePods switch with Warm, Cool, Aurora, Candy and Custom palettes">
  <img src="docs/images/audio-tab.png" width="380" alt="Audio tab: streaming to the Living Room HomePod from all apps">
</p>

How it works, with diagrams: [docs/how-it-works.md](docs/how-it-works.md).

## Layout

| Path | What |
|---|---|
| `GlowApp/Sources/SoundGlow/` | SwiftUI app: settings window, Bonjour discovery, ScreenCaptureKit audio capture |
| `engine/glow_engine.py` | pyatv streamer: AirPlay audio + palette cover, live cover updates |
| `scripts/build_app.sh` | builds and ad-hoc signs `build/Sound Glow.app` with `swiftc` (no Xcode needed) |
| `tools/test_glow.py` | one-shot proof: stream a tone with a solid-colour cover |

## Build and run

```sh
scripts/build_app.sh          # needs Command Line Tools + python3.12; creates .venv if missing
open "build/Sound Glow.app"
```

1. Allow **Screen & System Audio Recording** for Sound Glow when macOS asks (System Settings → Privacy & Security).
2. **Audio** tab: pick the HomePod and the app to play from (or All apps), then **Start streaming**.
3. **Glow** tab: pick Warm / Cool / Aurora / Candy, or Custom (1–5 colours). Colour changes apply while streaming.
4. Keep the Mac's own output on its speakers (not AirPlay) and turn it down: the app sends the audio to the HomePod itself.

## Notes

- Audio reaches the HomePod about 2 s late (fine for music, not for lip-sync).
- Each cover gets an extra black stripe; it makes the glow's brightness change easier to see.
- Glow off = no now-playing data is sent, so it takes effect on the next start.
- Apple's Home app can't be extended: custom colours live in this app only.
- The app is ad-hoc signed, so macOS forgets its Screen & System Audio Recording permission after every rebuild.
  Run `tccutil reset ScreenCapture local.homepodmini2.soundglow` and allow it again.
- The app writes a log to `~/Library/Application Support/SoundGlow/app.log`.
- Findings on how Sound Glow reacts (artwork drives colour, black stripe, video media type turns it off)
  come from [DualPod](https://github.com/NightLightTw/dualpod) (GPL-3.0). No code was copied from it.
- `srptools` must stay below 2.0 for pyatv 0.18 (see `engine/requirements.txt`).
