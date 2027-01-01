# Audio engine

This document owns the **algorithms and real-time contracts** inside `rust/crates/{dsp,engine}`:
how pitch is detected, how beats are scheduled, and the numbers any implementation must hit.
Platform I/O configuration is in `PLATFORM_AUDIO.md`.

## 1. Performance budgets

These are acceptance criteria, not aspirations. `just bench` asserts the DSP ones; the end-to-end
ones are measured on the reference devices in `TESTING.md` §7.

| Budget | Target | Fails at |
|---|---|---|
| Perceived tuner latency (string plucked → needle moves), f₀ ≥ 160 Hz | ≤ 85 ms | > 120 ms |
| Same, 80–160 Hz | ≤ 110 ms | > 150 ms |
| Same, bass low B (≈ 31 Hz) | ≤ 190 ms | > 260 ms |
| Pitch accuracy, synthetic steady tone 30–1400 Hz | ±0.5 cent | ±1 cent |
| Pitch accuracy, recorded acoustic guitar fixtures | ±2 cents | ±4 cents |
| Display stability, held note | ≤ 1 cent peak-to-peak wobble | visible flutter |
| Lock on a plucked string at its own pitch, share of the time shown (`adr/0049`) | ≥ 80 % over the recordings | any under 50 % |
| Metronome inter-onset jitter | 0 samples (exact) | any drift over 30 min |
| Analysis frame cost (4096-pt NSDF) | ≤ 1.5 ms on a 2021 mid-range phone | > 4 ms |
| CPU while tuning, as a share of one core at its full speed | ≤ 8 % | > 15 % |
| Audio callback worst case | ≤ 15 % of one burst's period (`adr/0025`) | > 40 % |
| Added binary size per ABI | ≤ 2.5 MB | > 4 MB |

**Measured on the Redmi** (`T-036`, `just bench-android`, `dsp/benches/baseline-redmi.json`): on its
slowest core, frame cost is within its target. **CPU is over its target and under its fail line:**
9.6 % on a single note, 9.1 % with two strings ringing and 12.2 % on a weak low E, before everything
above `dsp`. The owner accepted that miss (`adr/0039`). **The share is of a core at its full speed**
(owner, 2026-12-24), as `just bench-android` measures it. A phone slows its cores down for a load
this light, so what it reports is higher: the analysis thread takes 28 to 31 % of a core at mostly
500 of its 2000 MHz while a note rings, which is about 11 % at full speed, and 9 % as reported in a
quiet room (`T-029`, `just test-android-device --release`). `Front`, the tuner's share of the
callback, is 0.13 %.

**Latency ledger.** Plucked string to moving needle, worst case, stage by stage, in ms at 48 kHz
(44.1 kHz is within 0.4 ms). The constants live in `diapason_dsp::range` (`adr/0028`). Two tests
bind this table:
- `range::tests`, `the_ledger_table_in_audio_engine_section_1_matches_the_code`, reads this file,
  parses every row of the table and the budget rows above, and compares them with the code, so
  a change on either side fails until the other matches;
- `tests/chain.rs`, `onset_latency_is_within_the_ledger`, measures each range's chain line at both
  rates: silence, then a tone, to the first estimate within ±5 ¢ that stays, on the audio clock;
  and the needle (`frequency_display`, §3) within the chain line plus the smoothing line.

