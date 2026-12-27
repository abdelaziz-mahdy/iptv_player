# features/player

## PlayerController abstraction (`video_controller.dart`)

Backend-agnostic interface. All backends implement:
`initialize(url)` / `play()` / `pause()` / `seek()` / `setVolume()` / `dispose()`
+ getters: `status` (Stream<PlayerStatus>), `position`, `duration`, `isPlaying`,
  `streamBadge` (resolution string, e.g. "1280×720"), `currentBitRate` (bits/sec or null).

`PlayerStatus` is an immutable `Equatable` snapshot emitted on every state change.

---

## Backend: fvp (MDK) behind `video_player`

One backend everywhere — `VideoPlayerControllerAdapter` (`video_controller.dart`),
built directly in the `/player` route. media_kit/libmpv was the Android player
until the decoder-to-SurfaceView path landed; it is gone (removed with its
`media_kit_libs_android_video` natives, which clashed with MDK's).

- Wraps `video_player` with fvp (MDK); registered once via `fvp.registerWith()`.
- On Android uses `VideoViewType.platformView` with `'tunnel': false`: MDK
  renders into the SurfaceView through GL, and `maxWidth`/`maxHeight` scale 4K
  down to 1080p. `'tunnel': true` (MediaCodec writing straight into the
  SurfaceView) is the only path that keeps 4K at full rate on the TV (24.0 fps
  at 4K24, 56.3 at 4K60, against ~22 through GL), but it is OFF until
  wang-bin/fvp#420 is fixed in MDK: with it a seek can freeze the picture while
  audio plays (resume 10/30, seek during playback 10/10 on the emulator), and
  the stalled decoder is never released, so after a few seeks the TV cannot
  open video at all. Reopening the stream at the target instead of seeking was
  tried and reverted: it stalled the same way on the TV.
- `'audio.renderer'` is `AudioTrack` (`kAudioRenderer`). With AAudio, players
  shared one low-latency endpoint that died when the TV changed audio output,
  and every later video was silent. AudioTrack is rerouted by the system.
- `'buffer': '2000+30000'` — 30 s of network buffer; the default 1 s/4 s
  starved on burst-serving IPTV providers.
- `'seekInCache': false` (fork option): every seek goes to the source
  through the relay. MDK's in-cache seek froze the picture on the TV, and
  the frozen player's release then hung (2026-12-11: 7 of 11 in-cache seeks
  followed by a freeze or leak, 1 of 15 source seeks).
- `initialize(startAt:)` seeks after init (video_player has no start option).

