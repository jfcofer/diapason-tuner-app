# 2026-12-24 — t-029-the-phone-hears

**Agent:** Claude Code (Opus 5.6)  **Task:** T-029, T-030  **Milestone:** M3

## Done
- `T-029`: the analysis thread. On the Redmi, the phone's own A4 goes from its speaker through the air to a locked reading at
  440.0 Hz, 15 times out of 15, and a minute of listening drops no block (`adr/0041`).
- `T-030`, host half: readings on their own stream to Dart, and three more rules in the engine contract (`adr/0042`).
- `just test-android-device` runs the whole session on the real microphone. It installs nothing, so nobody has to tap.
- The CPU budget says which clock it means: a core at full speed (owner).

## Tried and abandoned
- **Resting three quarters of a burst after taking blocks.** It looked right on paper and in the tests. The conformance run printed
  499 callbacks in 5 s where a 20 ms burst gives 250, and timing them showed pairs 0 to 6 ms apart, then 15 to 21 ms. The
  second of a pair would have waited 10 ms. Now it looks every millisecond.
- **A gap after an input underrun,** as `adr/0040` and the task asked. AAudio loses nothing on a short read, so skipping the padding
  gives back the exact signal, and a gap would have blanked the needle.

## Surprises
- **CPU as a phone reports it depends on its clock.** The analysis thread read 30 % of a core against the bench's 9.6 %, because the
  governor keeps a core this idle at 500 of 2000 MHz. A bench never shows it, since it keeps the core busy.
- **`StreamHandle`'s input overruns are always 0 on the shared path:** AOSP's `AudioStreamRecord` returns a constant.
- **A green Dependabot PR would have moved `test_api` past the pinned Flutter again** (`T-038`).
- HyperOS refuses an install silently while the phone is locked.

## Left for next session
- The two runs in `T-030` that install an app. Then `T-031`, which needs the owner, the Redmi and a guitar.
- **Not covered:** the tuner on a real string through the thread; the 48 kHz request on a phone that needs it; the bridge's cost.