| Stage | Low (from 30 Hz) | Mid (from 75 Hz) | High (from 160 Hz) |
|---|---|---|---|
| Input I/O, provisional until `T-002f` (one 960-frame burst) | 20 | 20 | 20 |
| Analysis thread: how often it looks for input (`adr/0041`) | 1 | 1 | 1 |
| Filter group delay (129 or 29 samples) | 2.7 | 2.7 | 0.6 |
| Window fill (three periods of the floor) | 100 | 40 | 18.75 |
| Settling (the DC block's transient; High needs none, measured) | 15 | 5 | 0 |
| One hop, waiting for the next frame | 5 | 2.5 | 2.5 |
| **Chain line, asserted** (measured worst, both rates) | **122.7** (117.1) | **50.2** (49.1) | **21.9** (21.7) |
| Smoothing: two hops, the median of five (§3, `adr/0032`) | 10 | 5 | 5 |
| Reading interval: the least between two posted (`adr/0043`) | 8.3 | 8.3 | 8.3 |
| Bridge to Dart (`adr/0042`, measured) | 0.8 | 0.8 | 0.8 |
| One display frame (60 Hz) | 16.7 | 16.7 | 16.7 |
| **Total** (budget) | **179.5** (190) | **102.0** (110) | **73.7** (85) |

**Measured on the Redmi, on a real guitar** (`T-031`, 2026-12-24, profile build, the dev flavour's `StageLog`; six open strings, 1.6
to 2.9 s each). From the callback that delivered a reading's newest sample to the end of the frame that showed it, median / 99th percentile / worst:

| Stage | Ledger | Measured (ms) |
|---|---|---|
| Callback to Dart: the look, the analysis itself, the reading interval, the bridge | 10.1 | 3.9–6.0 / 10.0–12.7 / 11.1–15.3 |
| Dart to the frame on screen | 16.7 | 10.1–11.7 / 17.2–20.4 / 18.4–21.4 |

- **The ledger is short by up to 5 ms here at the 99th percentile:** it has no line for the analysis's own time, and a frame takes longer
  than one vsync. With the measured 99th percentiles in place of those lines, High comes to 78 ms and Mid to 107 ms, both within
  their targets. Low was not played.
- **On the real screen** (`T-033a`, 2026-12-25, the panel at 120 Hz) the second row is 8.8–9.6 / 14.0–15.2 / 15.2–17.0 ms, on five notes.
- **The chain, on real plucks** (`T-031`, 2026-12-25): the owner's takes through the Redmi's microphone, replayed on the host, 20 plucks. The
  pluck is where the level rises 12 dB, to 5 ms. The needle first shows the right letter after 20 to 48 ms: low E 25–40, A2 25, D3 20, G3 22,
  B3 48, E4 25. It can blank for a frame or a few after that, in the first 0.1 s. A low E's octave is known after 145 to 250 ms, where it is.
- **With the input's 20 ms and the 99th percentiles above** that is at most 93 ms for low E, within its 110. B3 comes to 101 ms: over its
  target of 85, under its fail line of 120, on one pluck.
- **Not measured on the phone:** the input's own latency (`T-002f`).

The latency budgets were moved on 2026-10-23, by the owner's decision (`adr/0028`). The first
ledger, with 30 Hz snapshots, showed I/O, snapshot and display alone summing to 70 ms, more than
the old 60 ms target before any analysis. Readings now leave the analysis thread as soon as they are
there, at most 120 a second (`adr/0043`). Under low-power mode the tuner trades latency for battery,
and the reading line of this ledger does not apply.

**The ledger measures from silence; a note that follows another is gated on its own**
(`tests/chain.rs`, `a_downward_change_meets_the_fail_lines_and_never_shows_a_wrong_octave`,
`adr/0029`). Moving *down* a range is the costly case: the range playing cannot see the new note's
fundamental and reads a partial, until a range below, analysed alongside, moves the chain (§2). Two
times are measured on the needle (`frequency_display`, §3) from the new note's onset, each to the
first frame from which every frame holds:
- **the needle moves:** the right pitch class within ±5 ¢. A frame flagged `ambiguous octave`
  counts (owner, 2026-10-23), because an octave error keeps the letter and the cents;
- **the octave is known:** the right note within ±5 ¢, not flagged.

A total adds the target range's ledger lines after the smoothing (46.8 ms: I/O, the analysis
thread, the reading interval, the bridge, display), since the needle's time includes it. The new notes have a weak fundamental (`synth::WEAK_FUNDAMENTAL`, `WEAK_LOW_B`). In
every case below, no frame shows a wrong note once judged by the leap rule (§2).

| Downward change, 48 / 44.1 kHz | Needle (ms) | Total (ms) | Octave known (ms) | Target / fails at |
|---|---|---|---|---|
| E4 → low E, E4 stopped | 65 / 63.8 | 111.8 / 110.6 | 170 / 170.5 | 110 / 150 |
| E4 → low E, after a 0.1 s gap | 42.5 / 42.5 | 89.3 / 89.4 | 145 / 149.2 | 110 / 150 |
| E4 → low E, E4 rings 12 dB under (τ 0.6–3 s) | 60 / 61.3 | 106.8 / 108.1 | 165 / 165.4 | 110 / 150 |
| A2 → bass E, A2 stopped | 125 / 128.6 | 171.8 / 175.4 | as the needle | 190 / 260 |
| A2 → bass E, after a 0.1 s gap | 95 / 98.4 | 141.8 / 145.2 | as the needle | 190 / 260 |
| A2 → bass E, A2 rings 12 dB under (τ 0.6–3 s) | 110 / 113.6 | 156.8 / 160.4 | as the needle | 190 / 260 |
| A2 → low B, A2 stopped | 125 / 123.6 | 171.8 / 170.4 | as the needle | 190 / 260 |
| A2 → low B, A2 rings 12 dB under, τ 1.5 s | 110 / 138.5 | 156.8 / 185.4 | as the needle | 190 / 260 |

