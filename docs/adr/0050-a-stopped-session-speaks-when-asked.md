# 0050 — A session with no stream sleeps, and speaks once when asked

**Status:** Accepted · 2026-12-27

## Context

`adr/0022`'s driver woke every 33 ms for the app's whole life and sent Dart a snapshot each time, with or without a stream. Paused, on
screen, that cost 4.5 % of a core on the Redmi to say "stopped" thirty times a second (`T-041`). The metronome (M4) will build on the
same thread. `PLATFORM_AUDIO.md` §6 also promised to stop the analysis after 60 s of silence, which no task had built.

The owner approved the first half's plan on 2026-12-25: publish what changed, then sleep until the next request.

## Decision

- **While a stream runs or is being reopened, nothing changes:** a tick and a snapshot every 33 ms.
- **Stopped or failed, the session thread waits for a request without a timeout.** `Supervisor::tick` does nothing in either state, so
  nothing is missed. Each request is followed by one snapshot, or several that come within 33 ms by one that has them all.
- **The Dart side remembers.** A new listener gets the latest snapshot at once, then every new one, with none lost in between: `Latest`, which
  the real engine and the fake share. Without it, a tuner reopened on a stopped session would wait for a snapshot that never comes.
- **To prove that nothing follows a stop, ask.** `verifyEngineContract` and the lifecycle tests used to count the repeats. They now repeat the
  permission, or stop a tone that is not playing, and look at the answer.
- **The analysis is not stopped after 60 s of silence.** With the gate closed it takes 6 to 8 % of a core, and by then the string lies still and
  draws nothing. At that same moment the screen may sleep, and with it the microphone closes (L1): what is left to save is the time until
  the phone's own timeout.

## Consequences

- Paused: from 4.5 % of a core and about 100 wakes a second to none. In the background: from 1.9 % to none, before Android freezes the app.
- A count of snapshots measures time only while a stream runs. `TunerSignal` uses one so, to notice a microphone that has stalled.
- What a command did is known within 33 ms, as before.

## Options rejected

- **A slower tick while stopped:** less waste is still waste, and there is nothing for it to find.
- **Cancelling Dart's subscription while paused:** the same cost in Rust, and a second owner of what `stop` already says.
- **Sending only what differs, streams included:** the input level differs every time, so it would save nothing while one runs.
- **Stopping the analysis on a closed gate:** its filters would start cold at the very pluck that somebody waited to play, and one more state
  would have to be right, for a few percent of a core.
