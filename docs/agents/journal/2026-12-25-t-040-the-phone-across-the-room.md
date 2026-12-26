# 2026-12-25 — t-040-the-phone-across-the-room

**Agent:** Claude Code (Opus 5.6)  **Task:** T-040  **Milestone:** M3

## Done
- Every device recipe works with the phone on Wi-Fi, and one script picks the device (`tools/android-device.sh`).
- `just phone`: how it is attached and charged, pairing, and the notes it heard, also out of reach.
- Measured what the app costs with nothing to hear: about 6 % of a core, on screen or not (`T-041`).
- `docs-check` reads what agents are told. `T-041` holds what the session runs with no stream open.

## Tried and abandoned
- **Killing `just run` while Gradle packages:** it left a broken APK that Gradle then took as up to date (`INSTALL_PARSE_FAILED_NOT_APK`).
  Deleting the APK and `intermediates/incremental/packageDevProfile` cured it.
- **`tr` in the live log's pipe,** to strip carriage returns: it buffers, so notes would come in bursts. Bash strips them.

## Surprises
- **The room, not only the hum, keeps the gate open** (`T-039`). A model of the gate over the owner's `silence` take: once the room is
  at about −55 dBFS and something has opened the gate, it never closes, even told that nothing has a pitch. The floor is the
  *quietest* 10 ms block, and *any* loud one restarts the hold. The tests' white noise has no such spread.
- **The app's pages take go_router's fallback,** because go_router 18 looks for `material_ui`'s `MaterialApp` and the app has the
  SDK's. `T-038` moves the app.
- **Flutter 3.50 refuses Kotlin under 2.4.10,** and deprecates the import of its own Material: both settle what `T-038` had open.

## Left for next session
- `T-038`, then `T-039`, whose plan the owner approved today: note tails up to 0.9 s shorter are fine.