Every change gated here meets its fail line, on the estimate and on the needle alike for wrong
frames. Low's estimate under a string ringing 12 dB down wanders past ±5 ¢ in single frames, by up
to 6.1 ¢ under a bass E and 8 ¢ under a low B, for as long as that string lasts: a three-period
window's limit. On the estimate, that kept the needle's time at 330 / 402.9 ms (A2 → bass E, τ 3 s)
and 585 / 358.0 ms (low B), past the fail line, until `T-003f`'s median of five removed those frames
(the owner's decision of 2026-10-23 gave it their 260 ms gate). One row, a low E after an E4 that
stopped, is 1.8 ms past its 110 ms target. On the stopped and gap rows the needle is the smoothing line (5 or
10 ms) behind the estimate, so their totals are `T-003c`'s; on the 12 dB-under rows it is faster
than the estimate was, which wandered and the median does not. A low E's octave is known only once Low, which can see
41.2 Hz, reads it (§2), so 105–110 ms after the needle. Under an E4 ringing 12 dB down, at 44.1 kHz,
the low E waits one hop for its fundamental to resolve, since it is a quarter of the E4 (§3, two
strings ringing, `adr/0033`): 61.3 ms, where it was 58.7.

**A gap shorter than the gate's 250 ms hold** is no silence to the selector: the gate stays open,
and its frames find no pitch. They are no misses (`Observation::Holding`, §2), so the chain stays
where the last note put it, as if that note had stopped. Counted as misses, they scanned it away
from the next note's range by chance of where the onset fell: an A2 after an A3 and 0.15 s took up
to 155 ms in all (fails at 150). Gated over 0.15 and 0.2 s gaps, each at four onset offsets, sine
and weak fundamental, both rates (`tests/chain.rs`,
`a_downward_change_after_a_gap_the_hold_spans_meets_the_fail_line`): A3 → A2 totals 71–89 ms,
A1 → low B 123–164 ms. The cost: a note whose range a lucky scan had reached during the gap now
waits for its own scan, which is what A2 → bass E after 0.1 s pays for in the table.

Two louder cases are recorded only. E4 ringing at the new note's level is a harmonic of it: the
needle moves in 115 / 114.6 ms, and the octave is known in 225 / 223.8 ms. A2 ringing over a bass
E is a chord. It shows `None`, ambiguity or the old note, never a third note: not the notes' common
period, and not a reading near the old one that is no single note (§3). Loud chords in general,
consonant intervals above all, are §3's rule for two strings ringing (`adr/0033`,
`tests/chain.rs`, `two_strings_ringing_show_no_third_note`).

## 2. Signal chain (tuner)

```
          ┌──────── chain::Front, audio callback ────────┐
input ──▶ │ DC block ──▶ gate                              │ ──▶ ring buffer: samples + gate state
          └───────────────▲──────────────────────────────┘                    │
                          └── "unpitched" (one flag back) ◀──┐                 ▼
          ┌──────── chain::Analysis, analysis thread ─────────┴───────────────────────────┐
          │ Low, Mid: decimate ×4 (anti-aliased)   High: band-limit at full rate          │
          │      ▼                                                                         │
          │ frames per range ──▶ NSDF via FFT ──▶ peak pick ──▶ parabolic interpolation    │
          │                                                     (common overlap, §3)       │
          │ octave guard (§3) ──▶ range selector (hysteresis, scan; verifier frames below) │
          └──────▼─────────────────────────────────────────────────────────────────────────┘
   estimate + octave flag ──▶ median(5) ──▶ one-euro filter ──▶ reading (up to 120 Hz)
```

**Pre-processing.** A one-pole high-pass at 20 Hz removes DC and handling rumble
(`dsp::filter::DcBlock`). An RMS gate (default −50 dBFS, adaptive to the noise floor measured over
the last 2 s) decides when nothing is being played — a tuner that hunts in silence feels broken. It opens
on one 10 ms block. The floor, and what an open gate must keep up, are the mean level over 100 ms: a
room's blocks spread over 11 dB, and judged one by one they hold the gate open for good (`adr/0046`).
Both run in the callback, as `dsp::chain::Front`. The gate's state crosses the ring buffer with
each block, of at most 256 samples; a full ring drops the newest and counts it, and the chain starts
again after the gap (`adr/0040`). A late microphone leaves no gap: the silence a short block is padded
with is skipped, and the late samples join (`adr/0041`). The gate never mutes the audio the detector sees; it decides only whether an estimate
is shown (`dsp::gate::NoiseGate`).

Its floor learns while the gate is closed. It must not learn while a note is held, or the note
would become the floor and close the gate. So it learns while open only when the analysis side
reports the open gate *unpitched*: no pitch shown for 2 s (`dsp::chain::UNPITCHED_SECONDS`). A pitch found
and withheld does not count, or noise, which gives one now and then, would never be unpitched (`adr/0046`).
That is how a room louder than −50 dBFS raises the gate (`PRODUCT_SPEC.md` §2). `engine::Analyzer`
sends that one flag back to the callback.

**Band-limiting and decimation.** Parabolic interpolation is biased by harmonics near the
*analysis* Nyquist (`T-003a`), so both paths keep their content below an eighth of their analysis
rate, through linear-phase Kaiser FIRs designed per rate (`dsp::range::RangeTable`). The Low and
Mid ranges analyse at a quarter of the input rate (12 kHz from 48 kHz, 11.025 kHz from 44.1 kHz),
which cuts their NSDF cost about 4×. High analyses at the full rate. The crossover is the Mid/High
boundary, 160 Hz, and it is a latency choice. In Mid's window the decimated path keeps a 2×
margin to at least 320 Hz (`T-003b`). Notes above 160 Hz still go to High, because its window is
18.75 ms, not Mid's 40 ms. High runs at full rate because the decimator's content stops at
1.5 kHz, and High goes to 1400 Hz. `dsp::chain::Analysis` runs both paths on every sample.

