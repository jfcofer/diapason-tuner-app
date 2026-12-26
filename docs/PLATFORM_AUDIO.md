# Platform audio and OS integration

This document owns everything **outside** the algorithm: how the stream is opened on each OS, what
the store requires in 2026, and the platform behaviours that break naive audio apps. Algorithms are
in `AUDIO_ENGINE.md`.

**1.0 is Android only (`adr/0035`).** The iOS material here is kept as the post-1.0 starting point.

## 1. The backend trait

`rust/crates/audio_io` exposes one trait and four implementations. The engine knows nothing else.

```rust
pub trait AudioBackend {
    fn name(&self) -> &'static str;                  // for the diagnostics overlay
    fn open(&mut self, cfg: StreamConfig, cb: Box<dyn AudioCallback>) -> Result<StreamHandle>;
    fn actual_config(&self) -> Option<StreamConfig>; // device may not honour the request
    fn timestamp(&self) -> Option<StreamTimestamp>;  // frame index ↔ host clock
    fn close(&mut self) -> Result<()>;               // idempotent; drops the callback
}

pub trait AudioCallback: Send + 'static {            // runs on the RT thread: AGENTS.md §6
    fn process(&mut self, input: &[f32], output: &mut [f32], info: &CallbackInfo);
}
```

Buffers are interleaved `f32`, and block sizes vary up to `max_block_frames`.

- The device's granted sample rate is used as it is (§2), unless `StreamConfig::exact_rate` insists on
  one. `CallbackInfo` carries it, and the engine retunes to it without allocating.
- A block the microphone filled only in part is padded with silence, and `CallbackInfo::input_frames`
  says how much of it is real. What is missing is late, not lost (`adr/0041`).
- Channel counts must be honoured, or `open` fails.
- The stream clock starts at frame 0 and advances by exactly the frames delivered.
- Each block's host time is strictly later than the last one's.
- `StreamHandle` is a lock-free view of the stream's counters (callbacks, frames, largest block)
  that never blocks either side. Every backend must pass the conformance suite in `audio_io/src/conformance.rs`. The rustdoc
on these types is the full contract.

| Impl | Platform | Notes |
|---|---|---|
| `AAudioBackend` | Android | AAudio through raw `ndk-sys` (`adr/0020`); the only production Android path |
| `CoreAudioBackend` | iOS/iPadOS | AURemoteIO Audio Unit; the only production iOS path |
| `CpalBackend` | macOS/Windows/Linux | Desktop dev loop only — never shipped |
| `OfflineBackend` | any | Deterministic, faster-than-real-time; all tests |

Duplex (simultaneous in and out) is required: the tuner may run while the metronome plays. Open one
duplex stream rather than two, so both share a clock.

## 2. Android

**Stream configuration** — AAudio with the low-latency performance mode, exclusive sharing (AAudio
falls back to shared by itself), `USAGE_MEDIA`, float samples, mono in / stereo out. Duplex is two
streams on one clock: the output callback reads the input stream without blocking (`adr/0020`).

*Use* the device's native values rather than forcing 48 kHz/256. The output leaves the rate
unspecified, so AAudio picks the native one, and the input asks for whatever the output was granted.
Requesting a rate or buffer the device does not want is the most common cause of the fast path
silently not being granted. The one exception is a native rate the tuner cannot analyse (neither
44.1 nor 48 kHz): there, and only with the microphone, the session asks for 48 kHz (`adr/0041`). The
buffer starts at two bursts and grows one burst at a time, up to its capacity, whenever the output
underruns. Input overruns cannot be trusted: AOSP's shared path reports 0 whatever happened. Only
the first callback discards microphone input, draining what queued up before the speaker started;
shedding later was measured and rejected (`adr/0025`). Read back what was granted:
`AAudioBackend::granted_paths` reports whether low latency and exclusive mode were actually given.

**Input preset matters more than anything else for tuner accuracy.** Android's default input applies
AGC, noise suppression and a voice-band filter, all of which destroy pitch content. Request
`InputPreset::Unprocessed` when `PackageManager` reports
`FEATURE_AUDIO_LOW_LATENCY` + the device advertises
`AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED`; otherwise fall back to
`InputPreset::VoiceRecognition`, which at least disables AGC on most devices. Never
`VoiceCommunication`. Record the chosen preset in the snapshot so a support report can tell us
which path a device took. The facts come from `core_platform`'s Pigeon channel, and the rule is
`diapason_session::choose_input_preset`, in Rust (`adr/0024`). The snapshot carries the preset
requested and the preset obtained.

