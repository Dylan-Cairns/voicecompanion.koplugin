# Device notes: BOOX Go 6 (Android 11)

On-device checks for the features on the `skip-citations` branch: playback
speed, citation skipping, paragraph-aware request grouping, Bluetooth earbud
control and screen-awake while reading aloud. Everything here ran on a BOOX
Go 6 (1072x1448, Android 11 / SDK 30) with KOReader's launcher and the
kiosk-style lockdown on. CI numbers refer to the runs for the commits named.

This is a test log, not user documentation; see the README for behaviour and
settings.

## Install

- Plugin directory: `/sdcard/koreader/plugins/voicecompanion.koplugin`
- Runtime files: `main.lua`, `_meta.lua`, `configuration.sample.lua`,
  `LICENSE`, `README.md`, and `voicecompanion/` (including
  `voicecompanion/java/`).
- `configuration.lua` is device-local and never committed; the API key exists
  only in that file on the device.
- The plugin version in `_meta.lua` is still `0.1.0`; the branch adds settings
  without renaming it.

## Configuration used for these checks

`configuration.lua` on the device:

- Provider: `openrouter`, `base_url = https://openrouter.ai/api/v1`
- Speech model: `speechify/simba-3.5`
- Voice: `anthony` (American English male)
- Audio format: `mp3`
- Chat model: `google/gemini-3.8-flash`
- Voice engine: `cloud` (also for read-aloud and pronunciation)
- Playback speed: `playback_speed = 1.25` (pitch preserved), selectable under
  `Tools -> Voice Companion -> Settings -> Cloud speech speed`
- Read-aloud: highlight on, `chunk_chars = 900` (hard maximum, ending at a
  paragraph break when one fits), prefetch 2, parallel 2,
  `skip_citations = true`, `media_buttons = true`

## Playback speed

Upstream 0.1.0/main has no speed control for cloud read-aloud. The fork's
`playback-speed` branch adds it:

- Commits `c09d78c` (setting) and `c5409f0` (player-only speed); CI (luacheck +
  144 specs) green.
- Changes: `playback_speed` default `1.0`; "Cloud speech speed" menu
  0.75x-2.0x; the rate is passed only to the player, so "Speak slowly"
  multiplies it there; MediaPlayer `PlaybackParams` speed is set before
  `prepare()` (pitch preserved); README and `configuration.sample.lua` notes;
  6 new specs.
- The provider is deliberately never asked for a different rate. Simba's own
  `speed` field is a pitch-preserving time-stretch of the same render (0.7 gave
  1.427x duration, speech and pauses scaled together, 103 Hz vs 105 Hz median),
  so it sounds no better than the player and would cost a second request. The
  cache key no longer contains the speed, so slowing down reuses the downloaded
  file.
- Known gap: Linux players ignore the option (documented as Android-only), and
  there is no upstream PR.

## Skip citations when reading aloud

Branch `skip-citations` (cut from `playback-speed`):

- `bbd57fa` the feature, `9dff069` a fix found on the device (see below).
- Only vault-reader's markup is used: anchors with `epub:type="noteref"` or
  `role="doc-noteref"`. Ordinary links, superscripts and emphasis are kept,
  and no book-text heuristics are involved.
- Labels are dropped from the spoken text only. The highlight still spans
  them, tapping still opens the evidence, and pagination is untouched.
- Citation labels are also ignored when deciding where a sentence ends (a
  label like `Nkrumah, 1965, ch. 2` no longer ends a sentence at `1965,`), and
  a label that fills a whole paragraph becomes an empty group that read-aloud
  skips.
- Explicitly selected text is not filtered: `ReadAloud:start` takes the
  option, while the selection "Speak" path uses the raw selection.
- Setting: `read_aloud.skip_citations`, default `false`, under
  `Tools -> Voice Companion -> Settings -> Reading aloud -> Skip citations when
  reading aloud`. The test device has it set to `true`.
- Tests: `spec/booktext_spec.lua` (fake crengine: multi-word labels, internal
  punctuation, ordinary links, superscript text, opt-in, empty-range quirk) and
  `spec/readaloud_spec.lua` (config value reaches the sentence walker). CI on
  `9dff069`: luacheck 0 warnings / 0 errors in 35 files, 157 specs passed,
  0 failed (run `45726884015`).

### Device checks (temporary plugin, removed afterwards)

A temporary `zzvc-citation-check.koplugin` walked whole books in skip mode and
compared each sentence with the same sentence in plain mode:

- Nkrumah summary: 1754 sentences, 43 changed. All 43 were paragraphs of
  nothing but citation labels and became empty; 0 leftovers, 0 dropped ordinary
  words.
- David Chapman *Ideas* argument reconstruction: 1576 sentences, 31 changed,
  30 empty, 1 mid-sentence removal:
  plain `...the earlier Meaningness reconstruction and Meta-rationality
  reconstruction provide...` -> skip `...the earlier and provide...`. 0
  leftovers, 0 dropped words, and every highlight range was identical in skip
  and plain mode.
- The first device run caught a real bug: crengine returns a character for a
  zero-width range at an inline element boundary, so a citation-only paragraph
  spoke just `N`. `9dff069` drops empty ranges explicitly and a spec reproduces
  the quirk.

Not verified: that the audio actually sounds like `anthony` (no ear check), and
that the spoken groups are label-free end to end (the check stopped at the
sentence text that feeds TTS; glossary and note popups are untouched).
Footnote refs (`class="fnref"` with `<sup>`) are covered by specs but did not
occur in the books checked on the device.

## Request grouping: paragraph-aware boundaries

Each AI request is rendered independently, so a boundary in the middle of a
paragraph makes the narration change tone there. `e4e262f` on
`skip-citations` makes the grouper stop where the text does:

- `read_aloud.chunk_chars` is a hard maximum, not a target. A group fills up to
  it and then ends at the last sentence whose block ends inside the limit
  (`ends_block`, i.e. paragraph, heading or list item end); a paragraph longer
  than the limit still ends at a sentence.
- Default raised 300 -> 900. Menu presets are one sentence / 300 / 600 / 900 /
  1200, labelled "up to ~N", and the current value reads "up to ~N characters".
- `MIN_BLOCK_CHARS = 120` (or half the limit when that is smaller): a break is
  only used once the group holds that much, so headings and one-line paragraphs
  do not become requests of their own.
- Sentences that do not fit are pushed back rather than dropped, and a
  paragraph end hidden behind a skipped citation label (the label becomes an
  empty sentence) is propagated to the last spoken sentence.
- Paragraph joins still use `\n`, sentence joins a space, so voices pause at
  paragraph ends as before.
- Tests: 7 grouper specs (strict cap, ramp-up, paragraph-end cut, floor guard,
  newline inside the group, never exceeding the cap with an over-long
  sentence) plus a `ReadAloud:start` spec for the empty-label propagation. CI on
  `e4e262f` (run `46074639727`): luacheck 0 warnings / 0 errors in 35 files,
  **161 specs passed, 0 failed**.

### Device check: group boundaries (temporary plugin, removed afterwards)

`zzvc-group-check.koplugin` walked the first ~150k characters of two books with
skip mode on, once with the new grouper at 900 and once with the old size-only
grouper at 300:

| Book | New 900 | Old 300 |
|---|---|---|
| Nkrumah summary | 229 groups, avg 657, max 897, **21%** end mid-paragraph | 384 groups, avg 391, max 672, **78%** mid-paragraph |
| David Chapman *Ideas* | 199 groups, avg 735, max 899, **2%** mid-paragraph | 401 groups, avg 364, max 509, **45%** mid-paragraph |

Both books are mostly short paragraphs, so requests are noticeably longer than
before; a book with very long paragraphs would fall back to sentence ends and
look closer to the old numbers. The remaining mid-paragraph ends are paragraphs
longer than the limit. Not ear-verified: whether the audible tone changes less
at these boundaries (the measurement is structural only).

The Settings submenu was checked on the device: it shows `Text per request: up
to ~900 characters` with one sentence / 300 / 600 / 900 / 1200 presets and 900
selected. The first version of the 900 preset was labelled `Long (up to ~900
characters), ends at paragraph breaks`, which the Go 6 truncates to `ends at
paragraph...`; `49817e6` shortens it to `Long (up to ~900 characters)` (all
presets now end at paragraph breaks, so the note moved to the docs). CI on
`49817e6` (run `46075229600`) also passed.

## Verified on device

`Tools -> Voice Companion -> Diagnostics`:

- Configuration file: PASS (`configuration.lua found`, provider openrouter,
  engine cloud)
- Background requests: PASS
- Audio player (test tone): PASS
- Cloud voice (short phrase): PASS; fetch 1.26 s for 27 chars, playback 2.15 s