**Pinned to a fork** (`pubspec.yaml` `dependency_overrides`):
abdelaziz-mahdy/fvp `app/dispose-fixes`, which is fvp 0.40.0 (the SurfaceView/
tunnel work of PR #379 shipped in 0.38) plus two open upstream PRs:
wang-bin/fvp#413 deletes the MDK player off Android's main thread (a stuck
decoder froze the TV into an ANR on close, #412), and the platform-view PR
stops `surfaceDestroyed` from touching an already deleted player (SIGSEGV).
Drop the override once both ship. Repro: `benchmarkplayer` cycle/teardown
modes (`BENCH_CYCLES`, `BENCH_MODE=teardown`).

**HDR caveat (tunnel only):** direct-to-surface output wedges the Realtek
decoder on HDR content (mdk-sdk#361 — h264 + PQ/BT.2020 VUI stalls, HEVC
10-bit HDR10 plays). Recheck before turning `tunnel` back on.

## `kFvpCaptureBuild` (`core/debug_flags.dart`)

The only debug flag left (`core/debug_flags.dart`), off in shipping builds:
- `FVP_CAPTURE=true` — root logging listener plus MDK `logLevel: all`, so the
  full MDK log reaches logcat for upstream reports.

---

## VodProxy (`vod_proxy.dart`)

Movies and episodes play through `http://127.0.0.1:<port>/v/<token>`
(`PlayerCubit.wrapUrl`, set by the router; live channels and a failed relay
use the provider URL). The user's provider sends ~10% of the requested
bytes at full speed per connection, then ~1.2 Mb/s for good (measured
2026-12-06); a new connection at the same byte gets the burst again. The
relay reads up to 32 MB ahead, samples speed only while not paused for a full
buffer, and reconnects at the current byte when the 5 s average drops under
25% of the connection's peak (not before 10 s). The old connection is closed
first (one-stream accounts); a new player request for the same token drops
the previous one. It always asks upstream for `bytes=N-`, because the
provider omits `Accept-Ranges`. Real run: 424 MB in 2 min against 78 MB
direct.

The body goes out on the detached socket (`detachSocket`, `Connection:
close`), because `HttpResponse.add`/`flush` keep succeeding after the player
hangs up: a closed player's relay pulled the rest of the file from the
provider at full speed (TV 2026-12-06: four at once, app at 290% CPU). The
socket's `onDone` aborts the relay.

Only the newest `wrap()` URL is served: `wrap()` drops every earlier token
(404) and aborts its relays, and the cubit calls `releaseUrl` on close and on
background, so old relays cannot kick the new one off a one-stream account.

## PlayerCubit (`cubit/player_cubit.dart`)

Manages playback state, controls visibility, and VOD progress persistence.

**Startup sequence:** `start()` → refuse an empty url → `initialize(url)` →
seek to resume pos → `play()` → enable wakelock → subscribe to `status` stream
→ start timers. A failure is classified into `PlaybackFailure`
(network/unavailable/refused/timeout/unknown), emitted to state and rendered as
a localized message with Retry — `start()` never throws.

**Timers running during playback:**
- `_bitrateTimer` (2 s): polls `currentBitRate` / `streamBadge` → updates badge.
- `_controlsTimer` (4 s idle): auto-hides controls while playing; resets on any interaction.
- `_progressTimer` (10 s): periodic VOD progress checkpoint (`progressSaveInterval`).

**VOD progress saving — GOTCHA on TV:**
Saved every 10 s via `_tickSaveProgress()` AND immediately when the app is
backgrounded (`player_screen.dart`'s `WidgetsBindingObserver`). Also saved in `close()`.

**Background = release (Android):** on `hidden`/`paused` the screen calls
`suspendForBackground()`: save progress, `PlayerController.release()` (frees the
native player and decoder), and `resumeFromBackground()` on `resumed` reopens at
the saved position (live: live edge), paused if it was paused. A decoder left
open while Android freezes the app and the TV deep-sleeps jams, can never be
freed (fvp#412) and blacks out every later video (TV logs 2026-12-04). A
`_session` counter stops a `start()` that was still opening.
**Leak + stuck detection (adapter):** every native release is timed
(`player released (why) in N ms`); one still running after 5 s logs
`decoder leaked` and bumps `leakedPlayers`. A new player waits up to 5 s
for older releases to finish (`CloseGate`) before it opens: on the TV,
releases overlapped by a new open were the ones that leaked (5 of 6,
2026-12-11). The ordering used to come for free: before fvp#413 the
delete blocked the main thread (ANR, then Android killed the app, which
freed the decoder). #413 moved the delete to a helper isolate, so a stuck
delete now leaks its decoder instead and the next player could open
alongside it. Don't revert #413; keep the gate. A 2 s watchdog flags `stuck` when
the position is frozen 12 s while playing, or 60 s with ≥ 10 s loaded (not
during the refill hold); the cubit shows `PlaybackFailure.stuck` with Retry.
**Do not rely on `close()` alone** — TV apps are killed without a clean dispose.
Guard: `_saveProgress` skips when `position <= Duration.zero` (covers the periodic
tick, backgrounding, AND close) to avoid clobbering an existing resume point when
the user backs out during initial buffering.
Live channels (`isLive = kind == MediaKind.channel`) are **never** saved.
Watched rule: at ≥ 95% (`kWatchedFraction`, `WatchProgressX.isWatched`) an item is
"finished" — `start()` skips the resume seek (replays from zero) and
`continueWatching` filters it out; the row is kept for episode indicators.

**Stream badge logic (`computeStreamBadge`):**
Priority: bitrate, shown in bytes (MB/s or KB/s, 1024-based) > resolution string > null (badge hidden).

---

## PlayerScreen (`player_screen.dart`)

- Accepts `PlayerController` and `PlaybackRepository` directly (no DI) — tests
  can inject fakes without a service locator.
- `_buildVideoSurface()` wraps `VideoPlayer` in an `AspectRatio` — the widget
  itself fills its constraints, and the parent Stack is `StackFit.expand`, so
  without it the picture is stretched to the panel shape. It rebuilds on
  controller value changes (live streams switch resolution mid-play).
- `WidgetsBindingObserver.didChangeAppLifecycleState` → Android: suspend on
  `hidden`/`paused`, resume on `resumed`; elsewhere `saveProgressNow()`.
- `HardwareKeyboard.instance.addHandler` — any key reveals controls / resets the
  idle timer. It also owns the first left/right press while no control has
  focus: that seeks ±10s and moves focus onto the scrubber, so the highlight
  sits on what is moving and later presses go to the scrubber's own handler.
  It must live here, not in a Focus handler — it runs before focus dispatch,
  and afterwards "were the controls hidden?" cannot be answered. Returns true
  only when it seeks.
- Controls use `_hideable()` = `AnimatedOpacity` + `IgnorePointer` + `ExcludeFocus`
  so hidden controls are fully invisible and unreachable by D-pad focus.
- Focus management: `_rootFocus` holds focus while controls are hidden; on reveal,
  focus is moved to `_playPauseFocus` (play/pause button) via `addPostFrameCallback`.
- Live channels show a red `_LivePill`; skip buttons and scrubber are VOD-only.
- `WakelockPlus` enabled on `start()`, disabled in `close()`.

---

## Test hooks (used in `test/features/player/`)

- `PlayerCubit.saveProgressNow()` — force a progress save without waiting on timer.
- `PlayerCubit.hideControlsForTesting()` — hides controls immediately (skips idle timer).
- `PlayerCubit.pollBitrateBadgeForTesting()` — drives one `_tickBitrate()` tick.
