# Media session bridge

Android delivers Bluetooth AVRCP play/pause keys to the app that owns the
active media session; those keys never enter the input queue that
`media_keys.lua` hooks. This directory holds the small Java class that owns a
session while read-aloud is running.

- `vc/MediaBridge.java` – the source (public framework APIs only).
- `classes.dex` – the built class, loaded by
  `voicecompanion/features/media_session.lua` through `DexClassLoader` on
  Android. The Lua side polls a file the callback appends to.
- `build.ps1` – rebuilds `classes.dex` with a JDK, `android.jar` (API 30) and
  `r8.jar` (`d8`). The dex is committed because KOReader cannot run a Java
  compiler on the device.