Range changes are hysteretic, to avoid oscillating at a boundary (`dsp::range::RangeSelector`).
The overlaps sit where they cannot cross a latency row of §1:
- Low holds up to 79.46 Hz, a semitone past Mid's floor and short of the 80 Hz row;
- Mid holds from 70.79 Hz up to 160 Hz exclusive;
- High holds down to 151 Hz.

So every f₀ ≥ 160 Hz is High, and every f₀ ≥ 80 Hz is out of Low. A pitch above the band moves
at once. A pitch below it moves only after it has held for a whole window of the current range.
A window spanning a note change finds the two notes' common period, which is lower than either,
and would otherwise drop the chain into a range showing it.

**Window sizing is adaptive**, because a fixed window either misses low strings or is needlessly
slow for high ones. A window holds three periods of its range's floor, and the hop is short,
because each hop is paid three times in latency (§1, `adr/0028`):

| Range | Floor | Analysis rate | Window @ 48 / 44.1 kHz | Hop | Update rate |
|---|---|---|---|---|---|
| Low (5-string bass B to its D string, 73.4 Hz) | 30 Hz | ÷ 4 | 1200 / 1103 (100 ms) | 5 ms | 200 Hz |
| Mid (guitar low E to D3, the bass's G) | 75 Hz | ÷ 4 | 480 / 441 (40 ms) | 2.5 ms | 400 Hz |
| High (guitar G3 and up, violin, uke) | 160 Hz | full | 900 / 827 (18.75 ms) | 2.5 ms | 400 Hz |

*Note.* The windows are short because a window that is only partly filled with a new note biases
the NSDF, so the first good estimate waits for the window to fill (§1's ledger). The selector
returns to the home range on silence. The instrument preset picks that range (M3), so the common
case (guitar E-standard, Mid) never pays the bass window. A note the home range cannot see (1.4 kHz
from Low is in the decimator's stopband) is found by scanning after a window and 50 ms of unclear
frames. The scan runs downward (High → Mid → Low → High), since a range that hears nothing is most
often above the note. Every range's history is kept full, so a switch costs one hop. Only frames
with the gate open by its level count: while it only holds over a gap (`GateState::Holding`)
nothing new is taken to be played, so there is nothing to scan for (§1, `T-003c`). A note started
under the close threshold during the hold waits for the hold to end before a scan finds it.

**Verifiers decide the octave a range cannot test** (`adr/0029`). A range cannot see below 1.5
periods of its floor, since `Mpm` searches lags up to half the window (`RangeTable::sees`): High is
blind below 106.9 Hz, Mid below 50.2 Hz (107.0 and 50.3 at 44.1 kHz). So a range cannot test the
octave below an estimate under twice that: High's below 213.8 Hz, Mid's from 56.6 to 100.4 Hz
(`RangeTable::tests_octave`; under 56.6 Hz the octave below is under `LOWEST_FUNDAMENTAL_HZ`,
28.32 Hz, and no note). A low E with a weak fundamental, heard by High, reads as its second
partial, which High holds. So each frame of a range below the selected one is analysed too, as a
**verifier**: Mid and Low under High, Low under Mid. An estimate whose range cannot test its octave
is flagged `ambiguous octave` until a verifier that sees the octave below reads the estimate itself
in a window that started after the note did (`RangeSelector::octave`), and is not itself in doubt (§3, half a period). A verifier's pitch below the
current band moves the chain to that pitch's range under six conditions:
- the current range's last clear pitch is 2, 3 or 4 times it, or there is none;
- at 3 or 4 times it, the current range cannot see it (`adr/0031`). A range that sees the longer
  period and still read one a third or a quarter of it found the shorter one about as periodic,
  which takes two sounds, not one string (a ukulele's G4 over its body and a sympathetic C4 reads
  G4/3 in Mid, `T-020`). At twice it, a string with weak odd partials does it, so k = 2 moves;
- the verifier window started after the last switch, pitch change or end of a held reading, since a
  window spanning a note change reads the notes' common period;
- two such frames of that verifier agree, or such frames have agreed for 250 ms (a bound on how
  long a wrong reading can hold a range, `REFERENCE_PATIENCE_SECONDS`);
- it is at least 28.32 Hz, and it is not the octave below a pitch the chain has just moved up to.
  That would be the lower string still ringing under the one just plucked, which stays ambiguous;
  the selected range reading it does not move the chain down either (`RangeSelector::observe`);
- it is no chord's common period: a third or a quarter of a note still ringing, with no fundamental
  of its own (§3, two strings ringing, `adr/0033`). A consonant interval is periodic there, so the
  hidden-fundamental test alone took A2 + D3 for a D1.

A verifier's reading must pass the same tests as an estimate (§3, after a note) before it verifies
an octave, or a chord's reading would. `Selection::Fixed` runs no verifier: a range locked by hand
leaves the octaves it cannot test ambiguous.

Two more rules keep guesses off the display, and §3's rules after a note more. No estimate below 28.32 Hz is shown: it is a chord's
common period (A2 over a bass E reads 27.5 Hz). An estimate whose octave its range cannot test is
taken only from clarity 0.75 (`octave::UNVERIFIED_CLARITY`). Such a reading is a partial of a
fundamental the range cannot see, and the other partials skew it: Mid's reading of a weak bass E at
clarity 0.6 is up to 32 ¢ off.

From silence, a low E is in Mid within 25 ms and its octave is known about 140 ms after the onset;
a G3 is known about 65 ms after (`tests/chain.rs`,
`an_octave_the_range_cannot_test_is_ambiguous_until_a_lower_range_reads_the_note`, which bounds
it by the verifier's span and two of its hops). In High this costs a Mid and a Low frame per hop
(0.77 % of a host core in all with the needle's smoothing, `chain/analysis`, re-measured in
`T-003f` on a busy host; the smoothing alone, `chain/smooth`, is 52 ns a frame). A no-gap leap sweep (sine, sawtooth, weak fundamental, pinch
harmonic) asserts that no judged frame shows a wrong note and that each leap switches at most
once.

## 3. Pitch detection: NSDF / McLeod (MPM)

`adr/0005-pitch-detection-algorithm.md` records why, in short: autocorrelation alone is
octave-error-prone; plain YIN is good but its cumulative-mean normalisation is less robust on the
strong-harmonic, inharmonic content of a plucked steel string; **MPM's normalised square difference
function gives a clarity measure that doubles as a confidence signal**, which the UI needs anyway
for the lock indicator. FFT-accelerated so cost is O(N log N), not O(N²).

Implementation contract:

1. Compute `r(τ)` (autocorrelation) via FFT: forward on zero-padded window, magnitude squared,
   inverse. Reuse preallocated plans and scratch buffers — one `FftPlanner` built at stream start.
2. Compute `m(τ)` (the cumulative squared-magnitude term) incrementally in O(N).
3. `n(τ) = 2r(τ) / m(τ)` — the NSDF, bounded in [−1, 1].
4. Pick key maxima: the highest maximum between each pair of positive zero crossings. Take the
   first key maximum exceeding `k · max(n)` with `k = 0.9` (configurable; lower = more sensitive,
   more octave errors).
5. Parabolic interpolation over the three points around the chosen maximum → sub-sample period →
   frequency. This is what buys sub-cent resolution from a coarse lag grid. The three points are
   `n̄`, recomputed over one common overlap counted from both ends of the frame
   (`pitch::Mpm::common_overlap`; the decision is `adr/0028`). The FFT NSDF `n` sums a different
   number of pairs at each lag, so its three samples come from three different sums. A
   sawtooth's reset at the window's edge tilts them, most when the window holds whole periods.
   On `tests/chain.rs`'s headline grid (24 points per octave plus every whole-period frequency
   ±0.3 Hz, 8 phases) the worst is −0.507 ¢ without the common overlap (75 Hz, 44.1 kHz, Mid)
   and 0.087 ¢ with it.
6. **Clarity** = the value of the parabola through `n̄` at its vertex (step 5); step 4 picks
   peaks on the FFT `n`. A vertex more than one lag from the chosen maximum is no peak, and the
   frame gives no estimate. Below 0.6 the estimate is discarded and the UI shows "listening"
   rather than a wrong note.

**Octave guard.** The most visible failure mode of any tuner (`dsp::octave`, `adr/0029`). Two
defences, which work as one, over the selected range's frames:
- **(b) Hysteresis.** A jump of more than 600 ¢ (`JUMP_CENTS`) from a *locked* estimate (accepted,
  within 50 ¢ of itself, for a window of frames) needs three consecutive frames agreeing within
  50 ¢ (`CONFIRM_FRAMES`). Until then the frame gives `None`, never the old note. From an estimate
  not yet locked, a jump is taken at once, so an onset settles at its own pace.
- **(a) The τ/2 and 2τ test.** While such a jump waits, `Mpm::peak_near` reads the NSDF's peaks at
  half and twice the chosen lag, refined like the period (step 5, O(1)). If one has *comparable*
  clarity, at least 0.9 of the chosen peak's (`COMPARABLE`, mirroring `k`), and it is the held note,
  the frame shows it, flagged `ambiguous octave`. The held note is the one consistent with the
  previous estimate; the frame alone cannot tell the octaves apart. While the pick keeps flipping
  between octaves, the held note stays flagged for a window.
- **Why a third frame wins even against a comparable peak.** Every periodic signal is also periodic
  at 2τ, so the octave below a note is as clear as the note: measured, at least 0.999 of it. A weak
  fundamental's second partial reads 0.55–0.65 of it (`pitch::tests`). Preferring the old octave
  without a bound would hold a leap from E2 to E3 on E2 for good.
- **Half a period** (`adr/0038`). A string whose odd partials hold under about 5 % of its energy passes step 4's 0.9
  at half its period, and reads an octave high in every range: a real low E through a phone. So a reading under 0.98 of
  the NSDF's peak at twice its period (`HALF_PERIOD`) is suspect, and the odd partials of the note below decide, in
  Low's window: its fundamental, or its third and fifth, and the reading is that note; the third alone, which a fifth's
  upper string also sounds, and the octave is ambiguous. A string left ringing an octave below sounds the same, so the
  rule stands aside once the guard has heard the upper one enter (`OctaveGuard::octave_above_entered`).
- **After a note, estimates must prove they are one note.** While a note shown with its octave
  known for a window may still sound, two strings sound together and read as neither, near one of
  them. An estimate that is barely clear (under 0.75) or an octave of that note must repeat at 2τ:
  its peak there at least 0.975 of its clarity (`REPEATS`); where the range cannot search 2τ (Mid at
  55 Hz), it stays `ambiguous octave` until a verifier reads it. An estimate of another note that
  its range cannot test needs clarity 0.85 (`AFTER_NOTE_CLARITY`), unless a lower range reads it
  too; an estimate its range can test needs nothing more. A frame failing a test is withheld, no
  miss. The locked note is forgotten once no range has read it for Low's window
  (`OctaveGuard::heard`), or when the gate closes. Measured on filled windows: correct readings
  repeat at ≥ 0.9895 and are ≥ 0.9 clear, the third notes of A2 over a bass E or a low B and of E4
  over low E (each ±30 ¢) repeat at ≤ 0.959 and are ≤ 0.833 clear. A melody over a bass (repeats
  0.72–0.82, clarity ≥ 0.775) is the held note. **Single notes win over chord rejection** (owner,
  2026-10-25): a bar on every new note after a locked one slowed notes after a gap and dropped
  noisy ones, so only blind estimates pay it (`T-003c`, review round 4).
- **The octave above a held note.** A string plucked an octave above one still ringing, in a range
  that sees both, reads as the lower one. Its τ/2 NSDF level (`Mpm::value_at`, a level and not a
  peak, which comes and goes where barely formed) rising by `RISE` (0.5) over its floor since the
  lock makes the held note ambiguous. And the note the estimate left by moving up an octave stays
  ambiguous until it has been read for a window without the upper one in between (G3 under G4,
  read by a range that sees both).
- **Two strings ringing** (`adr/0033`, `chain::Analysis`). A consonant interval is periodic at
  the notes' common period, which passes every test above. But it has no fundamental of its own,
  and a string does. A reading is suspect when the note locked before is still sounding (its
  partial in the reading range's window) and, as it locked (`OctaveGuard::anchor`), is 3/2, 3 or
  4 times the reading (`octave::COMMON_RATIOS`). A suspect is a string only if
  `pitch::partial_near` finds a peak within 50 ¢ of it, with at least `chain::FUNDAMENTAL_SHARE`
  of the frame. The peak is searched in the shortest recent tail of a window that resolves the
  fundamental from its octave (`chain::RESOLVED_BINS`; never below 40 Hz). A low E under the E4
  it is a quarter of has its fundamental. A2 + D3 has none at D1. A suspect that fails is
  withheld, moves no verifier, and keeps the old note heard. Until another note locks, every
  frame shown must be the held note or repeat at 2τ (`REPEATS`) in the first range that can
  search there: two strings also read as quasi-periods of neither. Three suspects in a row with a
  fundamental, or the old string stopping, release it.
- **Fifths up and strums** (`adr/0034`). A reading half the locked note
  (`octave::OCTAVE_COMMON_RATIO`) with no string there is a fifth only if its upper string rings
  at 3f, with at least `chain::FIFTH_UPPER_SHARE` of the locked string's power at 2f. It is then
  withheld and must repeat, but the needle holds nothing; otherwise the octave guard has it. With
  no note locked, a reading sounding neither its fundamental nor its octave (below 40 Hz: no
  octave, but 3f) is two strings struck together (`chain::Analysis::struck`): withheld, shown as
  nothing, while the selector moves as it did. While they ring, a whole multiple of the longest common
  period read of them is a note only if its own fundamental sounds (`adr/0053`): a real fourth's
  partials fade into an A1's. Fifths from silence (`T-023`) and ranges fixed by hand are
  left alone. Until the onset, past the filters, fills the tail, nothing is rejected
  (`Analysis::undecided`).
- **One partial is one string** (`adr/0052`). A harmonic is one partial, and the open string's rest lengthens
  the period step 4 picks. A partial at a multiple of the reading with `chain::LONE_SHARE` of the power is the
  reading instead, if Low's window has it at the same pitch and no string sounds under it, which that
  string's third partial tells. Such a frame needs no repeating at 2τ while a chord is latched.

Tests: `octave::tests` covers both cases of (b), the hysteresis holding and giving way, the
threshold at its edge and in absolute terms, and which estimates must repeat. `tests/chain.rs` holds the leap sweep to zero wrong
frames. The octave of notes a range cannot test is the range selector's (§2).

**Smoothing** (`dsp::smooth`, `adr/0032`). Two separate values leave the engine, and conflating
them is a design error:
- `frequency_raw` — unsmoothed, used for lock detection and the strobe phase (`chain::Frame`'s
  estimate).
- `frequency_display` — median-of-5 then a one-euro filter (`min_cutoff = 0.6` Hz, `beta = 0.02`
  Hz per ¢/s, `d_cutoff = 1` Hz), in cents, with the needle never more than 3 ¢ behind the median
  (`MAX_LAG_CENTS`) (`chain::Frame::display`). One-euro rather than a fixed low-pass because it
  gives a still needle at rest *and* a fast needle when the player turns the peg, which a single
  time constant cannot do. The bound is for an onset, which converges rather than steps: the
  median follows it two frames behind, and the filter alone would put the needle up to 19 ms past
  the ledger. With it, the needle is within ±5 ¢ once the median is within 2 ¢. §1's smoothing
  line holds worst case against worst case, as every line does, not run by run: an onset whose
  estimate settles early may see the needle up to 30 ms after it (Low, measured in review).
- **It never undoes the octave guard:** frames whose pitch class is more than 50 ¢ from the held
  note's gather apart, and become the note once three are in (the two hops of §1), so one stray
  frame does not cost the held note; meanwhile the needle shows nothing, never the old note. The
  held note in another octave, the guard settling it, moves the history by that octave: the needle
  neither blanks nor mixes octaves. A frame without an estimate shows none; the history outlives
  five of them (`smooth::HELD_GAP_FRAMES`). The octave flag is the frame's own.
- **While two strings ring it holds** (`chain::Frame::held`, `adr/0033`). A frame without an
  estimate shows the needle's last value of the held note, flagged `ambiguous octave`, once a
  suspect has failed for longer than its fundamental takes to resolve. "Hold the last confident
  estimate" (`PRODUCT_SPEC.md` §2) belongs to the detector's decision and the needle's value. The
  estimate stays `None`, so nothing locks on it, and the needle's history is left alone.
- Measured (`tests/chain.rs`, `a_held_note_holds_the_needle_within_a_cent`): a held sawtooth with
  noise at 20 dB SNR, 41.2–1318.5 Hz, wobbles ≤ 0.12 ¢ peak to peak on the needle (the estimate:
  up to 2.22 ¢); at 10 dB SNR, ≤ 0.92 ¢ (the estimate: 7.2 ¢). On every recording
  (`tests/recorded.rs`) the needle shows no other note and never flickers: blank while the
  estimate shows the note it showed last.

**Lock detection** (`dsp::lock`, `adr/0049`). The note locks when the median of its cents over the last 250 ms of the audio clock is within the
tolerance (default ±3, configurable 1–10), with at least 60 % of those frames clear (clarity > 0.8). It unlocks when the median is 3 ¢ past the
tolerance, or fewer are clear. A median, because a string's pitch wanders by a few cents as it rings, with stray frames far beyond. The cents are
`frequency_raw`'s, from the note `frequency_display` shows under the reference A4: `engine::Analyzer` asks on every frame (`adr/0041`). Of the two,
the lock decides what the screen calls in tune while it is on.

## 4. Note and temperament math

`cents = 1200 · log₂(f / f_target)`. Target frequency depends on four user settings that compose:

- **Reference A4** — 415–466 Hz, default 440.0, 0.1 Hz steps.
- **Temperament** — Equal (default), Just (relative to a chosen key), Pythagorean, Werckmeister III,
  Kirnberger III, Vallotti, and a "sweetened guitar" table. Each is a 12-entry cents-offset table
  applied to the equal-tempered target.
- **Transposition** — ±12 semitones, for capo and transposing instruments. The note shown is the
  sounding note plus it, so a B♭ clarinet is +2 and a capo on the second fret is −2. Cents do not change.
- **Per-string offsets** — a stored table for players who compensate specific strings.

A frequency exactly between two semitones goes to the upper note, within a tolerance far below any
reading, as the two languages' logarithms can differ in their last bit (`dsp::note`).

The table lives in `fixtures/note_table.json` and is the shared truth for the Rust and Dart
implementations (`ARCHITECTURE.md` §3). It holds equal temperament so far; `T-003h` adds the rest.

## 5. Metronome scheduling (drift-free by construction)

**Never compute the next beat from the previous beat's timestamp — accumulate in integer samples.**

```
samples_per_beat : Q32.32 fixed point = (sample_rate · 60 · 2³²) / bpm
phase            : Q32.32, advanced by frames_in_this_callback each callback
```

Each callback: consume commands, then walk `phase` forward. Every time the integer part crosses
`samples_per_beat`, a beat onset falls at a known **sub-buffer sample offset** — the click is
rendered starting at that exact offset inside the buffer, not at the buffer boundary. This is the
difference between a metronome that is accurate to the buffer (±5–10 ms, audibly loose) and one
that is sample-exact. Fixed-point rather than float because f64 accumulation over an hour at
480 samples/callback accumulates measurable error; a Q32.32 accumulator does not.

Tempo changes take effect at the next beat boundary by default (musically correct) or immediately
in "trainer" mode; both are the same code path with a flag, and both preserve phase.

**Click synthesis is procedural — no audio assets.** A click is a short exponentially-decaying
sine/triangle blend plus an optional filtered-noise transient: `accent` ≈ 1600 Hz, `beat` ≈ 1000 Hz,
`subdivision` ≈ 800 Hz at lower gain, 25–40 ms decay. Keeps the binary small, sidesteps sample
licensing entirely, allows continuous timbre parameters, and is trivially deterministic in tests.
Sample-based voice packs are a post-1.0 feature and would arrive as a `ClickSource` trait impl.

Voices are polyphonic (a subdivision may still be ringing when the next beat starts) with a fixed
pool of 8 preallocated voices. Voice steal is oldest-first.

## 6. Visual/haptic synchronisation

The click is produced *ahead of* being heard, by the output latency of the device (5–40 ms). If the
UI flashes when the engine renders, it flashes early; if it flashes when Dart receives a message,
it flashes late and jittery. Correct approach:

1. On each beat the engine records `(beat_index, output_frame_index)`.
2. `audio_io` converts `output_frame_index` to a **host clock timestamp** using the platform's
   stream timestamp API (`AAudioStream_getTimestamp` / `AudioTimeStamp.mHostTime`), which already
   accounts for the device's output latency.
3. The snapshot carries `next_beat_at_monotonic_ns`.
4. Flutter runs a `Ticker` and interpolates toward that timestamp, so the animation *arrives* on the
   beat regardless of message-delivery jitter. Frames are cheap; correctness is in the target time.
5. Haptics fire from the same timestamp, scheduled slightly early to compensate for actuator
   latency (~10 ms, calibratable). Haptics **never** define the beat.

## 7. Real-time safety, enforced

The rules are in `AGENTS.md` §6; this is how they are enforced rather than merely intended:

- The callback body runs inside `assert_no_alloc`, which is compiled out of release builds (its
  `disable_release` feature). It traps wherever its allocator is the global one. Today that is the
  `engine/tests/no_alloc.rs` integration test: it drives 10 s of audio through the offline backend
  and fails on a single allocation, and a canary proves the trap fires. On Android the AAudio
  trampoline also runs every callback inside it, and `just test-android-device` proves that on
  hardware with its own canary (`adr/0020`). Debug builds of the app install it as
  `diapason_ffi`'s global allocator, so `just test-integration-android` runs the real engine with
  the trap armed. It sees only Rust's allocator, not allocations inside the platform's audio
  libraries.
- Clippy lints denied on the RT path: `disallowed-methods` (`Vec::push`, `HashMap::insert`,
  `Instant::now`, `Mutex::lock`, …) and `disallowed-macros` (`println!`, `format!`, …), listed
  once in `rust/crates/engine/clippy.toml`; `dsp` links to the same file. `audio_io` does not:
  its callback path is small and held to the rules at run time instead (`adr/0020`).
- The platform calls the backend must make on the RT path are audited, not banned:
  - AAudio's non-blocking `AAudioStream_read` and its `getTimestamp`. On the legacy (non-MMAP)
    path each takes a short platform mutex, the cost Oboe's `FullDuplexStream` also accepts;
  - `clock_gettime(CLOCK_MONOTONIC)` (`adr/0020`).
- Commands and the tuner's input blocks: `rtrb` SPSC. Snapshots, readings and the gate's flag:
  `triple_buffer`. No other cross-thread primitive is permitted in `engine`.
- All buffers the callback touches are allocated in `Engine::prepare` or `Engine::prepare_tuner` —
  the same lifecycle hook every audio plugin API has, and for the same reason.
- Logging from the RT thread goes into a preallocated lock-free ring of fixed-size records that a
  normal-priority thread drains. In release builds it is compiled out.

## 8. Testing hooks the design provides

- `Offline` backend feeds a WAV or generated buffer through the identical engine, deterministically
  and faster than real time — every accuracy and scheduling test uses it.
- Fixtures: synthesised sines, sawtooths and an inharmonic plucked-string model, generated in code
  at test time by `diapason_dsp::synth` (`adr/0027`). The only fixtures checked in are recorded
  notes of acoustic and electric guitar, five-string bass, ukulele and violin (pizzicato, and arco
  with vibrato), cut from CC0 libraries, and the owner's guitar through the reference phone (`adr/0037`),
  each with an independently measured harmonic consensus (`fixtures/audio/`, `adr/0030`). Room noise
  and notes detuned by known offsets are not yet among them.
- Scheduling test: run 30 minutes of audio through the offline backend at 47 different tempos and
  assert every onset lands on the exact expected sample index. Zero tolerance.
