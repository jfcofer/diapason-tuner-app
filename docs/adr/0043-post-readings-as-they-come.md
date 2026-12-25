# 0043 — A reading leaves the analysis thread as soon as it is there, at most 120 a second

**Status:** Accepted · 2026-12-24

## Context

`adr/0041` had the session thread publish readings on a 16.7 ms grid, the 60 Hz the owner chose in `adr/0028`. A reading could wait
a whole period for no reason but the grid. Once `adr/0042` had measured the bridge to Dart (0.8 ms), Mid's worst case was
110.3 ms, and 110.7 at 44.1 kHz, over its 110 ms target. The owner kept the target (2026-12-24).

## Decision

- **The analysis thread posts.** A reading goes at once, unless one has gone in the last 1/120 s. Then the newest there is goes when
  that time is up (`dsp::range::READING_SECONDS`, a line of the ledger). The owner approved the rate on 2026-12-24.
- **`Analyzer::pump` returns the reading.** `Engine::reading` and its triple buffer are gone: nobody on the control side reads one.
- **None follows a stop.** The subscriber and the open stream's epoch sit under one mutex. The session thread changes the epoch
  before it publishes a snapshot of the change, and the analysis thread posts only under the current one. The audio thread never
  touches the mutex.
- **A reading carries the callback it came in:** its clock pair, and when the platform made it (`CallbackInfo::called_ns`, a time
  `audio_io` was already taking). That is where its way to the screen is counted from.
- **The bridge is a line of the ledger** (`dsp::range::BRIDGE_SECONDS`), so the test that holds every range to its budget covers it.

## Consequences

- Worst cases at 48 kHz go from 187.0, 109.5 and 81.2 ms without the bridge to 179.5, 102.0 and 73.7 ms with it. An A2 → low B at
  44.1 kHz, 2.9 ms over its target before, is 4.6 ms under.
- **More readings cross:** 70 to 73 a second on the Redmi, from 55 to 57. Its callbacks come in uneven pairs, so it never reaches 120.
  The session thread falls from 0.5–0.8 % of a core to 0.3 %, as the phone reports it. Dart's share is @@DART@@
- The session thread can wait for one post to finish when it opens or closes a stream. A post adds an event to Dart's port.
- The strobe (`T-032`) gets data closer to when it was heard, at uneven intervals. It has to go by `end`, never by arrival.

## Options rejected

- **A faster grid on the session thread.** It still waits for the grid, and wakes a second thread for every reading.
- **Every reading at once, with no limit.** A device with 2 ms bursts would send 400 a second, and no screen shows them.
- **An atomic epoch instead of the mutex.** A stop between the check and the post would let one reading through.
- **Moving the target.** The owner ruled it out.
