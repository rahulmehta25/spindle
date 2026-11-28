<p align="center">
  <img src="docs/spin.gif" width="420" alt="Spindle spinning a record on the desktop">
</p>

<h1 align="center">Spindle</h1>

<p align="center">
  A turntable for your Mac desktop. Whatever is playing in Spotify or Apple Music
  shows up as a vinyl record that spins while the music plays and coasts to a stop when you pause.
</p>

---

Spindle is a small native macOS app written in Swift. It lives in the menu bar and pins a
borderless widget to the desktop layer: above your wallpaper, below every window, on every Space.
The album art becomes the record label, and the tonearm drops onto the groove and works its
way toward the centre as the song plays.

<p align="center">
  <img src="docs/variants.png" alt="Light theme, no base, record only, and paused">
  <br><sub>Light theme · no base · record only · paused with the arm parked</sub>
</p>

## Features

- **Spotify and Apple Music**, detected automatically. If both are open, the one playing wins.
- **Real motion.** The platter spins up with inertia and coasts down when you pause, at 33⅓, 45 or a slower "chill" speed.
- **A tonearm that tracks the song.** It swings onto the lead-in groove when playback starts, moves inward with the track position, and parks on its rest when you pause.
- **Lives on the desktop.** Drag it anywhere, or lock it so clicks pass straight through to the desktop.
- **Click the record to play or pause.** Right-click for next, previous and lock.
- **Menu bar panel** with the current track, transport controls and all settings: size, dark or light theme, tonearm, turntable base, track title, hide when idle, open at login.
- **Cheap to leave running.** Measured at about 1% of one core while spinning and 0% while paused (see [Performance](#performance)).

## Install

Spindle needs macOS 14 Sonoma or later and Xcode 16 or later (for the Swift 6 toolchain).

```bash
git clone https://github.com/rahulmehta25/spindle.git
cd spindle
make run
```

`make run` builds a release `build/Spindle.app`, signs it ad hoc, and opens it. Drag it into
`/Applications` if you want it to stay. The first time Spindle reads a player, macOS asks whether
Spindle may control Spotify or Music. Click **OK**. If you clicked **Don't Allow**, the menu bar
panel shows a button that opens **System Settings › Privacy & Security › Automation**.

To try it without a player open:

```bash
make demo
```

## How it works

```
Spotify / Music ──distributed notification──▶ NowPlayingService ──▶ @Observable state
        ▲                                       │  (AppleScript read,          │
        └───────────── AppleScript ◀────────────┘   3 s fallback poll)        ▼
                                                              SwiftUI ──▶ TurntableView (Core Animation)
                                                                            │ record layer: rotated by SpinPhysics
                                                                            │ tonearm layer: TonearmGeometry
                                                                            ▼
                                                     borderless NSWindow at the desktop-icon level
```

The code is split in two targets. `SpindleCore` is plain Swift with no AppKit: parsing, choosing a
source, the spin physics and the tonearm geometry. It has 25 unit tests. `Spindle` is the app:
the player bridge, the window, the Core Animation turntable and the SwiftUI menu.

### Design decisions

**Push first, poll second.** Both players post a distributed notification
(`com.spotify.client.PlaybackStateChanged`, `com.apple.Music.playerInfo`) on every play, pause and
skip, so the widget reacts immediately. A 3 second poll backs that up and keeps the playback
position honest for the tonearm. The UI only updates when something changed in a way you could
see: a new track, a new state, or a position jump of more than 1.5 s (a seek). Normal drift between
polls is ignored, so a poll does not redraw anything.

**AppleScript, never launching anything.** `tell application "Spotify"` launches Spotify if it is
closed, so Spindle checks `NSRunningApplication` before it sends a script. Spotify also posts a
"stopped" notification while it quits, and scripting it at that moment would relaunch it, so a
player that just reported "stopped" is left alone for two seconds. Each status script returns one
string with fields joined by ASCII 31 (the unit separator), which never appears in track metadata,
so a title like `A | B` parses correctly. The parser also handles the details that differ between
players: Spotify reports duration in milliseconds and Music in seconds, AppleScript formats decimals
with the user's locale (`215,5`), and an unloaded dictionary can return raw constants such as
`kPSP` instead of `playing`.

**Draw once, rotate a layer.** The record (vinyl, grooves, label art, spindle hole) is rendered into
one bitmap per track and size. Each frame then changes a single layer transform, which the GPU
composites, instead of redrawing anything. The light sheen is a separate conic gradient that does
not rotate, which is what makes the spinning read as real: on a real record the reflections stay
still while the grooves move under them.

**Physics, not a looping animation.** A repeating Core Animation rotation can only start and stop
abruptly. `SpinPhysics` moves the angular velocity toward its target exponentially (a 0.35 s time
constant spinning up, 0.6 s coasting down), driven by a `CADisplayLink` capped at 60 fps. Once the
platter is at rest the display link pauses, so a paused or idle widget does no per-frame work.

**Geometry for the tonearm.** `TonearmGeometry` works in units of the record radius. Given a
groove radius, it sweeps the arm clockwise from its rest angle and bisects to the angle where the
stylus meets that groove. Track progress maps linearly from the lead-in groove to the run-out
groove. Streams and radio have no length, so the arm stays on the lead-in groove.

**The desktop window.** A borderless, transparent `NSWindow` one level above
`kCGDesktopIconWindowLevel` sits above the desktop icons and below every normal window. Its
collection behaviour (`canJoinAllSpaces`, `stationary`, `ignoresCycle`) keeps it on every Space
and out of Mission Control and Cmd-Tab. Locking it turns on `ignoresMouseEvents`, so it behaves
like part of the wallpaper.

## Performance

Measured on a MacBook Pro (M4 Max) running macOS 26.7.1, medium size, using `top -l 6 -s 2` against
the Spindle process in demo mode:

| State | CPU (one core) | Memory |
| --- | --- | --- |
| Spinning | 1.0–1.2% | ~30 MB |
| Paused or idle | 0.0% | ~30 MB |

These numbers cover the Spindle process only. The compositing of the rotating layer happens in
WindowServer and is not included.

## Development

```bash
make test        # swift test: parser, source choice, playback clock, physics, geometry
make app         # build/Spindle.app
make universal   # arm64 + x86_64
make demo        # fake playing track, click the record to pause
make icon        # regenerate the app icon
```

`SPINDLE_DEMO=paused` starts demo mode paused. Settings live in the
`io.github.rahulmehta25.spindle` defaults domain.

The app is signed ad hoc with the hardened runtime and the
`com.apple.security.automation.apple-events` entitlement. To distribute it, set `SIGN_IDENTITY`
to a Developer ID certificate before `make app` and notarize the result.

## Roadmap

- Fall back to the iTunes Search API for Apple Music radio and streams that have no artwork.
- A small "scratch" interaction: drag the record to scrub the track.
- Multiple display support beyond remembering one position.

## Acknowledgements

Inspired by desktop now-playing widgets such as Vinyl for Mac. Spindle is an independent project
written from scratch and is not affiliated with Spotify or Apple.

## License

MIT. See [LICENSE](LICENSE).
