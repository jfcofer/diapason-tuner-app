# 0041 — One analysis thread looks every millisecond, hears only what the microphone delivered, and runs the lock

**Status:** Accepted · 2026-12-24 · in part superseded by [0043](0043-post-readings-as-they-come.md)

## Context

`adr/0040` left an `Analyzer` that nobody pumps, and named what had to be settled first: the thread's life, how late it may
be, an input underrun, the owner of `dsp::lock`, and a phone whose native rate the chain does not support.

- **The callback may wake nothing** (`AGENTS.md` §6), so the thread has to look. Mid's ledger had 1.5 ms to spare
  (`AUDIO_ENGINE.md` §1).
- **`adr/0040` called an input underrun a gap.** It is not one. AAudio's non-blocking read returns what there is and keeps the
  rest: the late frames come first in the next read (AOSP, `AudioStreamInternalCapture`, `AudioStreamRecord`). What was wrong
  was the silence that `audio_io` pads the block with, which the chain heard as sound.
- **Dart sees 60 of the 400 frames a second,** and the lock needs every one of them.

## Decision

- **One thread for the session's life,** in `session/src/analysis.rs`. Each stream opened with the microphone sends it a fresh
  `Analyzer` over `mpsc`. It lets go of one whose stream has closed, and then sleeps until the next. An output-only stream has
  no analyzer and costs nothing.
- **It looks every 1 ms while a stream has the microphone** (`dsp::range::WAKE_SECONDS`, a line of the ledger).
- **The session thread publishes,** not this one. Snapshots stay at 33 ms. Readings go out every 16.7 ms while the microphone is
  open, only when `end` has moved, and through the open stream's `Engine`, so none can follow a stop.
- **An `epoch` rises with every open.** Neither `end` nor the phases compare across epochs.
- **`CallbackInfo::input_frames` says how much of a block is real.** The tap and the meter take only that, and a block's
  `position` in what was delivered decides whether samples were lost. A held note reads the same, bit for bit, as if the
  microphone had been on time. A microphone that delivers nothing for 110 ms ends the reading.
- **The analyzer runs the lock,** against `dsp::note::nearest` under a reference A4. It resets on a new pitch class, a silence or a
  gap, and it is timed by the samples heard. `TunerSettings` reach it latest-wins and are part of the replayed state (`adr/0022`).
- **At a native rate the chain does not support, the session reopens at exactly 48 kHz,** resampled by the platform (owner,
  2026-12-24). Only with the microphone, and only there. If that is refused, the stream keeps its rate and
  `EngineSnapshot::analysing` is false.

## Consequences

- Every range's total grows by 1 ms and stays within its budget. Mid has 0.5 ms left at 48 kHz and 0.1 ms at 44.1 kHz.
- **The millisecond is what the thread asks for.** On the Redmi it gets one every 1.19 ms, and 2.6 ms at worst, for 2.4 % of a
  core as the phone reports it. That comes on top of `adr/0039`'s figures.
- **CPU budgets are shares of a core at its full speed** (owner, 2026-12-24). While a note rings the thread takes 28 to 31 % of a
  core as reported, mostly at 500 of 2000 MHz: about 11 %, over the 8 % target and under the 15 % fail line.
  A weak low E, the dearest case in the bench (12.2 %), has not been run through the thread: `T-031` has a real string.
- **Audio lost before the callback reads it stays invisible.** AOSP's `AudioStreamRecord` reports 0 overruns whatever happened,
  and it is the path the Redmi uses. The needle would bend for one window.
- The 48 kHz request has only been run on a phone that is natively 48 kHz, asking for 44.1.
- The lock knows equal temperament only, until `T-003h` widens `dsp::note`.

## Options rejected

- **Looking a quarter of a burst apart** (`T-029`'s plan): 5 ms on the Redmi, over Mid's budget.
- **Resting for most of a burst after taking one:** built first, for fewer wakes. The Redmi's mixer moves 1024
  frames a cycle against a 960-frame burst and cuts them in two at a point that slides. Callbacks come 0 to 6 ms apart and then
  15 to 21 ms, so the second piece could wait 10 ms. A rule that fits this would fit one phone.
- **Looking every 2 ms:** half the cost, and Mid's worst case passes its target by 0.5 ms.
- **Waking the thread from the callback:** a futex or an `eventfd` is a syscall on the audio thread.
- **A gap after an underrun:** it blanks a held note's needle for a window, over sound that was never lost.
- **The lock in Dart:** it would judge 250 ms on 15 readings, and miss a frame out of tolerance between two of them.
- **Asking for 48 kHz everywhere:** the usual way to lose the fast path (`PLATFORM_AUDIO.md` §2).
- **Telling such a phone it has no tuner:** the app's main feature gone, to save some latency.