Read aloud: started from the open page, highlighted the groups, fetched the
next groups in parallel, and showed the Reading / Pause / Stop bar. Stop
worked. No `crash.log` was created.

Playback speed: a 165-char group whose MP3 is 12.17 s long played in 8.85 s of
wall time at 1.5x (the rest is prepare/poll overhead). `getPlaybackParams`
reported speed 1.5. At 1.0 the same clip class took about 16 s, so the rate is
actually applied rather than just reported.

Not verified by ear: that the output is actually Simba's `anthony` voice. (The
old Mistral-era notes about `voice_3150` and the synthesis-side `speed` field
are history: the provider is now `speechify/simba-3.5`, and the plugin sends no
speed field at all - slowing down is the player's job.)

## Reinstall or update

1. Quit KOReader. On this kiosk-style device `am force-stop` / `am kill` /
   `am start -S` do not end it; tapping the top zone at x > 2/3 (e.g.
   `input tap 800 100`) opens the reader menu on the main tab, then tapping
   `input tap 120 991` exits. A full restart is only needed for Lua/plugin
   changes; `apk` and config edits are read at use.
2. Replace `/sdcard/koreader/plugins/voicecompanion.koplugin` with the branch
   being tested, keeping `configuration.lua`.
3. Start KOReader from its launcher icon, or
   `am start -a android.intent.action.VIEW -d "file://<book>" -t application/epub+zip org.koreader.launcher`.
4. Re-run `Tools -> Voice Companion -> Diagnostics`.

## Bluetooth media buttons (Android) - `ad28e37`

Two mechanisms, because Bluetooth earbuds take a different path than injected
keys:

1. `media_keys.lua` - input-queue hook for HID/headset keys and `input keyevent`
   (`21f2a46`).
2. `media_session.lua` + `voicecompanion/java/classes.dex` - a real Android
   `MediaSession` that AVRCP play/pause actually reaches (`ad28e37`).

### Why the input hook alone did not work with real earbuds

KOReader's shipped `ffi/input_android.lua` returns 0 - not consumed - for
`AKEYCODE_MEDIA_PLAY_PAUSE` (85), `MEDIA_PLAY` (126), `MEDIA_PAUSE` (127),
`HEADSETHOOK` (79) and the other media codes, so they never become Lua events.
The input hook fixed that for keys that pass through `AInputQueue`. AVRCP
commands from a Bluetooth earbud never do: the system's `MediaSessionService`
routes them straight to the app owning the active media session (AOSP Android
11 source: with no session and no last media-button receiver the key is dropped
and logged; `dumpsys media_session` here said "Media button session is null").
So the hook was proven by `input keyevent` but stayed silent for the real buds.

Upstream issue #5136 is the mirror complaint: KOReader used to swallow media
keys so music apps never saw them. A plugin cannot create a `MediaSession`
directly - Java's `MediaSession.Callback` is an abstract class, and JNI cannot
subclass it from Lua.

### The bridge