**Test low strings on a phone, not only on recordings.** Android's guidance asks `VoiceRecognition` for a flat
response only from 100 Hz to 4 kHz, so low E is not covered. On the Redmi, 30 cm from one guitar, low E's fundamental
measured 12.8–17.0 dB under its second partial, and it can read an octave up (`T-026`, `T-035`). The cause is open:
A2, inside that band, was further from the library recordings still.

**Permissions** — `RECORD_AUDIO` at runtime, requested only when the user first opens the tuner,
with a pre-permission explanation screen. The metronome must work fully with the permission denied.
Dart tells the session the permission (`set_microphone_access`), because AAudio refuses an input
opened without it with a generic `-896`. A denied microphone is never opened, and the input fault
is `PermissionDenied` (`adr/0024`).

**Foreground service** — required for the metronome to keep playing when the app is backgrounded:
`android:foregroundServiceType="mediaPlayback"`, a `MediaSession` with transport controls, and
`POST_NOTIFICATIONS` on API 33+. The tuner does **not** run in the background; the mic is released
the moment the app is not foreground, and the UI says so.

**2026 platform requirements (verify before every release):**
- `targetSdk = 36` (Android 16). Google Play requires API 36 for new apps and updates from
  **31 August 2026**; extensions run to 1 November 2026. `minSdk = 28`, the first API with AAudio
  input presets (`adr/0019`).
- **16 KB memory page support is mandatory** for apps with native libraries on recent devices. We
  pin **NDK r28+** (`tools/versions.env`), which aligns `arm64-v8a` and `x86_64` to 16 KB *by
  default* — the old `-Wl,-z,max-page-size=16384` flag is only load-bearing on r27 and below.
  Verified empirically under both FRB backends during `T-001a` (`LOAD align 0x4000`). Still inspect
  the shipped `.so` in CI rather than trusting the NDK version: a silent regression here is a crash
  on affected devices, not a warning.
- Edge-to-edge is enforced; handle insets explicitly.
- Predictive back must be supported and tested.
- `just check-android-release` checks 16 KB alignment, target and min SDK (APK), and that the
  engine links AAudio and no C++ runtime, within its per-ABI size budget. Edge-to-edge and the
  AAB's manifest are not checked yet (`T-004`).

**Device disconnect** — AAudio's error callback fires on either stream, or the input's read fails,
and `AAudioBackend` sets `StreamHandle::disconnected`. Nothing is rebuilt on the audio thread or
the error thread: the `session` crate's supervisor sees the flag on its own thread, closes, reopens
with backoff (50 ms doubling to 2 s, giving up after 10 s), replays the desired state, and counts
the rebuild in the snapshot's `rebuilds` so the UI can show a brief, non-alarming indicator
(`adr/0022`).

## 3. iOS / iPadOS

**AVAudioSession** is configured from Swift (the Rust side does not own the session):

- Category `.playAndRecord`, options `[.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers]`.
  `.mixWithOthers` is deliberate: a player practising along with a backing track should not have it
  killed by opening a tuner.
- **Mode `.measurement` while the tuner is active.** This bypasses the system's input processing
  (AGC, EQ) the same way `Unprocessed` does on Android, and is the single biggest accuracy lever on
  iOS. Switch back to `.default` when only the metronome runs, because `.measurement` also reduces
  output gain noticeably.
- `setPreferredSampleRate(48000)`, `setPreferredIOBufferDuration(0.005)`. Read back what you got.
- `UIBackgroundModes: [audio]` in `Info.plist` for background metronome.

**Interruptions and route changes** — subscribe to `AVAudioSession.interruptionNotification` and
`routeChangeNotification`. On `.began`, stop cleanly and remember transport state. On `.ended` with
`.shouldResume`, restart. On route change of reason `.oldDeviceUnavailable` (headphones unplugged),
pause the metronome, matching platform convention. Also handle `mediaServicesWereResetNotification`
by tearing down and rebuilding the entire engine — rare, but it is the one case where holding stale
handles hard-crashes.

**Info.plist / privacy**
- `NSMicrophoneUsageDescription`, written for a human: what it is used for and that audio never
  leaves the device. Localised (en + es).
