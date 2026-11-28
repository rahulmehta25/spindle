<p align="center">
  <img src="docs/spin.gif" width="640" alt="Spindle: a 3D turntable lying on the desktop with the session's album sleeves next to it">
</p>

<h1 align="center">Spindle</h1>

<p align="center">
  A turntable lying on your Mac desktop. Whatever is playing in Spotify or Apple Music
  spins on a 3D record player, and the albums you played in a session pile up beside it as sleeves.
</p>

---

Spindle is a small native macOS app written in Swift. It lives in the menu bar and puts a
transparent widget on the desktop layer: above your wallpaper, below every window, on every Space.
The turntable is a real 3D scene seen from above and to the side, lit by a key light, with soft
shadows that fall onto your wallpaper. The album art becomes the record label, and the tonearm
lifts onto the groove and works its way toward the centre as the song plays.

After you listen for a while, each album you played lands on the desk next to the turntable as a
sleeve, newest on top with its record half pulled out. Click a sleeve to play it again. A session
ends after 20 minutes of silence, and sleeves clear themselves after a day (or 12 hours, or 3 days).

## Things to try

<p align="center">
  <img src="docs/interactions.gif" width="640" alt="Hover cards, dragging the tonearm, scratching, a sleeve flying onto the platter, and the top-down view">
</p>

- **Hover anything.** The record, tonearm, speed knob and each sleeve get a card: the time in the track, the songs you played from an album, what a click does. Hovered sleeves lift off the desk, and the camera leans a few degrees toward the pointer.
- **Drag the tonearm** onto the record and drop it: playback jumps to that point in the song (the card shows where, before you let go). Drop it on its rest to pause.
- **Scratch.** Grab the record and turn it. The platter stops under your hand, and when you let go the track jumps forward or back by however far you turned it (one turn at 33⅓ is 1.8 seconds).
- **Click a sleeve.** Its record lifts out, arcs over and drops onto the platter, and that album starts playing.
- **Click the speed knob** to cycle slow, 33⅓ and 45.
- **Double-click the desk** to swing between the angled view and a top-down view.
- **Skip a track** and the old record lifts off as the new one drops into place. A soft light over the platter takes on the colour of the album cover.

<p align="center">
  <img src="docs/flat.png" alt="The flat style: a top-down walnut turntable with sessions laid out as rows of sleeves">
  <br><sub>The lighter flat style: top-down turntable, with sessions as rows of sleeves</sub>
</p>

## Features

