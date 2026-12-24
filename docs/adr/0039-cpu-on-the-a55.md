# 0039 — The CPU budget stands; the detector does less work for the same readings

**Status:** Accepted · 2026-12-24

## Context

`AUDIO_ENGINE.md` §1 allows the tuner 8 % of one core and fails it over 15 %. On the Redmi's A55 cores a single note cost
13.4 % and two strings 15.9 % (`T-026`). `T-036` measured what nobody had: **a held low E with weak odd partials cost
19.1 %**, over the fail line, and it is what a real low E is like through a phone (`adr/0038`).

Three parts of that cost bought nothing:

- **The NSDF's FFT was padded to 2N, then rounded up to a power of two.** Only lags up to N/2 are searched, and for those
  1.5 N of padding is enough. Low's 1200 samples ran a 4096-point transform.
- **The FIR filters kept one running sum,** a chain of additions that a compiler may not reorder and so cannot vectorise.
- **`partial_near` made nine passes over the frame,** one per frequency, and computed the same Hann window in each.

## Decision

- **`Mpm`'s FFT has the smallest `2ᵏ` or `3·2ᵏ` points that hold N + N/2:** 2048, 768 and 1536 for Low, Mid and High.
- **`Decimator` sums in four lanes, and `partial_near` runs its frequencies side by side in one pass.** Both stay `f64`, with no
  `unsafe` and no intrinsics.
- **None of this may change a reading.** Every frame of the owner's 17 takes, replayed from three home ranges, prints the same
  as before.
- **The budget stands as it was, and the miss is recorded** (owner, 2026-12-24): under the fail line and over the target.
  `T-031` measures the real thread, which this bench cannot: it leaves out everything above `dsp`, and holds the core busy.

Share of one A55 core for each 10 ms of input, old and new binaries alternating on the same phone:

| Bench | Before | FFT | + filters | + partials |
|---|---|---|---|---|
| `chain/analysis`, one note | 13.9 % | 9.5 % | 9.1 % | 9.1 % |
| `chain/chord`, two strings | 16.0 % | 12.8 % | 12.5 % | 8.6 % |
| `chain/strum`, two from silence | 13.5 % (`T-026`) | – | 9.1 % | 9.2 % |
| `chain/weak`, a weak low E | 19.3 % | 15.0 % | 14.9 % | 11.7 % |

The full run that §1 quotes, `dsp/benches/baseline-redmi.json`, read about 5 % above the last column on every bench, on a phone
that had been working for longer: 9.6, 9.1, 9.6 and 12.2 %.

## Consequences

- No accuracy or latency threshold moved, and no test was relaxed.
- A weak low E is now the dearest thing the tuner does. Look there first if `T-031` finds the real thread over budget.
- The NSDF is only linear up to N/2. A detector that searches longer lags must pad for them (`Mpm::new`).

## Options rejected

- **Running the Low verifier on fewer frames:** 1.1 to 1.2 % of the core for each frame skipped per 10 ms, from its measured cost. It is
  what decides a low note's octave (`adr/0038`), so a player would wait longer for it. It is the next lever, not a free one.
- **Longer hops:** High would leave its latency row (`T-036`).
- **Summing the filters forwards, unfolded, or in eight lanes:** measured, no faster than four folded lanes.
- **`f32` filters or FFTs:** not measured on the phone. `T-003a` found that `f32` FFTs make low notes depend on the input gain.
- **Raising the target to what the code does:** a budget that follows the code is not one.