- **`PrivacyInfo.xcprivacy` is required.** Declare `NSPrivacyTracking = false`, no tracking domains,
  no collected data types, and required-reason API declarations for anything used
  (`UserDefaults` → `CA92.1`, file timestamps → `C617.1` if applicable). Third-party SDKs must ship
  their own manifests; this is a reason to have almost none.
- App Store data-safety answers: *no data collected*. Keep it that way; it is a differentiator worth
  more than any analytics dashboard.

**Deployment target** iOS 15.0. Tablet-class layouts on iPad; support multitasking, Stage Manager
sizes, and rotation.

## 4. Latency compensation

Both platforms report round-trip latency. Store it, expose it in Settings as a calibration slider
(default: measured value), and use it for the visual/haptic sync in `AUDIO_ENGINE.md` §6. Offer a
manual calibration flow (tap along to the click; the app computes your offset) — musicians with
Bluetooth headphones will need it, and Bluetooth latency is not reliably reported.

**Bluetooth** — warn once when the output route is Bluetooth while the metronome is active. A2DP
latency of 150–250 ms makes a metronome unusable for ensemble timing and users blame the app.

## 5. Lifecycle matrix

Every row has an ID, and the last column says how the Tuner behaviour is proven:
- `patrol: <device>, <OS>, <YYYY-MM-DD>`: a test in `apps/diapason/patrol_test/lifecycle_test.dart`
  whose name starts with the ID passed on that device that day. A name alone proves nothing: CI
  has no device.
- `manual: <device>, <OS>, <YYYY-MM-DD>`: checked by hand where patrol cannot drive the OS.
- `open: T-###`: the open task that owes it.
- `deferred: M#`: the later milestone that builds what it needs.

`docs-check` enforces the column, so the M1 exit criterion "every row" is a check, not a claim
(`T-002d`).

"Backgrounded" means the app is `hidden`, `paused` or `detached`. `inactive` is still in front of
the user: the permission dialog and the notification shade only make the app inactive, and the
tuner must not stop under its own prompt. "Leaves the screen" means an opaque screen covers it or
its shell branch goes offstage; a dialog, a menu or a bottom sheet over it does not.

| ID | Event | Tuner | Metronome | Tuner verified by |
|---|---|---|---|---|
| L1 | App backgrounded | Stop, release mic | Continue (FGS / background audio) | patrol: Redmi 23117RA68G, Android 16 (HyperOS), 2026-12-24 |
| L2 | App foregrounded | Listen again, unless paused in this run | Continue | patrol: Redmi 23117RA68G, Android 16 (HyperOS), 2026-12-24 |
| L3 | Phone call begins | Stop | Pause, remember | open: T-002d |
| L4 | Call ends | Resume if it was active | Resume if it was playing | open: T-002d |
| L5 | Headphones unplugged | Continue (route change) | Pause | manual: Redmi 23117RA68G, Android 16 (HyperOS), 2026-10-22 |
| L6 | Bluetooth connects mid-session | Rebuild stream, recalibrate latency | Rebuild, warn once | open: T-002f |
| L7 | Permission revoked in Settings | Stop, show recovery UI | Unaffected | manual: Redmi 23117RA68G, Android 16 (HyperOS), 2026-10-22 |
| L8 | Screen locked | Stop | Continue, show lock-screen controls | manual: Redmi 23117RA68G, Android 16 (HyperOS), 2026-12-24 |
| L9 | Low-power mode | Reduce update rate to 20 Hz | Unaffected | deferred: M3 |
| L10 | Another app takes exclusive audio | Stop with a clear message | Pause | open: T-002d |
| L11 | User leaves the screen | Stop; returning listens again, unless paused in this run (`adr/0036`) | Decided in M4 | patrol: Redmi 23117RA68G, Android 16 (HyperOS), 2026-12-24 |

## 6. Battery and thermals

The tuner is the expensive mode. Reduce its readings from 120 a second (`adr/0043`) to 20 under
low-power mode, where the latency ledger's reading line no longer holds; stop analysis entirely
(keeping the stream open) after 60 s of silence below the gate (`T-041`); and drop the strobe animation to
30 fps when the device reports thermal pressure.

**The screen** stays on while the tuner listens, and may sleep once 60 s of the audio clock have passed
without a note: noise is not one. It is a flag on the app's own window (`KeepAwake`), so leaving the app or
crashing releases it. Once the screen sleeps the app is in the background, and L1 closes the microphone.