- **Spotify and Apple Music**, detected automatically. If both are open, the one playing wins.
- **A 3D turntable on the desk.** SceneKit scene with a walnut, black or white plinth, an aluminium platter, a chrome tonearm, feet, a speed knob and a strobe light that glows while playing.
- **Real motion.** The platter spins up with inertia and coasts down when you pause, at 33⅓, 45 or a slower "chill" speed.
- **A tonearm that tracks the song.** It swings onto the lead-in groove when playback starts, moves inward with the track position, and returns to its rest when you pause.
- **Session sleeves.** Albums you actually listened to (30 seconds or more, skips don't count) are laid out next to the turntable and cleared after the retention window you pick.
- **Lives on the desktop.** Drag it anywhere, or lock it so clicks pass straight through.
- **Hands-on controls.** Click the record to play or pause, drag the tonearm to seek, scratch the record, click a sleeve to put it on. Right-click for next, previous and lock.
- **Menu bar panel** with the current track, transport controls and settings: 3D or flat, size, theme, tonearm, base, track title, session sleeves and how long to keep them, hide when idle, open at login.
- **Cheap when idle.** About 1.5% of one core while the 3D record spins and 0% while paused (see [Performance](#performance)).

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
Spotify / Music ──distributed notification──▶ NowPlayingService ──▶ @Observable state ──▶ SwiftUI
        ▲                                       │ AppleScript read,          │
        └───────────── AppleScript ◀────────────┘ 3 s fallback poll          ├─▶ SceneTurntableView (SceneKit, 3D)
                                                        │                    └─▶ TurntableView (Core Animation, flat)
                                                        ▼
                                              SessionLog ──▶ SessionStore (JSON + artwork thumbnails,
                                                                pruned after the retention window)
```

None of the interactions cost anything while you are not touching the widget: they run on mouse
events and short animation bursts, and the scene goes back to drawing only on change as soon as they
finish.

The code is split in two targets. `SpindleCore` is plain Swift with no AppKit: parsing, choosing a
source, the spin physics, the tonearm geometry (including turning a dragged arm into a seek), the
layout projection and the session log. It has 46 unit tests. `Spindle` is the app: the player bridge, the windows, the SceneKit and Core
Animation turntables, the session store and the SwiftUI menu.

### Design decisions

**A real 3D scene, not a tilted picture.** The first version tilted a flat Core Animation drawing,
which still read as a picture facing you. The 3D style is a SceneKit scene instead: a chamfered
plinth box on feet, cylinders for the platter, record and tonearm parts, physically based
materials, and a camera 54° above the desk and 16° to the side. The deck's 2D layout (record
centre, tonearm pivot, groove radii) is shared with the flat style, so both use the same
`TonearmGeometry`. The vinyl uses a Blinn material rather than PBR, because the studio lighting
environment that makes the metal look right turns PBR vinyl grey.

**Shadows on a transparent window.** SceneKit's shadow maps need a surface to land on, and the
desktop behind a transparent window is not part of the scene. Each object gets a blurred shadow
card instead, offset away from the key light. Each sleeve's card sits just under the sleeve, so it
falls on the sleeve below it.

**Spin on the render thread, render only while spinning.** `SpinPhysics` is stepped in SceneKit's
per-frame callback behind a lock, at 30 fps. The view renders continuously only while the
record is playing or coasting to a stop; once it is at rest, SceneKit draws only when something
changes. The flat style does the same with a `CADisplayLink` that pauses at rest.

**Push first, poll second.** Both players post a distributed notification
(`com.spotify.client.PlaybackStateChanged`, `com.apple.Music.playerInfo`) on every play, pause and
skip, so the widget reacts immediately. A 3 second poll backs that up. The UI only updates when
something changed in a way you could see: a new track, a new state, or a position jump of more
than 1.5 s (a seek).

**Count listening time from the player, not the timer.** Background apps get their timers
throttled by App Nap, so polls can arrive 10 or more seconds apart while music plays. A first
version capped each step at 10 seconds and under-counted a 40-second listen as 19. The session
log now credits the change in the player's own position, capped by the wall-clock gap so a forward
seek is not counted as listening. With no position (some streams), it falls back to the capped
wall-clock step. A track counts once it has been heard for 30 seconds, or half its length if it is
shorter than a minute.

**History that cleans up after itself.** Sessions are stored as JSON in
`~/Library/Application Support/Spindle`, with a 240-pixel JPEG of each track's artwork so the
sleeves still render after a relaunch. Every five minutes, sessions older than the retention window
are dropped along with any artwork nothing references any more.

**AppleScript, never launching anything.** `tell application "Spotify"` launches Spotify if it is
closed, so Spindle checks `NSRunningApplication` before it sends a script. Spotify also posts a
"stopped" notification while it quits, and scripting it at that moment would relaunch it, so a
player that just reported "stopped" is left alone for two seconds. Each status script returns one
string with fields joined by ASCII 31 (the unit separator), so a title like `A | B` parses
correctly. The parser also handles Spotify's millisecond durations, locale decimals (`215,5`) and
raw constants such as `kPSP`. The one exception to "never launch" is clicking a sleeve, which is an
explicit request to play.

**The desktop window.** A borderless, transparent `NSWindow` one level above
`kCGDesktopIconWindowLevel` sits above the desktop icons and below every normal window. Its
collection behaviour (`canJoinAllSpaces`, `stationary`, `ignoresCycle`) keeps it on every Space
and out of Mission Control and Cmd-Tab. Locking it turns on `ignoresMouseEvents`.

## Performance

Measured on a MacBook Pro (M4 Max) running macOS 26.7.1, medium size, demo mode, using
`top -l 5 -s 2` against the Spindle process:

| Style | Spinning (CPU, one core) | Paused (CPU) | Memory spinning / paused |
| --- | --- | --- | --- |
| 3D (SceneKit, 30 fps) | 1.3–2.0% | 0.0% (demo) · 0.1–0.2% with Spotify open | ~380 MB / ~115–130 MB |
| Flat (Core Animation, 60 fps) | 1.0–1.2% | 0.0% | ~30 MB |

These numbers cover the Spindle process only. GPU work and WindowServer compositing are not
included. The 3D style's memory is mostly SceneKit's Metal resources and multisampled render
targets; the flat style is the lighter choice if that matters to you.

## Development

```bash
make test        # swift test: parser, source choice, clock, physics, geometry, projection, sessions
make app         # build/Spindle.app
make universal   # arm64 + x86_64
make demo        # fake playing track, click the record to pause
make icon        # regenerate the app icon
make selftest    # scripted walk through every 3D interaction, with a capture per step
```

`SPINDLE_DEMO=paused` starts demo mode paused. Demo mode also seeds two made-up sessions and uses
throwaway settings, so it never touches your saved history or preferences.

`make selftest` feeds synthetic mouse events straight to the 3D view (hover each part, carry the
tonearm in, scratch, click the knob and a sleeve, double-click for top-down) and saves a capture of
the window after each step to `build/selftest`, without moving your real pointer. The GIF above is
made from those captures. Settings live in the `io.github.rahulmehta25.spindle` defaults domain.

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