`voicecompanion/java/vc/MediaBridge.java` uses only public framework APIs
(`MediaSession`, `PlaybackState`, `Handler`, and the activity's window flags).
It is built to `voicecompanion/java/classes.dex` (4,116 bytes) and loaded at
runtime with `DexClassLoader` - no APK install, no unlock, nothing outside the
plugin.

- `start(Context, path)` creates one session named `VoiceCompanion`, sets
  `FLAG_HANDLES_MEDIA_BUTTONS | FLAG_HANDLES_TRANSPORT_CONTROLS`, and installs
  the callback. The session is created on KOReader's native thread, which has
  no `Looper`, so the callback is delivered with
  `Handler(Looper.getMainLooper())`.
- `onMediaButtonEvent` handles ACTION_DOWN only: 85/79 -> `toggle`, 126 ->
  `play`, 127 -> `pause`. Real earbuds send explicit PLAY/PAUSE, not only 85,
  which is why all four are handled.
- Each press is appended as one word to
  `/sdcard/koreader/voicecompanion-media-keys`.
- `setPlaying(bool)` publishes `STATE_PLAYING`/`STATE_PAUSED` with actions
  `PLAY | PAUSE | PLAY_PAUSE` (dumpsys shows actions `518`), so the earbuds and
  the system's media UI track the real state.
- `setKeepScreenOn(Activity, boolean)` posts `FLAG_KEEP_SCREEN_ON` on or off
  to the activity's UI thread; the keep-screen section below explains why it
  cannot be called directly from Lua.
- `stop()` releases the session, so when read-aloud ends the button goes back
  to other apps instead of being captured forever.

Lua side (`voicecompanion/features/media_session.lua`) loads the dex via the
activity's `getClassLoader()`, keeps global refs to the loader and class, and
polls the event file every 250 ms through `UIManager:scheduleIn`. A generation
counter stops the poll loop on close; words already on disk are discarded on
close. Missing dex or any JNI/Java error is non-fatal: read-aloud and the input
hook keep working. `Helper:callStaticOn` in `voicecompanion/jni.lua` invokes
static methods on the loaded class.

`main.lua`: `onReadAloudState` opens the session when read-aloud starts and
closes it on `stopped`; `onMediaSessionEvent` maps `toggle`/`play`/`pause` onto
the same `_actOnMediaKey` path as the input hook (85/126/127 semantics, so a
redundant "play" still falls through to other apps). `onExit` closes the
session. Both mechanisms are gated by `read_aloud.media_buttons` (default
`true`, toggle `Tools -> Voice Companion -> Settings -> Reading aloud ->
Bluetooth play/pause button`).

Rebuild the dex with `voicecompanion/java/build.ps1` (JDK 17 + `android.jar`
API 30 + `r8.jar` d8; the README there lists the inputs). The built file is
committed, so devices and the release zip need no build step;
`tools/package.sh` copies `voicecompanion/` recursively, which includes it.

### Tests and CI

- `spec/media_keys_spec.lua` (10 specs, fake lib): DOWN and UP consumed; all
  four codes; handler declines -> passthrough; queue/event forwarded; other keys
  and touch untouched; events KOReader already handled skipped; UP consumed even
  if the handler stops acting; repeated DOWNs answered without re-running the
  handler; handler error still forwards; uninstall restores the library.
- `spec/media_session_spec.lua` (12 specs, stubbed `ffi`/JNI): missing dex,
  load failure, successful load path, event words dispatched in order, partial
  file handling, close stops polling and removes the file, `setPlaying` before
  open, release order, handler errors isolated, generation guard, defaults for
  dex/event paths.

CI on `ad28e37` (run `46326081086`): luacheck clean, **183 specs passed,
0 failed** (17 s).

### Device check (lockdown on)

Synced `ad28e37`, restarted KOReader, started read-aloud on Nkrumah:

- `dumpsys media_session` -> "Media button session is
  org.koreader.launcher/VoiceCompanion".
- `cmd media_session dispatch play-pause` (the AVRCP-equivalent path) paused and
  then resumed reading; `dumpsys` showed `state=2` then `state=3`.
- Stop read-aloud -> the session closed ("Media button session is changed to
  null"), so the button is not held while idle.
- `input keyevent 85/126/127/79` still work through the input hook; `input
  keyevent 25` still turns the page.
- **Real earbuds (Beats Studio Buds +): play/pause pauses and resumes
  read-aloud.** Logcat confirms `MediaSessionService ... Sending KeyEvent
  {KEYCODE_MEDIA_PAUSE / KEYCODE_MEDIA_PLAY} to
  org.koreader.launcher/VoiceCompanion`. No `crash.log` at any point.

The input hook stays for HID/headset keys and injected keyevents; the media
session is what the earbuds use.

## Keep the screen awake while reading aloud

The Go 6's Onyx power manager ignored Android's `screen_off_timeout`
(`2147483647`) and `sys.onyx.idledelay=10000` while KOReader was in front:
about ten seconds after the device became idle, `PowerManagerService` logged
`Enter idle mode` and `ONYX_PM_STATE` went `on[0] -> freeze[1]`. Before the
fix, the same idle path reached `ONYX_PM_STATE ... freeze[1]` at 14:51:11
while KOReader was foreground and narrating.

`voicecompanion/features/keep_screen_on.lua` now sets
`WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON` on KOReader's own window
while read-aloud is playing. `main.lua`'s `onReadAloudState` calls it with
`state == "playing"`; pause, stop, close and exit clear it. The flag is on
the activity window, so it works in FreeKiosk's multi-app mode as well as
dedicated mode.

The flag cannot be set from Lua directly: `Window.addFlags()` ends in
`ViewRootImpl.requestLayout()`, which throws
`CalledFromWrongThreadException` on KOReader's native thread. The Java
bridge's `MediaBridge.setKeepScreenOn(Activity, boolean)` posts the change
with `Activity.runOnUiThread()`. A `PowerManager` wakelock was not an option:
the launcher manifest has no `android.permission.WAKE_LOCK`.

Verified on the device (KOReader PID 7688, Android 11), with narration
playing and `dumpsys battery unplug` simulating an unplugged charger:

- Start -> `fl=KEEP_SCREEN_ON`, log `VoiceCompanion: keep screen on true`,
  `mWakeLockSummary=0x1`.
- Pause -> flag cleared, log `keep screen on false`; resume -> flag and
  wakelock restored; stop -> flag cleared and the media session closed.
- About five minutes off-power: `mPlugType=0`, `mStayOn=false`,
  `mWakeLockSummary=0x1`, `mUserActivitySummary=0x2`. Onyx still logged
  `Enter idle mode` / `GOING_TO_IDLE` once, but no
  `ONYX_PM_STATE ... freeze[1]` followed; audio kept playing, the page
  advanced, the screenshot stayed bright and `mScreenState=ON`.
- After the test, `dumpsys battery reset` restored USB power
  (`mPlugType=2`), stop cleared the flag, and `mWakeLockSummary` returned
  to `0x0`.

Not verified: a physical charger removal (the test used `dumpsys battery
unplug`, then reset it), and other Onyx models or Android versions. USB adb
stayed connected throughout; Wi-Fi adb was blocked by the router.

## Diagnosing a read-aloud that goes quiet

Start with what the screen shows, then read
`koreader/cache/voicecompanion/timing.log` (it is rotated at 64 KB and every
line starts with the local time):

| What you see | Likely cause | What the log shows |
| --- | --- | --- |
| Bar still says **Loading voice…**, no sound | The request has not produced audio (network, provider, or the worker deadline fired) | `fetch start <job>` with no `fetch done`/`FAIL`/`fetch cancel <job>` after it; `FAIL` lines name the error |
| Bar says **Paused** although nobody pressed pause | Media pause from earbuds, another app taking audio focus, or a Bluetooth route change | `read aloud paused`; `media session pause acted` or `media key 85 acted`; `playback stopped at …` when the player was interrupted |
| No bar, reading stopped | The app was backgrounded (kiosk HOME, screen off, another activity) or the document was closed | `read aloud stop: suspend` / `close document` / `exit`, then `fetch cancel <job> (suspend)` |
| Reading continues but text is skipped | The player reported an end before the clip was over (old behaviour) | Now instead: `playback stopped at 1.2s of 4.0s` and a visible error; the sequence stops rather than skipping |
| Nothing in the log at all | The plugin never got as far as a request | Check that the book is reflowable and that the tap reached **Read from here**; `read aloud playing` is written when a sequence starts |

`fetch` lines carry the cache file name as the job id, so a start can be
matched to the audio file it produced and to its cancel or failure. Cancel
lines include the reason (`user stop`, `suspend`, `close document`,
`interrupted`, ...).

### Incident note: 8 December 2026

Read-aloud went quiet at 08:20:57 and **Read from here** then gave no bar and
no audio. Logcat showed FreeKiosk sending HOME, which backgrounds KOReader
(`onPause` -> `onSuspend`), so the 08:20:57 stop was the lifecycle hook, not a
crash. Between 08:14 and 08:20 several requests started but never completed
*or* were cancelled; a 27-character request in the same window succeeded in
2.2 s, so the network was not simply down. The pre-reboot logcat was lost, so
why those particular requests stalled is still unexplained. What changed
since:

- requests, playback and read-aloud state now all go to `timing.log`, with a
  job id on every fetch and a reason on every cancel (this section);
- a pause requested while audio is loading no longer cancels the request (it
  is applied as soon as playback starts), and resume restarts the group that
  was being prepared instead of the page top or the previous group;
- a player that goes quiet before the end of its clip is reported instead of
  being treated as finished, so text is never skipped silently;
- the worker deadline now follows the provider's own `timeout` (plus room for
  the one retry) instead of a separate hard-coded value;
- if the background fork cannot start, the request fails visibly instead of
  running on the UI thread and freezing the reader.

Device trial after these changes: add `timeout = 20` to the top level of
`configuration.lua` (leave the API key untouched - never print or rewrite it)
and run one read-aloud session, then check `timing.log` for `fetch start` /
`fetch done` pairs and any `fetch cancel` reason. The default stays 60 s; 20 s
is only being tried on this device.
