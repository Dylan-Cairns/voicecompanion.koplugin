# Changelog

This fork starts from
[imanedr/voicecompanion.koplugin](https://github.com/imanedr/voicecompanion.koplugin)
at commit `287e6df` (upstream `main`, after the v0.1.0 release). The entries
below are changes in this fork, not upstream.

## Unreleased

### Read aloud

- **Cloud speech speed.** A 0.75x-2.0x setting, applied by Android's
  `MediaPlayer` after a normal-speed request, so it works with every provider
  and costs no extra request. Pitch is preserved. Linux desktop players keep
  playing at normal speed.
- **Paragraph-aware request groups.** The default group size is now 900
  characters (was 300), with presets for one sentence, 300, 600, 900 and 1200.
  A group ends at the last paragraph break that fits, with a minimum block
  size so headings do not become requests of their own.
- **Skip citations when reading aloud.** An optional setting removes
  vault-reader citation and footnote labels (`epub:type="noteref"` and
  `role="doc-noteref"`) from the spoken text while keeping them visible and
  tappable on the page. Sentence boundaries and citation-only paragraphs are
  handled.
- **Bluetooth earbud play/pause.** A small Android `MediaSession` bridge
  (`voicecompanion/java/classes.dex`) receives AVRCP play/pause; an input-queue
  hook covers HID and injected media keys. The session is closed when nothing
  is playing, so music apps keep the button.
- **Keep the screen awake.** While read-aloud is playing on Android, the plugin
  holds `FLAG_KEEP_SCREEN_ON` on KOReader's own window and clears it on pause,
  stop, close or exit. This works in FreeKiosk's multi-app mode.

### Documentation and tests

- README and `configuration.sample.lua` document the new settings.
- `docs/device-runbook.md` records the BOOX Go 6 checks for speed, citations,
  grouping, Bluetooth buttons and keep-screen-on.
- New specs cover citation handling, grouping, media keys/session, keep-screen
  and playback speed.
- `tools/crengine_check` checks sentence splitting, groups and highlight/text
  equality against real books.
