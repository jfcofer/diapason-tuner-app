//! The tuner's analysis chain, end to end, on synthetic fixtures (`docs/AUDIO_ENGINE.md` §1–§2,
//! `docs/adr/0028-windows-hops-from-the-latency-ledger.md`, `docs/TESTING.md` §2).
//!
//! Every signal is *streamed* through the shipped chain (`diapason_dsp::chain::Front` and
//! `Analysis`, glued as the engine will glue them in `common::Tuner`), block by block: DC block,
//! gate, band-limit or ×4 decimation, frames, `Mpm`, selector. Nothing hands a frame to the
//! detector directly. Each test runs at every rate in `SUPPORTED_RATES`.
//!
//! - The filters meet their specification: exactly, from their taps, and measured with sines.
//! - The decimated path's accuracy, probed and recorded: where the crossover can sit.
//! - **The headline gate:** sine and sawtooth within ±0.5 ¢ over 30–1400 Hz, 24 points per
//!   octave plus every whole-period frequency of each window ±0.3 Hz, 8 phases, in every range
//!   that can hold each frequency.
//! - Onset latency, per range, within its line of the ledger.
//! - The selector: from home it finds each note's range, and it does not stay on the octave above
//!   a low note.
//! - In a room louder than the gate's minimum threshold, the gate learns the room and closes;
//!   a held note still keeps it open.
//!
//! `cargo test -p diapason_dsp --test chain -- --nocapture` prints the measured tables.

use std::f64::consts::TAU;
use std::fmt;

use diapason_dsp::chain::{Frame, Selection, UNPITCHED_SECONDS};
use diapason_dsp::convert::{index_from_f64, index_to_f64, to_f32};
use diapason_dsp::filter::{DcBlock, Decimator};
use diapason_dsp::gate::GateState;
use diapason_dsp::lock::{DEFAULT_TOLERANCE_CENTS, Lock};
use diapason_dsp::octave::Octave;
use diapason_dsp::pitch::{Mpm, MpmConfig, PitchEstimate};
use diapason_dsp::range::{
    CROSSOVER_HZ, DECIMATION, HYSTERESIS, LOWEST_FUNDAMENTAL_HZ, Path, Range, RangeTable,
    SUPPORTED_RATES,
};
use diapason_dsp::synth::{self, Noise};

pub mod common;
use common::{Tuner, cents, report, span};

/// `docs/AUDIO_ENGINE.md` §1: synthetic steady tones, 30–1400 Hz.
const BUDGET_CENTS: f64 = 0.5;
/// The crossover must leave the budget this many times over.
const MARGIN: f64 = 2.0;
const LOWEST_HZ: f64 = 30.0;
const HIGHEST_HZ: f64 = 1_400.0;
const POINTS_PER_OCTAVE: u32 = 24;
const PHASES: usize = 8;
/// The latency criterion: within ±5 ¢, and staying there.
const SETTLED_CENTS: f64 = 5.0;
/// A clear frame further than this from the note playing shows a wrong note (half a semitone).
const WRONG_NOTE_CENTS: f64 = 50.0;
/// Whole-period frequencies are swept this far either side, in steps of a tenth of a hertz: the
/// error spikes there are a few tenths of a hertz wide.
const SPIKE_HALF_WIDTH_HZ: f64 = 0.3;

type Generator = fn(&mut [f32], f64, u32, f64, f64);

const SIGNALS: [(&str, Generator); 2] = [("sine", synth::sine), ("sawtooth", synth::sawtooth)];

/// `LOWEST_HZ · 2^(i/24)` up to `HIGHEST_HZ`, which is always included.
fn sweep(points_per_octave: u32) -> Vec<f64> {
    (0..)
        .map(|i| LOWEST_HZ * 2_f64.powf(f64::from(i) / f64::from(points_per_octave)))
        .take_while(|&hz| hz < HIGHEST_HZ)
        .chain(std::iter::once(HIGHEST_HZ))
        .collect()
}

fn phase(index: usize) -> f64 {
    TAU * index_to_f64(index) / index_to_f64(PHASES)
}

fn samples(seconds: f64, rate: u32) -> usize {
    index_from_f64((seconds * f64::from(rate)).ceil())
}

/// The frequencies at which `range`'s window holds a whole number of periods, `k · rate / window`,
/// within `[from, to]`, each with its neighbours to ±`SPIKE_HALF_WIDTH_HZ` in 0.1 Hz steps. Before
/// `T-003b`'s common-overlap step 5 the sawtooth's error spiked there (−0.514 ¢ at 75.02 Hz, 44.1
/// kHz, Mid), between the points of any octave grid.
fn whole_periods(table: &RangeTable, range: Range, from: f64, to: f64) -> Vec<f64> {
    let spec = table.spec(range);
    let spacing = f64::from(spec.analysis_rate) / index_to_f64(spec.window);
    (1..)
        .map(|k| spacing * f64::from(k))
        .take_while(|&hz| hz <= to + SPIKE_HALF_WIDTH_HZ)
        .flat_map(|hz| (-3..=3).map(move |step| hz + 0.1 * f64::from(step)))
        .filter(|&hz| (from..=to).contains(&hz))
        .collect()
}

fn input_hop(table: &RangeTable, range: Range) -> usize {
    let spec = table.spec(range);
    spec.hop
        * match spec.path {
            Path::Decimated => DECIMATION,
            Path::Full => 1,
        }
}

// ── The filters ─────────────────────────────────────────────────────────────────────────────

/// The gain of `filter` at `hz`, measured with a sine of amplitude 1: the RMS of exactly 200 ms
/// of output, after the filter has settled, times √2. 200 ms is a whole number of output samples
/// at both rates (2400 at 12 kHz, 2205 at 11.025 kHz), and every test frequency is a multiple of
/// 5 Hz, so it holds whole periods at the input rate and, aliased or not, at the output's.
fn measured_gain(filter: &mut Decimator, rate: u32, hz: f64) -> f64 {
    filter.reset();
    let factor = filter.factor();
    let settle = filter.taps().len().div_ceil(factor) * factor;
    let outputs = samples(0.2, rate) / factor;
    let mut input = vec![0.0_f32; settle + outputs * factor];
    synth::sine(&mut input, hz, rate, 1.0, 0.3);
    let (mut sum, mut count, mut seen) = (0.0, 0, 0);
    filter.process(&input, |y| {
        seen += 1;
        if seen * factor > settle {
            sum += f64::from(y) * f64::from(y);
            count += 1;
        }
    });
    assert_eq!(count, outputs);
    (2.0 * sum / index_to_f64(count)).sqrt()
}

/// `|H(f)| = |Σ h[k]·e^{−j2πfk/fs}|`, exactly, from the taps.
fn exact_gain(taps: &[f64], rate: u32, hz: f64) -> f64 {
    let omega = TAU * hz / f64::from(rate);
    let (re, im) = taps
        .iter()
        .enumerate()
        .fold((0.0, 0.0), |(re, im), (k, h)| {
            let phase = omega * index_to_f64(k);
            (re + h * phase.cos(), im - h * phase.sin())
        });
    re.hypot(im)
}

fn db(gain: f64) -> f64 {
    20.0 * gain.log10()
}

/// Stopband ≥ 80 dB and passband ripple ≤ 0.1 dB for both filters at both rates: exactly, from
/// the taps on a 1 Hz grid (finer than a tenth of any sidelobe, which is `fs/N` ≥ 185 Hz wide),
/// and as the implementation actually filters, measured with sines every 100 Hz, which must agree
/// with the exact response to within 0.1 % or 2·10⁻⁶ (−114 dB) of full scale, the `f32` output's
/// rounding. (In dB the two drift apart near the response's nulls, where both are tiny.) A
/// decimated sine whose alias lands on DC or Nyquist has a level that depends on its phase, so
/// those frequencies are not measured.
#[test]
fn both_low_passes_meet_their_specification() {
    let filters = SUPPORTED_RATES.into_iter().flat_map(|rate| {
        let table = RangeTable::new(rate).unwrap();
        [
            (
                "decimator",
                rate,
                table.decimator().unwrap(),
                table.decimator_spec(),
            ),
            (
                "band-limit",
                rate,
                table.band_limit().unwrap(),
                table.band_limit_spec(),
            ),
        ]
    });
    std::thread::scope(|scope| {
        for (name, rate, mut filter, spec) in filters {
            scope.spawn(move || {
                let taps = filter.taps().to_vec();
                let nyquist = f64::from(rate) / 2.0;
                let grid = |from: f64, to: f64, step: f64| {
                    let first = (from / step).ceil() * step;
                    (0..)
                        .map(move |i| first + step * f64::from(i))
                        .take_while(move |&hz| hz <= to)
                };
                let ripple = grid(1.0, spec.passband_hz, 1.0)
                    .map(|hz| db(exact_gain(&taps, rate, hz)).abs())
                    .fold(0.0, f64::max);
                let (stopband, worst_hz) = grid(spec.stopband_hz, nyquist, 1.0)
                    .map(|hz| (-db(exact_gain(&taps, rate, hz)), hz))
                    .fold((f64::INFINITY, 0.0), |a, b| if b.0 < a.0 { b } else { a });
                let alias = nyquist / index_to_f64(filter.factor());
                let mut disagreement: f64 = 0.0;
                for hz in grid(100.0, nyquist - 100.0, 100.0) {
                    if filter.factor() > 1 && (hz / alias).fract() == 0.0 {
                        continue;
                    }
                    let exact = exact_gain(&taps, rate, hz);
                    let excess =
                        (measured_gain(&mut filter, rate, hz) - exact).abs() - 1e-3 * exact;
                    disagreement = disagreement.max(excess);
                }
                report(format_args!(
                    "{name} at {rate} Hz: {} taps, group delay {} samples; passband to {:.0} Hz, \
                     ripple {ripple:.5} dB; stopband from {:.0} Hz, at least {stopband:.2} dB \
                     (at {worst_hz:.0} Hz); sines agree to {disagreement:.1e} beyond 0.1 %",
                    taps.len(),
                    filter.group_delay(),
                    spec.passband_hz,
                    spec.stopband_hz,
                ));
                assert!(ripple <= 0.1, "{name} at {rate} Hz: ripple {ripple} dB");
                assert!(
                    stopband >= 80.0,
                    "{name} at {rate} Hz: {stopband} dB at {worst_hz} Hz"
                );
                assert!(
                    disagreement <= 2e-6,
                    "{name} at {rate} Hz: sines off by {disagreement}"
                );
            });
        }
    });
}

// ── The crossover probe ─────────────────────────────────────────────────────────────────────

/// The worst error for a tone through the ×4 path alone, analysed in a window of `window`
/// samples at the decimated rate: over eight phases and two frame alignments, a decimated sample
/// apart.
fn decimated_error(rate: u32, generate: Generator, hz: f64, window: usize) -> f64 {
    let table = RangeTable::new(rate).unwrap();
    let mut decimator = table.decimator().unwrap();
    let mut mpm = Mpm::new(MpmConfig::with_window(window)).unwrap();
    let longest = 2 * decimator.taps().len() + (window + 1) * DECIMATION;
    let mut input = vec![0.0_f32; longest];
    let mut output = vec![0.0_f32; longest / DECIMATION];
    let mut worst: f64 = 0.0;
    for p in 0..PHASES {
        for alignment in 0..2 {
            let length = longest - alignment * DECIMATION;
            decimator.reset();
            generate(&mut input[..length], hz, rate, 0.5, phase(p));
            let mut len = 0;
            decimator.process(&input[..length], |y| {
                output[len] = y;
                len += 1;
            });
            let error = mpm
                .analyze(&output[len - window..len], rate / 4)
                .map_or(f64::INFINITY, |e| cents(e.frequency_hz, hz));
            if error.abs() > worst.abs() {
                worst = error;
            }
        }
    }
    worst
}

/// The probe's frequencies from `from` to `to`: every quarter of a semitone, and every
/// whole-period frequency of the window with its neighbours ([`whole_periods`]), in order.
fn probe_grid(window: usize, analysis_rate: u32, from: f64, to: f64) -> Vec<f64> {
    let spacing = f64::from(analysis_rate) / index_to_f64(window);
    let mut grid: Vec<f64> = (0..)
        .map(|i| from * 2_f64.powf(f64::from(i) / 48.0))
        .take_while(|&hz| hz <= to)
        .chain(
            (1..)
                .map(|k| spacing * f64::from(k))
                .take_while(|&hz| hz <= to + SPIKE_HALF_WIDTH_HZ)
                .flat_map(|hz| (-3..=3).map(move |step| hz + 0.1 * f64::from(step)))
                .filter(|&hz| (from..=to).contains(&hz)),
        )
        .collect();
    grid.sort_by(f64::total_cmp);
    grid
}

/// The highest probe frequency from `from`, up to `to`, below which the decimated path stays
/// within the budget with [`MARGIN`] in the given window, and the worst error up to it; `None` if
/// it misses at `from` already.
fn decimated_limit(
    rate: u32,
    generate: Generator,
    window: usize,
    from: f64,
    to: f64,
) -> Option<(f64, f64)> {
    let mut limit = None;
    for hz in probe_grid(window, rate / 4, from, to) {
        let error = decimated_error(rate, generate, hz, window).abs();
        if error > BUDGET_CENTS / MARGIN {
            break;
        }
        let worst = limit.map_or(0.0, |(_, worst): (f64, f64)| worst);
        limit = Some((hz, worst.max(error)));
    }
    limit
}

/// How far a probe kept the margin, for its report.
struct Limit(Option<(f64, f64)>);

impl fmt::Display for Limit {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self.0 {
            Some((hz, worst)) => write!(f, "to {hz:.1} Hz (worst {worst:.3} ¢)"),
            None => write!(f, "misses at {CROSSOVER_HZ} Hz"),
        }
    }
}

/// The crossover, measured. Through the ×4 path, in the Mid range's window, sine and sawtooth
/// must stay within the budget with a 2× margin from `CROSSOVER_HZ` to the top of what Mid holds,
/// `CROSSOVER_HZ` raised by the hysteresis. The probe goes on to twice the crossover, every quarter
/// semitone and at every whole-period frequency, and records where the margin ends, if it does.
/// (Below the crossover the headline sweep covers Mid.)
///
/// It also records why High analyses at full rate: the error at 160 Hz in the window High would
/// have at the decimated rate, three periods of 160 Hz (225 samples at 12 kHz, 207 at 11.025).
#[test]
fn the_decimated_path_holds_the_budget_past_the_crossover() {
    let top = CROSSOVER_HZ * HYSTERESIS * (1.0 - 1e-9);
    let cases: Vec<_> = SUPPORTED_RATES
        .into_iter()
        .flat_map(|rate| SIGNALS.map(|signal| (rate, signal)))
        .collect();
    std::thread::scope(|scope| {
        for &(rate, (name, generate)) in &cases {
            scope.spawn(move || {
                let table = RangeTable::new(rate).unwrap();
                let mid = table.spec(Range::Mid).window;
                let short = index_from_f64((3.0 * f64::from(rate / 4) / CROSSOVER_HZ).ceil());
                let limit = decimated_limit(rate, generate, mid, CROSSOVER_HZ, 2.0 * CROSSOVER_HZ);
                let at_floor = decimated_error(rate, generate, CROSSOVER_HZ, short);
                report(format_args!(
                    "probe, {name} at {rate} Hz, ×4, within {:.2} ¢: Mid's {mid}-sample window {} \
                     (probed to {:.0} Hz); a {short}-sample window reads {at_floor:+.3} ¢ at \
                     {CROSSOVER_HZ} Hz",
                    BUDGET_CENTS / MARGIN,
                    Limit(limit),
                    2.0 * CROSSOVER_HZ,
                ));
                assert!(
                    limit.is_some_and(|(hz, _)| hz >= top),
                    "{name} at {rate} Hz: the decimated path keeps the margin only {}, short of \
                     the crossover's top, {top:.1} Hz",
                    Limit(limit)
                );
            });
        }
    });
}

// ── The headline gate ───────────────────────────────────────────────────────────────────────

/// One frequency, in one range, at one phase: the worst of the frames after warm-up.
#[derive(Debug, Clone, Copy)]
struct Case {
    hz: f64,
    phase: usize,
    range: Range,
    cents: f64,
    clarity: f32,
    frames: usize,
}

/// Stream a steady tone through the chain, held in `range`, and judge every frame whose input is
/// all past the warm-up: the DC block's −90 dB settling time, so its onset transient is gone. The
/// analysis is told the gate is closed until the first judged frame is near, so that it does not
/// spend a debug build's time on frames nobody judges; the front end still filters every sample.
fn steady_case(rate: u32, generate: Generator, hz: f64, phase_index: usize, range: Range) -> Case {
    const BLOCK: usize = 256;
    let mut tuner = Tuner::new(rate, Selection::Fixed(range));
    let warmup = u64::try_from(DcBlock::new(rate).unwrap().settling_samples(90.0)).unwrap();
    let first = warmup + span(tuner.table(), range);
    let length = usize::try_from(first).unwrap() + 4 * input_hop(tuner.table(), range);
    let mut signal = vec![0.0_f32; length];
    generate(&mut signal, hz, rate, 0.5, phase(phase_index));
    let mut case = Case {
        hz,
        phase: phase_index,
        range,
        cents: 0.0,
        clarity: 1.0,
        frames: 0,
    };
    for block in signal.chunks_mut(BLOCK) {
        let near = tuner.analysis.position() + u64::try_from(2 * BLOCK).unwrap() >= first;
        let gate = match tuner.front.process(block) {
            gate if near => gate,
            _ => GateState::Closed,
        };
        tuner.analysis.push(block, gate, |frame| {
            if frame.end < first {
                return;
            }
            let (error, clarity) = frame.estimate.map_or((f64::INFINITY, 0.0), |e| {
                (cents(e.frequency_hz, hz), e.clarity)
            });
            case.frames += 1;
            assert_eq!(frame.range, range);
            if error.abs() >= case.cents.abs() {
                (case.cents, case.clarity) = (error, clarity);
            }
        });
    }
    case
}

/// Every (frequency, range) the sweep covers: each frequency of the octave grid in every range
/// that can hold it, and each range's whole-period frequencies ([`whole_periods`]) that it holds.
fn sweep_cases(rate: u32) -> Vec<(f64, Range)> {
    let table = RangeTable::new(rate).unwrap();
    let grid = sweep(POINTS_PER_OCTAVE).into_iter().flat_map(|hz| {
        Range::ALL
            .into_iter()
            .filter(move |&range| table.holds(range, hz))
            .map(move |range| (hz, range))
    });
    let spikes = Range::ALL.into_iter().flat_map(|range| {
        whole_periods(&table, range, LOWEST_HZ, HIGHEST_HZ)
            .into_iter()
            .filter(move |&hz| table.holds(range, hz))
            .map(move |hz| (hz, range))
    });
    grid.chain(spikes).collect()
}

/// The sweep for one signal at one rate, a thread per phase.
fn headline(rate: u32, name: &str, generate: Generator) {
    let cases = sweep_cases(rate);
    let results: Vec<Case> = std::thread::scope(|scope| {
        let handles: Vec<_> = (0..PHASES)
            .map(|p| {
                let cases = &cases;
                scope.spawn(move || {
                    cases
                        .iter()
                        .map(|&(hz, range)| steady_case(rate, generate, hz, p, range))
                        .collect::<Vec<_>>()
                })
            })
            .collect();
        handles
            .into_iter()
            .flat_map(|handle| handle.join().unwrap())
            .collect()
    });
    for range in Range::ALL {
        let in_range = results.iter().filter(|c| c.range == range);
        if let Some(worst) = in_range.max_by(|a, b| a.cents.abs().total_cmp(&b.cents.abs())) {
            report(format_args!(
                "{name} at {rate} Hz, {range:?}: worst {:+.4} ¢ at {:.2} Hz (phase {}, clarity \
                 {:.4})",
                worst.cents, worst.hz, worst.phase, worst.clarity
            ));
        }
    }
    let worst = results
        .iter()
        .max_by(|a, b| a.cents.abs().total_cmp(&b.cents.abs()))
        .unwrap();
    assert!(results.iter().all(|c| c.frames >= 4));
    assert_eq!(results.len(), cases.len() * PHASES);
    assert!(
        worst.cents.abs() <= BUDGET_CENTS,
        "{name} at {:.3} Hz, {:?} range, {rate} Hz: {:+.4} cents, clarity {:.4} (phase {}/8); \
         budget ±{BUDGET_CENTS}",
        worst.hz,
        worst.range,
        worst.cents,
        worst.clarity,
        worst.phase,
    );
}

#[test]
fn the_sweep_covers_every_range_that_can_hold_each_frequency() {
    let points = sweep(POINTS_PER_OCTAVE);
    // 24 · log2(1400/30) = 133.04: i = 0..=133, then 1400 Hz.
    assert_eq!(points.len(), 135);
    for rate in SUPPORTED_RATES {
        let cases = sweep_cases(rate);
        let count = |range| cases.iter().filter(|c| c.1 == range).count();
        // The octave grid: Low to 79.46 Hz, Mid 70.79–160 Hz, High from 151.0 Hz, 34 + 28 + 79
        // points. Then seven points round each whole-period frequency a range holds, within
        // 30–1400 Hz: Low's 30, 40, …, 70 Hz (rate/window = 10 Hz; at 44.1 kHz 9.995 Hz, so three
        // points round 29.99 Hz are under 30), Mid's 75, 100, 125, 150 Hz, High's 160, 213.3, …,
        // 1386.7 Hz.
        let low = if rate == 48_000 { 4 } else { 3 } + 4 * 7;
        assert_eq!(
            [count(Range::Low), count(Range::Mid), count(Range::High)],
            [34 + low, 28 + 4 * 7, 79 + 24 * 7]
        );
    }
}

/// **The budget, gated** (`docs/AUDIO_ENGINE.md` §1): a sine through the chain at 48 kHz.
#[test]
fn a_sine_through_the_chain_is_within_half_a_cent_at_48_khz() {
    headline(48_000, "sine", synth::sine);
}

/// **The budget, gated**: a sawtooth, every harmonic to Nyquist, through the chain at 48 kHz.
/// Without the band-limit it misses by up to 2.7 ¢ near 1400 Hz (`T-003a`, Deviation 2).
#[test]
fn a_sawtooth_through_the_chain_is_within_half_a_cent_at_48_khz() {
    headline(48_000, "sawtooth", synth::sawtooth);
}

/// **The budget, gated**: a sine at 44.1 kHz.
#[test]
fn a_sine_through_the_chain_is_within_half_a_cent_at_44_1_khz() {
    headline(44_100, "sine", synth::sine);
}

/// **The budget, gated**: a sawtooth at 44.1 kHz.
#[test]
fn a_sawtooth_through_the_chain_is_within_half_a_cent_at_44_1_khz() {
    headline(44_100, "sawtooth", synth::sawtooth);
}

// ── Latency ─────────────────────────────────────────────────────────────────────────────────

/// Input samples from the onset of a tone, after silence, to the end of the first frame from
/// which every value is within ±5 ¢: on the estimate (`frequency_raw`) and on the needle
/// (`frequency_display`). `None` where the last frame is not.
#[derive(Debug, Clone, Copy)]
struct Settled {
    raw: Option<u64>,
    display: Option<u64>,
}

/// [`Settled`] for a tone at `onset`, after silence.
fn onset_latency(
    rate: u32,
    selection: Selection,
    generate: Generator,
    hz: f64,
    phase_index: usize,
    onset: usize,
) -> Settled {
    let mut chain = Tuner::new(rate, selection);
    let range = match selection {
        Selection::Fixed(range) => range,
        Selection::Auto(_) => chain.table().range_for(hz),
    };
    let ledger = chain.table().ledger(range);
    let length = onset + samples(ledger.chain_seconds() + 0.1, rate);
    let mut signal = vec![0.0_f32; length];
    generate(&mut signal[onset..], hz, rate, 0.5, phase(phase_index));
    let onset = u64::try_from(onset).unwrap();
    let mut settled = Settled {
        raw: None,
        display: None,
    };
    let settle = |slot: &mut Option<u64>, value: Option<f64>, end: u64| {
        if !value.is_some_and(|value| cents(value, hz).abs() <= SETTLED_CENTS) {
            *slot = None;
        } else if slot.is_none() && end > onset {
            *slot = Some(end - onset);
        }
    };
    for block in signal.chunks(192) {
        chain.push(block, |event| {
            let raw = event.estimate.map(|e| e.frequency_hz);
            settle(&mut settled.raw, raw, event.end);
            settle(&mut settled.display, event.display, event.end);
        });
    }
    settled
}

/// Each range's onset latency, measured on the audio clock, within its line of the ledger
/// (`docs/AUDIO_ENGINE.md` §1): group delay + window + settling + one hop on the estimate, and that
/// plus the smoothing line on the needle (`T-003f`). The worst case over four phases and four
/// onsets spread across a hop; "stays" means for 100 ms past the ledger's line.
#[test]
fn onset_latency_is_within_the_ledger() {
    // Each range's floor, where the window is shortest in periods, and its slowest notes; the
    // DC block's transient is worst nearest its corner, at low B.
    let notes: [(Range, &[f64]); 3] = [
        (Range::Low, &[30.87, 41.2]),
        (Range::Mid, &[75.0, 82.41, 146.83]),
        (Range::High, &[160.0, 329.63, 1_400.0]),
    ];
    for rate in SUPPORTED_RATES {
        let table = RangeTable::new(rate).unwrap();
        let silence = samples(0.05, rate);
        for (range, frequencies) in notes {
            let ledger = table.ledger(range);
            let limits = [
                ledger.chain_seconds() * f64::from(rate),
                (ledger.chain_seconds() + ledger.smoothing) * f64::from(rate),
            ];
            let hop = input_hop(&table, range);
            for &hz in frequencies {
                for (name, generate) in SIGNALS {
                    let settled: Vec<Settled> = std::thread::scope(|scope| {
                        let handles: Vec<_> = (0..PHASES)
                            .step_by(2)
                            .flat_map(|p| (0..4).map(move |o| (p, silence + o * hop / 4)))
                            .map(|(p, onset)| {
                                scope.spawn(move || {
                                    let fixed = Selection::Fixed(range);
                                    onset_latency(rate, fixed, generate, hz, p, onset)
                                })
                            })
                            .collect();
                        handles.into_iter().map(|h| h.join().unwrap()).collect()
                    });
                    let worst = |value: fn(&Settled) -> Option<u64>, what: &str| {
                        let samples = settled
                            .iter()
                            .map(|s| {
                                value(s).unwrap_or_else(|| {
                                    panic!(
                                        "{name} {hz} Hz, {range:?}, {rate} Hz: {what} never settles"
                                    )
                                })
                            })
                            .max()
                            .unwrap();
                        index_to_f64(usize::try_from(samples).unwrap())
                    };
                    let worst = [worst(|s| s.raw, "estimate"), worst(|s| s.display, "needle")];
                    let ms = |samples: f64| samples * 1e3 / f64::from(rate);
                    report(format_args!(
                        "latency, {range:?} at {rate} Hz, {name} {hz:7.2} Hz: {:6.2} ms, needle \
                         {:6.2} ms (ledger {:6.2} ms and {:6.2} ms, total {:6.1} ms)",
                        ms(worst[0]),
                        ms(worst[1]),
                        ms(limits[0]),
                        ms(limits[1]),
                        ledger.total_seconds() * 1e3,
                    ));
                    for ((worst, limit), what) in worst.into_iter().zip(limits).zip(["", "needle "])
                    {
                        assert!(
                            worst <= limit,
                            "{name} {hz} Hz in {range:?} at {rate} Hz: {what}{:.2} ms to settle, \
                             ledger {:.2} ms",
                            ms(worst),
                            ms(limit)
                        );
                    }
                }
            }
        }
    }
}

/// `docs/AUDIO_ENGINE.md` §1's latency rows are fixed by frequency: ≤ 85 ms from 160 Hz up,
/// ≤ 110 ms from 80 to 160 Hz. Under the selector, from silence and from either neighbouring home,
/// a note's needle at each boundary must settle within its row once the ledger's lines after the
/// smoothing (I/O, reading, bridge, display) are added to what the chain and the smoothing take. The
/// bands are drawn so that every f₀ ≥ 160 Hz is High and every f₀ ≥ 80 Hz is out of Low
/// (`RangeTable::holds`).
#[test]
fn notes_at_the_budget_boundaries_meet_their_rows_from_either_home() {
    let cases: [(f64, [Range; 2], f64); 4] = [
        (160.0, [Range::Mid, Range::High], 0.085),
        (165.0, [Range::Mid, Range::High], 0.085),
        (169.0, [Range::Mid, Range::High], 0.085),
        (80.0, [Range::Low, Range::Mid], 0.110),
    ];
    for rate in SUPPORTED_RATES {
        let table = RangeTable::new(rate).unwrap();
        let silence = samples(0.05, rate);
        for (hz, homes, budget) in cases {
            let ledger = table.ledger(table.range_for(hz));
            let others = ledger.total_seconds() - ledger.chain_seconds() - ledger.smoothing;
            let allowance = (budget - others) * f64::from(rate);
            for home in homes {
                for (name, generate) in SIGNALS {
                    let worst = std::thread::scope(|scope| {
                        let handles: Vec<_> = [(0, 0), (3, 1), (5, 2), (7, 3)]
                            .into_iter()
                            .map(|(p, o)| {
                                let onset = silence + o * 37;
                                let auto = Selection::Auto(home);
                                scope.spawn(move || {
                                    onset_latency(rate, auto, generate, hz, p, onset).display
                                })
                            })
                            .collect();
                        handles
                            .into_iter()
                            .map(|handle| handle.join().unwrap().unwrap_or(u64::MAX))
                            .max()
                            .unwrap()
                    });
                    let worst = index_to_f64(usize::try_from(worst).unwrap_or(usize::MAX));
                    let total = (worst / f64::from(rate) + others) * 1e3;
                    report(format_args!(
                        "boundary at {rate} Hz, {name} {hz} Hz from home {home:?}: {:.2} ms to the \
                         needle, {total:.1} ms in all (budget {:.0} ms)",
                        worst * 1e3 / f64::from(rate),
                        budget * 1e3
                    ));
                    assert!(
                        worst <= allowance,
                        "{name} {hz} Hz from {home:?} at {rate} Hz: {total:.1} ms against {:.0} ms",
                        budget * 1e3
                    );
                }
            }
        }
    }
}

// ── The selector in the loop ────────────────────────────────────────────────────────────────

/// From the widest range, a steady tone ends in its own range and within the budget there.
#[test]
fn from_home_the_selector_finds_the_range_of_each_note() {
    for rate in SUPPORTED_RATES {
        let table = RangeTable::new(rate).unwrap();
        for hz in [41.2, 82.41, 196.0, 659.26, 1_400.0] {
            for (name, generate) in SIGNALS {
                let mut chain = Tuner::new(rate, Selection::Auto(Range::Low));
                let mut signal = vec![0.0_f32; samples(0.6, rate)];
                generate(&mut signal, hz, rate, 0.5, 0.4);
                let mut last = None;
                let mut arrived: Option<u64> = None;
                for block in signal.chunks(256) {
                    chain.push(block, |event| {
                        if event.range == table.range_for(hz) {
                            arrived.get_or_insert(event.end);
                        } else {
                            arrived = None;
                        }
                        last = Some(*event);
                    });
                }
                let last = last.unwrap();
                let error = last
                    .estimate
                    .map_or(f64::INFINITY, |e| cents(e.frequency_hz, hz));
                let arrived =
                    index_to_f64(usize::try_from(arrived.unwrap_or(u64::MAX)).unwrap_or(0));
                report(format_args!(
                    "selector at {rate} Hz, {name} {hz:7.2} Hz: in {:?} after {:6.1} ms, last \
                     frame {error:+.4} ¢",
                    last.range,
                    arrived * 1e3 / f64::from(rate)
                ));
                assert_eq!(
                    last.range,
                    table.range_for(hz),
                    "{name} {hz} Hz at {rate} Hz"
                );
                assert!(
                    error.abs() <= BUDGET_CENTS,
                    "{name} {hz} Hz at {rate} Hz: {error} ¢"
                );
            }
        }
    }
}

// ── The octave above ────────────────────────────────────────────────────────────────────────

/// A low note with a weak fundamental, as a guitar's low E often is ([`synth::WEAK_FUNDAMENTAL`]).
fn weak_fundamental(out: &mut [f32], f0: f64, rate: u32, amplitude: f64, phase: f64) {
    synth::partials(out, f0, rate, amplitude, phase, &synth::WEAK_FUNDAMENTAL);
}

/// A pinch harmonic: strong second and third partials ([`synth::PINCH_HARMONIC`]).
fn pinch_harmonic(out: &mut [f32], f0: f64, rate: u32, amplitude: f64, phase: f64) {
    synth::partials(out, f0, rate, amplitude, phase, &synth::PINCH_HARMONIC);
}

/// A bass's low B with a weak fundamental ([`synth::WEAK_LOW_B`]).
fn weak_low_b(out: &mut [f32], f0: f64, rate: u32, amplitude: f64, phase: f64) {
    synth::partials(out, f0, rate, amplitude, phase, &synth::WEAK_LOW_B);
}

/// How the first note of an octave-trap case ends.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Ending {
    /// Cut at the onset of the second note.
    Stopped,
    /// Cut, then this many seconds of silence (under the gate's 250 ms hold, so the selector
    /// never goes home in between).
    Gap(f64),
    /// Still ringing under the second note, decaying with this time constant in seconds from the
    /// level it was played at, the second note's peak.
    Ringing(f64),
    /// Ringing as in `Ringing(τ)`, but played this many dB (RMS) below the second note, so that it
    /// is at least that far under it at the onset: the string being tuned is the one just plucked
    /// (`T-003c`'s gated case; `Ringing` is the louder chord, only recorded).
    Under(f64, f64),
}

/// Cents from `hz` to the nearest octave of `true_hz`, in [−600, 600]: all that an `ambiguous
/// octave` frame shows, the letter and the cents without the octave number.
fn pitch_class_cents(hz: f64, true_hz: f64) -> f64 {
    let off = cents(hz, true_hz);
    off - 1_200.0 * (off / 1_200.0).round()
}

/// Whether a frame's octave is known.
fn octave_known(frame: &Frame) -> bool {
    frame.octave == Octave::Known
}

/// The frame as the needle shows it: its estimate at `frequency_display`, and no estimate while the
/// display shows none (`diapason_dsp::smooth`). A held frame (`Frame::held`, two strings ringing)
/// shows the value held, as a clear estimate. The octave flag is the frame's own.
fn displayed(frame: &Frame) -> Frame {
    let estimate = match (frame.estimate, frame.display) {
        (Some(e), Some(hz)) => Some(PitchEstimate {
            frequency_hz: hz,
            ..e
        }),
        (None, Some(hz)) if frame.held => Some(PitchEstimate {
            frequency_hz: hz,
            period_samples: 0.0,
            clarity: 1.0,
        }),
        _ => None,
    };
    Frame { estimate, ..*frame }
}

/// Whether a clear frame shows a note other than `hz`: more than `WRONG_NOTE_CENTS` off it, or,
/// for a frame flagged `ambiguous octave`, off its pitch class by that much.
fn shows_other_than(frame: &Frame, hz: f64) -> bool {
    frame.estimate.is_some_and(|e| {
        let off = if octave_known(frame) {
            cents(e.frequency_hz, hz)
        } else {
            pitch_class_cents(e.frequency_hz, hz)
        };
        off.abs() > WRONG_NOTE_CENTS
    })
}

/// The leap rule's judging point (see `a_leap_with_no_gap_shows_no_wrong_note_once_the_window_holds_only_the_new_one`):
/// a frame of the range playing at the onset is judged once that range's window, filter taps
/// included, lies wholly after the onset; a frame of any range switched into, from the moment the
/// new note's own range would have filled its window.
struct Judge {
    table: RangeTable,
    onset: u64,
    target: Range,
    previous: Option<Range>,
    old: Option<Range>,
}

impl Judge {
    fn new(table: &RangeTable, onset: u64, to: f64) -> Self {
        Self {
            table: *table,
            onset,
            target: table.range_for(to),
            previous: None,
            old: None,
        }
    }

    /// Call on every frame, in order: whether this one is judged.
    fn judged(&mut self, frame: &Frame) -> bool {
        let previous = self.previous.replace(frame.range);
        if frame.end <= self.onset {
            return false;
        }
        self.old = self.old.or(previous);
        let judged = if Some(frame.range) == self.old {
            frame.range
        } else {
            self.target
        };
        frame.end >= self.onset + span(&self.table, judged)
    }
}

/// When a condition began holding for good: reset on every frame where it fails.
fn since(slot: &mut Option<f64>, holds: bool, ms: f64) {
    if !holds {
        *slot = None;
    } else if slot.is_none() {
        *slot = Some(ms);
    }
}

/// What the chain showed after a note change, from the onset of the new note.
#[derive(Debug, Clone, Copy, Default)]
struct Trap {
    /// Judged clear frames ([`Judge`]) that show a note other than the new one
    /// ([`shows_other_than`]).
    wrong: usize,
    /// When the first of them ended, in ms after the onset.
    first_wrong_ms: Option<f64>,
    /// Judged clear frames that show neither the new note nor the old one, octave known: a third
    /// note, which a chord should never show.
    third_known: usize,
    /// The same, flagged `ambiguous octave`, by pitch class: the guard's to prevent.
    third_ambiguous: usize,
    /// Clear frames from the onset on below `LOWEST_FUNDAMENTAL_HZ`: a chord's common period.
    common_period: usize,
    /// **The needle moves:** from the onset to the first frame from which every frame is clear and
    /// within `SETTLED_CENTS` of the new note's pitch class, its octave known or not (the owner's
    /// decision of 2026-10-23: an `ambiguous octave` frame moves the needle).
    needle_ms: Option<f64>,
    /// **The octave is known:** from the onset to the first frame from which every frame is clear,
    /// within `SETTLED_CENTS` of the new note and not flagged ambiguous.
    known_ms: Option<f64>,
    /// **The note arrives:** as `known_ms`, but within `WRONG_NOTE_CENTS`: the right note in the
    /// right octave, whatever its cents. Recorded where the needle's ±5 ¢ is out of reach.
    note_ms: Option<f64>,
    /// Frames from the onset on in a range below the highest one reached since the onset: how
    /// often the chain moved back down.
    fell: usize,
}

/// A note for 0.5 s ending as `ending` says, then `second` for 1.5 s: the signal, and the onset of
/// the second note in samples.
fn trap_signal(
    rate: u32,
    first: (Generator, f64),
    second: (Generator, f64),
    ending: Ending,
) -> (Vec<f32>, usize) {
    let lead = samples(0.5, rate);
    let gap = if let Ending::Gap(seconds) = ending {
        samples(seconds, rate)
    } else {
        0
    };
    let onset = lead + gap;
    let mut signal = vec![0.0_f32; onset + samples(1.5, rate)];
    let mut new_note = vec![0.0_f32; signal.len() - onset];
    (second.0)(&mut new_note, second.1, rate, 0.5, 0.0);
    let (tau, under_db) = match ending {
        Ending::Ringing(tau) => (Some(tau), None),
        Ending::Under(tau, db) => (Some(tau), Some(db)),
        Ending::Stopped | Ending::Gap(_) => (None, None),
    };
    let length = if tau.is_some() { signal.len() } else { lead };
    (first.0)(&mut signal[..length], first.1, rate, 0.5, 0.0);
    if let Some(db) = under_db {
        // RMS `db` below the new note: g² · P(first) = P(second) · 10^(−db/10).
        let gain = (synth::power(&new_note) / synth::power(&signal[..lead])
            * 10_f64.powf(-db / 10.0))
        .sqrt();
        for sample in &mut signal[..length] {
            *sample = to_f32(f64::from(*sample) * gain);
        }
    }
    if let Some(tau) = tau {
        for (j, sample) in signal[onset..].iter_mut().enumerate() {
            let decay = (-index_to_f64(j) / f64::from(rate) / tau).exp();
            *sample = to_f32(f64::from(*sample) * decay);
        }
    }
    for (s, n) in signal[onset..].iter_mut().zip(&new_note) {
        *s += n;
    }
    (signal, onset)
}

/// What a trap showed, on the estimate (`frequency_raw`) and on the needle (`frequency_display`).
#[derive(Debug, Clone, Copy)]
struct Traps {
    raw: Trap,
    display: Trap,
}

impl Traps {
    /// Judged frames showing a wrong note, on the estimate and on the needle: the smoothing must
    /// not undo the guard (`docs/adr/0032`).
    fn wrong(&self) -> (usize, usize) {
        (self.raw.wrong, self.display.wrong)
    }

    /// Frames showing a third note or the chord's common period, on either.
    fn third(&self) -> usize {
        [self.raw, self.display]
            .iter()
            .map(|t| t.third_known + t.third_ambiguous + t.common_period)
            .sum()
    }

    /// §1's total for the needle, in ms: the time the display took to move, which includes the
    /// smoothing, plus the target range's ledger lines that follow the chain but the smoothing.
    fn needle_total_ms(&self, table: &RangeTable, to: f64) -> f64 {
        let ledger = table.ledger(table.range_for(to));
        let others = (ledger.total_seconds() - ledger.chain_seconds() - ledger.smoothing) * 1e3;
        self.display
            .needle_ms
            .map_or(f64::INFINITY, |ms| ms + others)
    }
}

/// [`trap_signal`] through the chain under the selector from `home`, measured from the onset.
fn octave_trap(
    rate: u32,
    home: Range,
    first: (Generator, f64),
    second: (Generator, f64),
    ending: Ending,
) -> Traps {
    let to = second.1;
    let (signal, onset) = trap_signal(rate, first, second, ending);
    let mut tuner = Tuner::new(rate, Selection::Auto(home));
    let onset = u64::try_from(onset).unwrap();
    let ms = |end: u64| index_to_f64(usize::try_from(end - onset).unwrap()) * 1e3 / f64::from(rate);
    let mut judge = Judge::new(tuner.table(), onset, to);
    let (mut raw, mut display) = (Trap::default(), Trap::default());
    let mut highest: Option<Range> = None;
    tuner.push(&signal, |frame| {
        let judged = judge.judged(frame);
        if frame.end <= onset {
            return;
        }
        let at = ms(frame.end);
        let fell = highest.is_some_and(|high| frame.range < high);
        highest = highest.max(Some(frame.range));
        for (trap, frame) in [(&mut raw, *frame), (&mut display, displayed(frame))] {
            trap.fell += usize::from(fell);
            trap.observe(&frame, judged, at, first.1, to);
        }
    });
    Traps { raw, display }
}

impl Trap {
    /// Count one frame from the onset on, `at` ms after it, `judged` by the leap rule ([`Judge`]),
    /// in a change from `from` to `to` hertz.
    fn observe(&mut self, frame: &Frame, judged: bool, at: f64, from: f64, to: f64) {
        if judged && shows_other_than(frame, to) {
            self.wrong += 1;
            self.first_wrong_ms.get_or_insert(at);
            if shows_other_than(frame, from) {
                if octave_known(frame) {
                    self.third_known += 1;
                } else {
                    self.third_ambiguous += 1;
                }
            }
        }
        self.common_period += usize::from(
            frame
                .estimate
                .is_some_and(|e| e.frequency_hz < LOWEST_FUNDAMENTAL_HZ),
        );
        let near = |pitch_class: bool| {
            frame.estimate.is_some_and(|e| {
                let off = if pitch_class {
                    pitch_class_cents(e.frequency_hz, to)
                } else {
                    cents(e.frequency_hz, to)
                };
                off.abs() <= SETTLED_CENTS
            })
        };
        since(&mut self.needle_ms, near(true), at);
        since(&mut self.known_ms, near(false) && octave_known(frame), at);
        let arrived = frame.estimate.is_some() && !shows_other_than(frame, to);
        since(&mut self.note_ms, arrived && octave_known(frame), at);
    }
}

/// `docs/AUDIO_ENGINE.md` §1's fail lines, in ms, for the rows of the notes the traps move to:
/// 80–160 Hz (a low E, in Mid) and bass low B (the Low range).
fn fail_line_ms(target: Range) -> f64 {
    match target {
        Range::Low => 260.0,
        Range::Mid => 150.0,
        Range::High => 120.0,
    }
}

/// What a trap case is held to.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Gate {
    /// No judged wrong frame, on the estimate or on the needle, and the needle's total
    /// ([`Traps::needle_total_ms`]) within §1's fail line.
    FailLine,
    /// No judged wrong frame; the latency is recorded only. The old note rings on, loud, as a
    /// harmonic of the new one (the louder case, `T-003c`'s criteria record only).
    NoWrongFrame,
    /// A chord: the old note rings on, loud, and is no harmonic of the new one. Never a third note:
    /// not the notes' common period, and no frame, known or ambiguous, showing a note that is not
    /// sounding (`octave::REPEATS`). Showing the old note is allowed; the rest is recorded.
    Chord,
    /// A chord, as [`Gate::Chord`], but for at most `raw` frames of the estimate (`frequency_raw`)
    /// and `shown` of the needle showing a third note: `T-014`'s three residuals, each one or two
    /// frames, recorded in its task file and `docs/adr/0033` and held to their measured counts so
    /// they cannot grow.
    ChordCeiling { raw: usize, shown: usize },
    /// **A chord `T-014-consonant-chords` owns** (owner, 2026-10-25: single notes win over chord
    /// rejection): measured and reported, not gated. Holding it cost single notes (a new note's
    /// clarity bar after a locked one slowed notes after a gap and dropped noisy ones).
    Recorded,
}

/// One downward note change into a low note whose fundamental a range playing cannot see.
struct TrapCase {
    name: &'static str,
    first: (Generator, f64),
    second: (Generator, f64),
    ending: Ending,
    gate: Gate,
}

/// A trap case's result, for an assertion's message.
struct Named<'a>(&'a TrapCase, u32, &'a Traps);

impl fmt::Display for Named<'_> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let Self(case, rate, trap) = self;
        write!(f, "{} {:?} at {rate} Hz: {trap:?}", case.name, case.ending)
    }
}

/// **Downward note changes, gated** (`T-003c`): from home Mid, a note is followed by a lower one
/// whose fundamental the range playing cannot see, so it reads a partial. At both rates, with the
/// previous note stopped, after a gap, ringing 12 dB under the new one, or ringing loud:
/// - no judged frame shows a wrong note (an ambiguous one by its pitch class), except in chords,
///   on the estimate or on the needle (`frequency_display`, which must not undo the guard);
/// - stopped, gap and 12 dB under: the needle within §1's fail line once the target range's other
///   ledger lines are added (150 ms for a low E, 260 ms for a bass's E or low B). The figure
///   against the targets (110 and 190 ms) is reported. Low's estimate under a string ringing 12 dB
///   down wanders past ±5 ¢ in single frames (to 6.1 ¢ for a bass E, 8 ¢ for a low B: a
///   three-period window's limit), which kept two cases past the fail line in `T-003c`; the
///   needle's median of five removes them (`T-003f`);
/// - chords never show a third note: not their common period, nor any other note not sounding;
/// - the octave is known within 1 s, except in chords.
#[test]
fn a_downward_change_meets_the_fail_lines_and_never_shows_a_wrong_octave() {
    let e4 = (synth::sawtooth as Generator, 329.63);
    let a2 = (synth::sawtooth as Generator, 110.0_f64);
    let low_e = (weak_fundamental as Generator, 82.41);
    let bass_e = (weak_fundamental as Generator, 41.2);
    let low_b = (weak_low_b as Generator, 30.87);
    let case = |name, first, second, ending, gate| TrapCase {
        name,
        first,
        second,
        ending,
        gate,
    };
    let fixed = [
        case("E4 → low E", e4, low_e, Ending::Stopped, Gate::FailLine),
        case("E4 → low E", e4, low_e, Ending::Gap(0.1), Gate::FailLine),
        case("A2 → bass E", a2, bass_e, Ending::Stopped, Gate::FailLine),
        case("A2 → bass E", a2, bass_e, Ending::Gap(0.1), Gate::FailLine),
        case("A2 → low B", a2, low_b, Ending::Stopped, Gate::FailLine),
        case(
            "A2 → low B",
            a2,
            low_b,
            Ending::Under(1.5, 12.0),
            Gate::FailLine,
        ),
        case(
            "A2 → low B",
            a2,
            low_b,
            Ending::Ringing(1.5),
            Gate::Recorded,
        ),
    ];
    let ringing = [0.6, 1.5, 3.0].into_iter().flat_map(|tau| {
        [
            case(
                "E4 → low E",
                e4,
                low_e,
                Ending::Under(tau, 12.0),
                Gate::FailLine,
            ),
            case(
                "E4 → low E",
                e4,
                low_e,
                Ending::Ringing(tau),
                Gate::NoWrongFrame,
            ),
            case(
                "A2 → bass E",
                a2,
                bass_e,
                Ending::Under(tau, 12.0),
                Gate::FailLine,
            ),
            case("A2 → bass E", a2, bass_e, Ending::Ringing(tau), Gate::Chord),
        ]
    });
    let cases: Vec<TrapCase> = fixed.into_iter().chain(ringing).collect();
    std::thread::scope(|scope| {
        for case in &cases {
            for rate in SUPPORTED_RATES {
                scope.spawn(move || {
                    let traps = octave_trap(rate, Range::Mid, case.first, case.second, case.ending);
                    let (raw, shown) = (traps.raw, traps.display);
                    let table = RangeTable::new(rate).unwrap();
                    let target = table.range_for(case.second.1);
                    let total = traps.needle_total_ms(&table, case.second.1);
                    let (budget, fail) =
                        (target.latency_budget_seconds() * 1e3, fail_line_ms(target));
                    report(format_args!(
                        "octave trap, {} {:?} ({:?}) at {rate} Hz: {:?} judged wrong raw / shown \
                         (first at {:?} ms), third note {} known / {} ambiguous, {} common-period; \
                         needle {:?} ms (raw {:?} ms), total {total:.1} ms (target {budget:.0}, \
                         fails at {fail:.0}); octave known {:?} ms",
                        case.name,
                        case.ending,
                        case.gate,
                        traps.wrong(),
                        shown.first_wrong_ms,
                        shown.third_known,
                        shown.third_ambiguous,
                        shown.common_period,
                        shown.needle_ms,
                        raw.needle_ms,
                        shown.known_ms,
                    ));
                    let what = Named(case, rate, &traps);
                    match case.gate {
                        Gate::Recorded | Gate::ChordCeiling { .. } => {}
                        Gate::Chord => assert_eq!(traps.third(), 0, "{what}"),
                        Gate::NoWrongFrame | Gate::FailLine => {
                            assert_eq!(traps.wrong(), (0, 0), "{what}");
                            assert!(shown.known_ms.is_some_and(|ms| ms <= 1_000.0), "{what}");
                            if case.gate == Gate::FailLine {
                                assert!(total <= fail, "{what}: {total:.1} ms, fails at {fail} ms");
                            }
                        }
                    }
                });
            }
        }
    });
}

/// **A gap the gate's hold spans** (`T-003c`, review round 5): the gate stays open for 250 ms after
/// a note stops, so a shorter gap is no silence to the selector. Its frames find no pitch, and
/// counted as misses they scanned the chain away from the range the next note needs: an A2 (a
/// sine) after an A3 and 0.15 s of silence landed in Low, 153 ms in all. Where the onset falls
/// between frames decides how far a scan gets, so each gap is moved across a Low hop. At both
/// rates: no judged wrong frame, and the needle within §1's fail line.
#[test]
fn a_downward_change_after_a_gap_the_hold_spans_meets_the_fail_line() {
    let a3 = (synth::sawtooth as Generator, 220.0);
    let a1 = (synth::sawtooth as Generator, 55.0);
    let cases = [
        ("A3 → A2", a3, (synth::sine as Generator, 110.0)),
        ("A3 → A2", a3, (weak_fundamental as Generator, 110.0)),
        ("A1 → low B", a1, (synth::sine as Generator, 30.87)),
        ("A1 → low B", a1, (weak_low_b as Generator, 30.87)),
    ];
    std::thread::scope(|scope| {
        for (name, first, second) in cases {
            for gap in [0.15, 0.2] {
                for step in 0..4_u32 {
                    for rate in SUPPORTED_RATES {
                        scope.spawn(move || {
                            let ending = Ending::Gap(gap + f64::from(step) * 0.00125);
                            let traps = octave_trap(rate, Range::Mid, first, second, ending);
                            let table = RangeTable::new(rate).unwrap();
                            let total = traps.needle_total_ms(&table, second.1);
                            let fail = fail_line_ms(table.range_for(second.1));
                            report(format_args!(
                                "after a held gap, {name} {ending:?} at {rate} Hz: {:?} judged \
                                 wrong raw / shown, total {total:.1} ms (fails at {fail:.0})",
                                traps.wrong()
                            ));
                            assert_eq!(
                                traps.wrong(),
                                (0, 0),
                                "{name} {ending:?} at {rate} Hz: {traps:?}"
                            );
                            assert!(
                                total <= fail,
                                "{name} {ending:?} at {rate} Hz: {total:.1} ms, fails at {fail} ms"
                            );
                        });
                    }
                }
            }
        }
    });
}

/// `hz` raised by `cents`.
fn detune(hz: f64, cents: f64) -> f64 {
    hz * 2_f64.powf(cents / 1_200.0)
}

/// **Detuned strings** (`T-003c` round 3): the downward changes and chords of
/// [`a_downward_change_meets_the_fail_lines_and_never_shows_a_wrong_octave`] with both strings
/// detuned, as strings being tuned are: ±30 ¢ either way, and the offsets the review found
/// (A2 +30 ¢ over low B −30 ¢, A2 +15 ¢ or in tune over bass E −30 ¢, and so on). With the old
/// note 12 dB under, no judged frame shows a wrong note and the new note, octave known, arrives
/// within 1 s. E4 ringing loud within 50 ¢ of the fourth harmonic shows no wrong note, and may
/// hold the octave ambiguous. Ringing loud otherwise, it is a chord: recorded only, as
/// `T-014-consonant-chords`'s (owner, 2026-10-25: single notes win over chord rejection; the
/// clarity bar that held these cost new notes after a gap and noisy notes).
#[test]
fn a_detuned_downward_change_or_chord_never_shows_a_wrong_or_third_note() {
    let a2 = synth::sawtooth as Generator;
    let offsets = [
        (30.0, -30.0),
        (-30.0, 30.0),
        (30.0, 30.0),
        (-30.0, -30.0),
        (30.0, -15.0),
        (-15.0, -30.0),
        (15.0, -30.0),
        (0.0, -30.0),
    ];
    let families: [(&str, f64, Generator, f64); 3] = [
        ("A2 → bass E", 110.0, weak_fundamental, 41.2),
        ("A2 → low B", 110.0, weak_low_b, 30.87),
        ("E4 → low E", 329.63, weak_fundamental, 82.41),
    ];
    let endings = [
        Ending::Under(1.5, 12.0),
        Ending::Ringing(1.5),
        Ending::Ringing(3.0),
    ];
    std::thread::scope(|scope| {
        for (name, first, second, to) in families {
            for (d1, d2) in offsets {
                for ending in endings {
                    for rate in SUPPORTED_RATES {
                        scope.spawn(move || {
                            let (from, to) = (detune(first, d1), detune(to, d2));
                            let traps =
                                octave_trap(rate, Range::Mid, (a2, from), (second, to), ending);
                            let trap = traps.raw;
                            let off_harmonic = (d1 - d2).abs() > WRONG_NOTE_CENTS;
                            let chord = matches!(ending, Ending::Ringing(_))
                                && (first < 300.0 || off_harmonic);
                            report(format_args!(
                                "detuned {name} {d1:+} / {d2:+} ¢ {ending:?} at {rate} Hz: {} judged \
                                 wrong, third note {} known / {} ambiguous, {} common-period; \
                                 needle {:?} ms, note {:?} ms",
                                trap.wrong,
                                trap.third_known,
                                trap.third_ambiguous,
                                trap.common_period,
                                trap.needle_ms,
                                trap.note_ms,
                            ));
                            let what = format_args!("{name} {d1:+}/{d2:+} {ending:?} at {rate} Hz");
                            // Detuned chords are `T-014`'s (`Gate::Recorded`): reported above only.
                            if !chord {
                                assert_eq!(traps.wrong(), (0, 0), "{what}: {traps:?}");
                                // A loud, nearly harmonic string may hold the octave ambiguous.
                                assert!(
                                    matches!(ending, Ending::Ringing(_))
                                        || trap.note_ms.is_some_and(|ms| ms <= 1_000.0),
                                    "{what}: {trap:?}"
                                );
                            }
                        });
                    }
                }
            }
        }
    });
}

// ── Two strings ringing at once (`T-014`) ───────────────────────────────────────────────────

/// One `T-014` chord: `first` played, `second` plucked while it rings as `ending` says.
struct ChordCase {
    name: &'static str,
    timbre: &'static str,
    first: (Generator, f64),
    second: (Generator, f64),
    ending: Ending,
    gate: Gate,
}

/// A weak fundamental on both strings of a chord, as [`weak_fundamental`].
const TIMBRES: [(&str, Generator); 3] = [
    ("sine", synth::sine),
    ("sawtooth", synth::sawtooth),
    ("weak", weak_fundamental),
];

/// The chords `T-014` holds and measures, from home Mid, at both rates.
fn chord_cases() -> Vec<ChordCase> {
    let case = |name, timbre, first, second, ending, gate| ChordCase {
        name,
        timbre,
        first,
        second,
        ending,
        gate,
    };
    let mut cases = Vec::new();
    // The three fourths, gated: no third note, loud (τ 1.5 and 3 s) and 6 dB under.
    let fourths = [
        ("A2 → D3", 110.0, 146.83),
        ("D3 → G3", 146.83, 196.0),
        ("B3 → E4", 246.94, 329.63),
    ];
    let loud = [
        Ending::Ringing(1.5),
        Ending::Ringing(3.0),
        Ending::Under(1.5, 6.0),
        Ending::Under(3.0, 6.0),
    ];
    for (name, from, to) in fourths {
        for (timbre_name, timbre) in TIMBRES {
            for ending in loud {
                // Two sines a fourth apart, the old one 6 dB under (`docs/adr/0033`): D3 → G3, one
                // estimate of High's 21 ms after the onset, before any range reads their common
                // period; A2 → D3, the needle 60 ¢ behind the new note's converging estimate for
                // up to two frames as the judge starts, at 47.5 ms.
                let gate = match (name, timbre_name, ending) {
                    ("D3 → G3", "sine", Ending::Under(..)) => {
                        Gate::ChordCeiling { raw: 1, shown: 0 }
                    }
                    ("A2 → D3", "sine", Ending::Under(..)) => {
                        Gate::ChordCeiling { raw: 0, shown: 2 }
                    }
                    _ => Gate::Chord,
                };
                cases.extend([case(
                    name,
                    timbre_name,
                    (timbre, from),
                    (timbre, to),
                    ending,
                    gate,
                )]);
            }
        }
    }
    // The two fifths up, gated as the fourths (`T-021`, `docs/adr/0034`): their common period is
    // half the lower note, the octave guard's ratio. With the old note 6 dB under: the new note's
    // octave below (A2, G3), read before it locks as the old one decays (0.8–1.4 s), never the
    // common period; the octave guard's, as before (single notes win).
    let fifths = [("D3 → A3", 146.83, 220.0), ("G3 → D4", 196.0, 293.66)];
    for (name, from, to) in fifths {
        for (timbre_name, timbre) in TIMBRES {
            for ending in loud {
                let gate = match (name, timbre_name, ending) {
                    ("D3 → A3", "sawtooth", Ending::Under(1.5, _)) => {
                        Gate::ChordCeiling { raw: 6, shown: 4 }
                    }
                    ("D3 → A3", "sine", Ending::Under(1.5, _)) => {
                        Gate::ChordCeiling { raw: 2, shown: 0 }
                    }
                    ("D3 → A3", "weak", Ending::Under(1.5, _)) => {
                        Gate::ChordCeiling { raw: 5, shown: 3 }
                    }
                    ("D3 → A3", "weak", Ending::Under(..)) => {
                        Gate::ChordCeiling { raw: 7, shown: 5 }
                    }
                    ("G3 → D4", "sawtooth", Ending::Under(1.5, _)) => {
                        Gate::ChordCeiling { raw: 4, shown: 4 }
                    }
                    ("G3 → D4", "weak", Ending::Under(1.5, _)) => {
                        Gate::ChordCeiling { raw: 7, shown: 7 }
                    }
                    ("G3 → D4", "weak", Ending::Under(..)) => {
                        Gate::ChordCeiling { raw: 16, shown: 16 }
                    }
                    _ => Gate::Chord,
                };
                cases.extend([case(
                    name,
                    timbre_name,
                    (timbre, from),
                    (timbre, to),
                    ending,
                    gate,
                )]);
            }
        }
    }
    // The other loud chords of `T-003c`'s review, gated: the old note's sub-harmonics.
    let saw = synth::sawtooth as Generator;
    let others = [
        ("G2 → low B", (saw, 98.0), (weak_low_b as Generator, 30.87)),
        (
            "C3 → bass E",
            (saw, 130.81),
            (weak_fundamental as Generator, 41.2),
        ),
        (
            "A2 +60 ¢ → bass E",
            (saw, detune(110.0, 60.0)),
            (weak_fundamental as Generator, 41.2),
        ),
        (
            "A2 +80 ¢ → bass E",
            (saw, detune(110.0, 80.0)),
            (weak_fundamental as Generator, 41.2),
        ),
        (
            "A2 +100 ¢ → bass E",
            (saw, detune(110.0, 100.0)),
            (weak_fundamental as Generator, 41.2),
        ),
        // E3 over a low E: no wrong octave, so no wrong frame at all (both are Es).
        (
            "E3 → low E",
            (saw, 164.81),
            (weak_fundamental as Generator, 82.41),
        ),
    ];
    for (name, first, second) in others {
        for tau in [1.5, 3.0] {
            let gate = match name {
                "E3 → low E" => Gate::NoWrongFrame,
                // One estimate 51 ¢ sharp of the bass E at 1.39 s, at 44.1 kHz, once it has
                // locked: its reading biased by the C3 still ringing, no common period.
                "C3 → bass E" if tau < 3.0 => Gate::ChordCeiling { raw: 1, shown: 0 },
                _ => Gate::Chord,
            };
            cases.extend([case(
                name,
                "sawtooth",
                first,
                second,
                Ending::Ringing(tau),
                gate,
            )]);
        }
    }
    // Measured, not gated (owner, 2026-10-30): a fifth down, major thirds, the fourths the other
    // way round, and the fourths detuned (held out: the rule's margins).
    let measured = [
        ("A3 → D3 (fifth, down)", 220.0, 146.83),
        ("G3 → B3 (third)", 196.0, 246.94),
        ("C4 → E4 (third)", 261.63, 329.63),
        ("D3 → A2 (fourth, down)", 146.83, 110.0),
        ("E4 → B3 (fourth, down)", 329.63, 246.94),
    ];
    for (name, from, to) in measured {
        for ending in [Ending::Ringing(1.5), Ending::Under(1.5, 6.0)] {
            cases.extend([case(
                name,
                "sawtooth",
                (saw, from),
                (saw, to),
                ending,
                Gate::Recorded,
            )]);
        }
    }
    for (name, from, to) in fourths {
        for off in [-45.0, -22.0, -7.0, 7.0, 22.0, 45.0] {
            cases.extend([case(
                name,
                "sawtooth",
                (saw, from),
                (saw, detune(to, off)),
                Ending::Ringing(1.5),
                Gate::Recorded,
            )]);
        }
    }
    cases
}

/// **Two strings ringing at once** (`T-014`, `PRODUCT_SPEC.md` §2: "hold the last confident
/// estimate rather than alternating"). A consonant interval is periodic at the notes' common
/// period, which no periodicity test tells from one note (`docs/adr/0029`). Never a third note:
/// not the common period, and no frame, known or ambiguous, showing a note that is not sounding.
#[test]
fn two_strings_ringing_show_no_third_note() {
    let cases = chord_cases();
    std::thread::scope(|scope| {
        for case in &cases {
            for rate in SUPPORTED_RATES {
                scope.spawn(move || {
                    let traps = octave_trap(rate, Range::Mid, case.first, case.second, case.ending);
                    let (raw, shown) = (traps.raw, traps.display);
                    report(format_args!(
                        "chord {} {:.2} → {:.2} Hz {} {:?} ({:?}) at {rate} Hz: third note {} known / \
                         {} ambiguous / {} common-period raw, {} / {} / {} shown; {} judged wrong \
                         shown; needle {:?} ms, note {:?} ms",
                        case.name,
                        case.first.1,
                        case.second.1,
                        case.timbre,
                        case.ending,
                        case.gate,
                        raw.third_known,
                        raw.third_ambiguous,
                        raw.common_period,
                        shown.third_known,
                        shown.third_ambiguous,
                        shown.common_period,
                        shown.wrong,
                        shown.needle_ms,
                        shown.note_ms,
                    ));
                    let what = format_args!("{} {:?} at {rate} Hz: {traps:?}", case.name, case.ending);
                    let third = |t: &Trap| t.third_known + t.third_ambiguous + t.common_period;
                    match case.gate {
                        Gate::Chord => assert_eq!(traps.third(), 0, "{what}"),
                        Gate::ChordCeiling { raw, shown } => {
                            assert!(third(&traps.raw) <= raw, "{what}");
                            assert!(third(&traps.display) <= shown, "{what}");
                        }
                        Gate::NoWrongFrame => assert_eq!(traps.wrong(), (0, 0), "{what}"),
                        Gate::FailLine | Gate::Recorded => {}
                    }
                });
            }
        }
    });
}

/// **The hold lets go** (`docs/adr/0033`): an A2, then a D3 over it (a chord, held), then D3 alone,
/// then A2 alone again, then silence and A2 once more, half a second each with no gap but the
/// silence. In the last 300 ms of every segment after the chord, no frame is held, and every
/// frame the needle shows is the note playing: the chord released when the old string stopped,
/// stayed released when the old note came back, and the gate closing left nothing behind.
#[test]
fn the_hold_of_two_strings_lets_go() {
    let a2 = 110.0;
    let d3 = 146.83;
    for (name, timbre) in [
        ("sawtooth", synth::sawtooth as Generator),
        ("weak", weak_fundamental),
    ] {
        for rate in SUPPORTED_RATES {
            let half = samples(0.5, rate);
            let mut signal = vec![0.0_f32; 6 * half];
            let mut note = vec![0.0_f32; half];
            // (segment, frequencies sounding in it)
            let plan: [(usize, &[f64]); 6] = [
                (0, &[a2]),
                (1, &[a2, d3]),
                (2, &[d3]),
                (3, &[a2]),
                (4, &[]),
                (5, &[a2]),
            ];
            for (segment, notes) in plan {
                for &hz in notes {
                    timbre(&mut note, hz, rate, 0.25, 0.0);
                    for (s, n) in signal[segment * half..][..half].iter_mut().zip(&note) {
                        *s += n;
                    }
                }
            }
            let mut tuner = Tuner::new(rate, Selection::Auto(Range::Mid));
            let (mut held, mut wrong, mut chord_held) = ([0_usize; 6], [0_usize; 6], 0);
            let tail = u64::try_from(samples(0.3, rate)).unwrap();
            let half = u64::try_from(half).unwrap();
            tuner.push(&signal, |frame| {
                let segment = usize::try_from(frame.end.saturating_sub(1) / half).unwrap();
                chord_held += usize::from(segment == 1 && frame.held);
                let Some(&(_, notes)) = plan.get(segment) else {
                    return;
                };
                if frame.end < (u64::try_from(segment).unwrap() + 1) * half - tail {
                    return;
                }
                held[segment] += usize::from(frame.held);
                let expected = notes.first().copied();
                wrong[segment] += usize::from(frame.display.is_some_and(|hz| {
                    expected.is_none_or(|e| pitch_class_cents(hz, e).abs() > WRONG_NOTE_CENTS)
                }));
            });
            report(format_args!(
                "the hold lets go, {name} at {rate} Hz: {chord_held} held in the chord; held \
                 {held:?}, wrong {wrong:?} in each segment's last 300 ms"
            ));
            // Steady and level, the weak pair reads as D3's octave below, ambiguous, which needs no
            // hold; the sawtooths' common period does.
            assert!(
                name != "sawtooth" || chord_held > 0,
                "{name} at {rate} Hz: the chord was never held"
            );
            assert_eq!(
                held[2..],
                [0; 4],
                "{name} at {rate} Hz: held after the chord"
            );
            assert_eq!(
                wrong[2..],
                [0; 4],
                "{name} at {rate} Hz: a wrong needle after the chord"
            );
        }
    }
}

/// How two strings are struck together.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Strum {
    /// At the same instant and level.
    Together,
    /// The higher string this many seconds after the lower, as a downstroke across them.
    Staggered(f64),
    /// Together, the lower string this many dB under the higher.
    Under(f64),
}

/// Two strings struck together from silence, as a strum across them: the signal and the onset.
fn strum_signal(
    rate: u32,
    timbre: Generator,
    notes: (f64, f64),
    strum: Strum,
) -> (Vec<f32>, usize) {
    let onset = samples(0.5, rate);
    let mut signal = vec![0.0_f32; onset + samples(1.5, rate)];
    let (delay, low_gain) = match strum {
        Strum::Together => (0, 1.0),
        Strum::Staggered(seconds) => (samples(seconds, rate), 1.0),
        Strum::Under(db) => (0, 10_f64.powf(-db / 20.0)),
    };
    for (hz, start, gain) in [(notes.0, onset, low_gain), (notes.1, onset + delay, 1.0)] {
        let mut note = vec![0.0_f32; signal.len() - start];
        timbre(&mut note, hz, rate, 0.25 * gain, 0.0);
        for (s, n) in signal[start..].iter_mut().zip(&note) {
            *s += n;
        }
    }
    (signal, onset)
}

/// **Two strings struck together from silence** (`T-021`, `docs/adr/0034`): no note has locked to
/// hold, so nothing is shown while both ring (owner, 2026-10-31), and never a third note. The two
/// fifths, D3 + A3 and G3 + D4, are measured only: their common period sounds the 2f and 3f of a
/// string's attack with a weak fundamental, and is not told from one (`docs/adr/0034`). Judged
/// frames (the leap rule, [`Judge`]) showing neither string, by pitch class when ambiguous, and
/// clear frames at the common period, on the estimate and on the needle. The lower string 6 dB under
/// is gated too (`T-023`). Held out, measured only: the higher string 20 ms after the lower.
#[test]
fn two_strings_struck_together_from_silence_show_no_third_note() {
    let pairs = [
        ("A2 + D3", 110.0, 146.83),
        ("D3 + G3", 146.83, 196.0),
        ("B3 + E4", 246.94, 329.63),
        ("G3 + B3", 196.0, 246.94),
        ("D3 + A3", 146.83, 220.0),
        ("G3 + D4", 196.0, 293.66),
    ];
    std::thread::scope(|scope| {
        for (name, low, high) in pairs {
            for (timbre_name, timbre) in TIMBRES {
                for strum in [Strum::Together, Strum::Staggered(0.02), Strum::Under(6.0)] {
                    for rate in SUPPORTED_RATES {
                        scope.spawn(move || {
                        let (signal, onset) = strum_signal(rate, timbre, (low, high), strum);
                        let mut tuner = Tuner::new(rate, Selection::Auto(Range::Mid));
                        let onset = u64::try_from(onset).unwrap();
                        let mut judge = Judge::new(tuner.table(), onset, high);
                        let (mut third, mut common, mut frames) = ([0_usize; 2], [0_usize; 2], 0);
                        tuner.push(&signal, |frame| {
                            let judged = judge.judged(frame);
                            if frame.end <= onset {
                                return;
                            }
                            for (i, frame) in [*frame, displayed(frame)].iter().enumerate() {
                                let neither =
                                    shows_other_than(frame, low) && shows_other_than(frame, high);
                                third[i] += usize::from(judged && neither);
                                common[i] += usize::from(
                                    frame
                                        .estimate
                                        .is_some_and(|e| e.frequency_hz < LOWEST_FUNDAMENTAL_HZ),
                                );
                            }
                            frames += usize::from(judged);
                        });
                        report(format_args!(
                            "strum {name} ({timbre_name}) {strum:?} at {rate} Hz: third note {} \
                             raw / {} shown, {} / {} common-period, of {frames} judged frames",
                            third[0], third[1], common[0], common[1],
                        ));
                        if matches!(strum, Strum::Staggered(_)) || name.ends_with("A3") || name.ends_with("D4") {
                            return;
                        }
                        // The frames before the test can decide (`docs/adr/0034`): the window's
                        // tail still holds the silence before the onset, and single notes win.
                        let ceiling = match (name, timbre_name, strum) {
                            ("A2 + D3", "sawtooth", Strum::Together) => [5, 3],
                            ("D3 + G3", "sawtooth", Strum::Together) => [3, 1],
                            ("D3 + G3", "sine", Strum::Together) => [1, 1],
                            ("G3 + B3", "sine", Strum::Together) => [3, 2],
                            ("D3 + G3", "sine", Strum::Under(_)) => [4, 3],
                            ("B3 + E4", "sine", Strum::Under(_)) => [1, 0],
                            ("G3 + B3", "sine", Strum::Under(_)) => [3, 1],
                            ("G3 + B3", "weak", Strum::Under(_)) => [5, 5],
                            _ => [0, 0],
                        };
                        let what = format_args!("strum {name} ({timbre_name}) {strum:?} at {rate} Hz");
                        assert!(third[0] <= ceiling[0] && third[1] <= ceiling[1], "{what}: {third:?}");
                        assert_eq!(common, [0, 0], "{what}");
                    });
                    }
                }
            }
        }
    });
}

/// Partials 2–8 of a sawtooth, with no fundamental: a phone microphone's high-pass at its worst
/// under a low string (`docs/adr/0034`).
const NO_FUNDAMENTAL: [f64; 8] = [0.0, 0.5, 1.0 / 3.0, 0.25, 0.2, 1.0 / 6.0, 1.0 / 7.0, 0.125];

fn no_fundamental(out: &mut [f32], f0: f64, rate: u32, amplitude: f64, phase: f64) {
    synth::partials(out, f0, rate, amplitude, phase, &NO_FUNDAMENTAL);
}

/// **A string whose fundamental the microphone removed is still one string** (`docs/adr/0034`).
/// From silence nothing is suspected against a note, so every reading must explain itself: a low
/// E, an A2 and a D3 with no partial at f₀, from home Mid, show no wrong frame, on the estimate
/// or on the needle, and the needle moves within §1's fail line.
#[test]
fn a_string_with_no_fundamental_is_shown_from_silence() {
    for rate in SUPPORTED_RATES {
        let table = RangeTable::new(rate).unwrap();
        for hz in [82.41, 110.0, 146.83] {
            let traps = octave_trap(
                rate,
                Range::Mid,
                (silence, 0.0),
                (no_fundamental, hz),
                Ending::Stopped,
            );
            let total = traps.needle_total_ms(&table, hz);
            let fail = fail_line_ms(table.range_for(hz));
            report(format_args!(
                "no fundamental, {hz} Hz at {rate} Hz from home Mid: {:?} judged wrong raw / \
                 shown, needle {:?} ms, total {total:.1} ms (fails at {fail:.0})",
                traps.wrong(),
                traps.display.needle_ms,
            ));
            assert_eq!(traps.wrong(), (0, 0), "{hz} Hz at {rate} Hz: {traps:?}");
            assert!(total <= fail, "{hz} Hz at {rate} Hz: {total:.1} ms");
        }
    }
}

/// **A note after a strum is shown, though the gate never closes** (`docs/adr/0034`, review). D3
/// and A3 struck together ring 0.8 s, then, with no gap, a single note: a low B, a bass E, an A1,
/// a low E, an A2 or an A3, sawtooth or sine, from home Mid, and in Low and Mid fixed by hand for
/// the notes they hold. The
/// strum's latch must let go: the needle reaches the note within its range's fail line, and no
/// frame from 300 ms on shows nothing. A low B, which no range tests at 2τ, cannot lock to
/// release it.
#[test]
fn a_note_after_a_strum_is_shown_though_the_gate_never_closes() {
    let selections = [
        Selection::Auto(Range::Mid),
        Selection::Fixed(Range::Low),
        Selection::Fixed(Range::Mid),
    ];
    for rate in SUPPORTED_RATES {
        let table = RangeTable::new(rate).unwrap();
        for (name, generate) in SIGNALS {
            for selection in selections {
                for next in [30.87, 41.2, 55.0, 82.41, 110.0, 220.0] {
                    // A range fixed by hand is asked only for the notes it holds.
                    if let Selection::Fixed(range) = selection
                        && !table.holds(range, next)
                    {
                        continue;
                    }
                    let (onset, cut) = (samples(0.5, rate), samples(1.3, rate));
                    let mut signal = vec![0.0_f32; cut + samples(2.0, rate)];
                    let mut a3 = vec![0.0_f32; cut - onset];
                    generate(&mut signal[onset..cut], 146.83, rate, 0.25, 0.0);
                    generate(&mut a3, 220.0, rate, 0.25, 0.0);
                    for (s, a) in signal[onset..cut].iter_mut().zip(&a3) {
                        *s += a;
                    }
                    generate(&mut signal[cut..], next, rate, 0.4, 0.0);
                    let cut = u64::try_from(cut).unwrap();
                    let late = u64::try_from(samples(0.3, rate)).unwrap();
                    let (mut needle, mut blank) = (None, 0);
                    let mut tuner = Tuner::new(rate, selection);
                    tuner.push(&signal, |frame| {
                        if frame.end <= cut {
                            return;
                        }
                        let ms = index_to_f64(usize::try_from(frame.end - cut).unwrap()) * 1e3
                            / f64::from(rate);
                        if frame
                            .display
                            .is_some_and(|hz| cents(hz, next).abs() <= WRONG_NOTE_CENTS)
                        {
                            needle.get_or_insert(ms);
                        }
                        blank += usize::from(frame.end - cut >= late && frame.display.is_none());
                    });
                    let fail = fail_line_ms(table.range_for(next));
                    let what =
                        format_args!("{name} {next} Hz after a strum, {selection:?}, {rate} Hz");
                    report(format_args!(
                        "{what}: needle {needle:?} ms, {blank} blank late"
                    ));
                    assert!(needle.is_some_and(|ms| ms <= fail), "{what}: {needle:?}");
                    assert_eq!(blank, 0, "{what}");
                }
            }
        }
    }
}

/// Partials 1–7 of a square wave, the odd ones only, and of a tone whose third partial is missing:
/// timbres whose 2f and 3f differ, unlike a sine's or a sawtooth's (`docs/adr/0034`, review).
const ODD_ONLY: [f64; 7] = [1.0, 0.0, 1.0 / 3.0, 0.0, 0.2, 0.0, 1.0 / 7.0];
const NO_THIRD: [f64; 7] = [1.0, 0.5, 0.0, 0.25, 0.2, 0.0, 1.0 / 7.0];

fn odd_only(out: &mut [f32], f0: f64, rate: u32, amplitude: f64, phase: f64) {
    synth::partials(out, f0, rate, amplitude, phase, &ODD_ONLY);
}

fn no_third(out: &mut [f32], f0: f64, rate: u32, amplitude: f64, phase: f64) {
    synth::partials(out, f0, rate, amplitude, phase, &NO_THIRD);
}

/// **High fixed by hand never takes a note for a strum** (`docs/adr/0034`, review). Below 213 Hz
/// High's window resolves no fundamental, and no lower range runs to: the struck-together test
/// rejects nothing there, whatever the timbre. Notes of 164.81–207.65 Hz from silence show on
/// every frame from 50 ms on (a violin's pizzicato G3 lost half its frames to it).
#[test]
fn high_fixed_by_hand_shows_every_timbre_below_its_octave_test() {
    let timbres: [(&str, Generator); 2] = [("odd only", odd_only), ("no third", no_third)];
    for rate in SUPPORTED_RATES {
        for (name, generate) in timbres {
            for hz in [164.81, 174.61, 185.0, 196.0, 207.65] {
                let onset = samples(0.5, rate);
                let mut signal = vec![0.0_f32; onset + samples(1.5, rate)];
                generate(&mut signal[onset..], hz, rate, 0.25, 0.0);
                let after = u64::try_from(onset + samples(0.05, rate)).unwrap();
                let (mut frames, mut shown) = (0, 0);
                let mut tuner = Tuner::new(rate, Selection::Fixed(Range::High));
                tuner.push(&signal, |frame| {
                    if frame.end >= after {
                        frames += 1;
                        shown += usize::from(
                            frame
                                .display
                                .is_some_and(|d| cents(d, hz).abs() <= WRONG_NOTE_CENTS),
                        );
                    }
                });
                report(format_args!(
                    "High fixed, {name} {hz} Hz at {rate} Hz: {shown} of {frames} frames shown"
                ));
                assert!(
                    frames > 500 && shown == frames,
                    "{name} {hz} Hz at {rate} Hz: {shown} of {frames}"
                );
            }
        }
    }
}

/// Half a second of nothing before a note: the gate stays closed and the selector at home.
fn silence(out: &mut [f32], _: f64, _: u32, _: f64, _: f64) {
    out.fill(0.0);
}

/// **`ambiguous octave`, a flag and not a guess** (`docs/adr/0029`). From silence, a note whose
/// range cannot see the octave below (High below 213.8 Hz, Mid from 56.6 to 100.4 Hz) is shown
/// flagged ambiguous, never with a wrong octave, until a lower range that sees the octave below
/// reads the note itself; that takes at most the verifier's span and two of its hops after the
/// needle moves. A note its range can test is known from the needle's first frame.
#[test]
fn an_octave_the_range_cannot_test_is_ambiguous_until_a_lower_range_reads_the_note() {
    let saw = synth::sawtooth as Generator;
    let cases: [(Range, Generator, f64, Option<Range>); 6] = [
        (Range::High, saw, 196.0, Some(Range::Mid)),
        (Range::High, saw, 164.82, Some(Range::Mid)),
        (Range::Mid, saw, 82.41, Some(Range::Low)),
        (Range::Mid, weak_fundamental, 82.41, Some(Range::Low)),
        (Range::Mid, saw, 110.0, None),
        (Range::High, saw, 329.63, None),
    ];
    for rate in SUPPORTED_RATES {
        let table = RangeTable::new(rate).unwrap();
        for (home, generate, hz, verifier) in cases {
            let traps = octave_trap(rate, home, (silence, 0.0), (generate, hz), Ending::Stopped);
            let trap = traps.raw;
            let (needle, known) = (trap.needle_ms.unwrap(), trap.known_ms.unwrap());
            let bound = verifier.map_or(0.0, |range| {
                let samples =
                    span(&table, range) + 2 * u64::try_from(input_hop(&table, range)).unwrap();
                index_to_f64(usize::try_from(samples).unwrap()) * 1e3 / f64::from(rate)
            });
            report(format_args!(
                "ambiguous octave at {rate} Hz, {hz} Hz from home {home:?}: needle {needle:.1} ms, \
                 octave known {known:.1} ms (bound {:.1} ms), {} wrong",
                needle + bound,
                trap.wrong,
            ));
            assert_eq!(traps.wrong(), (0, 0), "{hz} Hz at {rate} Hz: {traps:?}");
            // The flag reaches the needle: shown, and ambiguous, before the octave is known.
            let shown = traps.display;
            assert!(
                shown.known_ms.is_some()
                    && (verifier.is_none() || shown.known_ms > shown.needle_ms),
                "{hz} Hz at {rate} Hz: {shown:?}"
            );
            assert!(
                known <= needle + bound + 1e-9,
                "{hz} Hz at {rate} Hz: known {known:.1} ms, bound {:.1} ms",
                needle + bound
            );
            if verifier.is_some() {
                assert!(
                    known > needle,
                    "{hz} Hz at {rate} Hz: never ambiguous, {trap:?}"
                );
            }
        }
    }
}

/// **The case that is ambiguous by nature, decided** (`docs/adr/0029`): a note an octave above a
/// string still ringing. The lower string rings (τ 1.5 s) 10 or 12 dB under the one plucked an
/// octave above it, E2/E3, A2/A3, B2/B3, D3/D4, G3/G4 and A3/A4, home Mid. A range that sees both reads
/// the lower one as often as the upper: it is shown ambiguous (letter and cents), never with its
/// own octave, judged from the onset as the leap rule judges. The chain never moves back down to
/// it, whether a verifier or the current range reads it (`T-003b`'s patience did after 250 ms), and
/// the upper note's octave is known once the lower string has faded. Where the lower string is the
/// louder, the range that sees both shows it (recorded).
#[test]
fn the_octave_above_a_still_ringing_string_stays_ambiguous_and_never_moves_down() {
    let saw = synth::sawtooth as Generator;
    let lower = [82.41, 110.0, 123.47, 146.83, 196.0, 220.0];
    let cases: Vec<(f64, Ending)> = lower
        .into_iter()
        .flat_map(|hz| [10.0, 12.0].map(|db| (hz, Ending::Under(1.5, db))))
        .chain([(82.41, Ending::Ringing(1.5))])
        .collect();
    std::thread::scope(|scope| {
        for &(hz, ending) in &cases {
            for rate in SUPPORTED_RATES {
                scope.spawn(move || {
                    let traps = octave_trap(rate, Range::Mid, (saw, hz), (saw, 2.0 * hz), ending);
                    let trap = traps.raw;
                    report(format_args!(
                        "octave above a ringing {hz} Hz at {rate} Hz, {ending:?}: {} judged wrong \
                         (first at {:?} ms), needle {:?} ms, octave known {:?} ms, {} frames back \
                         down",
                        trap.wrong, trap.first_wrong_ms, trap.needle_ms, trap.known_ms, trap.fell
                    ));
                    assert_eq!(
                        (trap.wrong, traps.display.wrong, trap.fell),
                        (0, 0, 0),
                        "{hz} Hz, {ending:?}, {rate} Hz: {traps:?}"
                    );
                    if matches!(ending, Ending::Under(..)) {
                        assert_eq!(
                            (trap.wrong, trap.fell),
                            (0, 0),
                            "{hz} Hz, {ending:?}, {rate} Hz: {trap:?}"
                        );
                        assert!(
                            trap.known_ms.is_some(),
                            "{hz} Hz, {ending:?}, {rate} Hz: {trap:?}"
                        );
                    }
                });
            }
        }
    });
}

// ── A high note over a tone at a third of it ────────────────────────────────────────────────

/// A ukulele's G4 (`fixtures/audio/ukulele_g4.wav`, `T-020`).
const G4_HZ: f64 = 392.0;

/// Partials 1–3 of that G4 late in its decay, the third almost as strong as the first (−2 and
/// 0 dB at 1.1–1.25 s), and a gentler spectrum.
const G4_SPECTRA: [[f64; 3]; 2] = [[1.0, 0.18, 0.9], [1.0, 0.3, 0.5]];

/// The tone below the recorded G4, in dB under its first partial: 134.8 Hz, the body's, 54 ¢ above
/// G4/3, 11 dB down at 1.1–1.25 s.
const BODY_DB: f64 = -11.0;

/// `levels` of [`G4_HZ`], a tone near G4/3 ([`BODY_DB`], `body_cents` above it) and, if `c4_db`,
/// the C4 string ringing in sympathy that many dB under the first partial (G4's second partial
/// is its third): the three are periodic, or nearly, at G4/3. For 1.5 s, from silence.
fn over_a_third(rate: u32, levels: &[f64], body_cents: f64, c4_db: Option<f64>) -> Vec<f32> {
    let length = samples(1.5, rate);
    let mut signal = vec![0.0_f32; length];
    synth::partials(&mut signal, G4_HZ, rate, 0.5, 0.0, levels);
    // `partials` scales the levels to sum to its amplitude; the first partial's is its share.
    let first = 0.5 * levels.first().copied().unwrap_or(0.0) / levels.iter().sum::<f64>();
    let mut tone = vec![0.0_f32; length];
    let mut add = |hz: f64, db: f64, phase: f64| {
        synth::sine(&mut tone, hz, rate, first * 10_f64.powf(db / 20.0), phase);
        for (sample, added) in signal.iter_mut().zip(&tone) {
            *sample += *added;
        }
    };
    add(detune(G4_HZ / 3.0, body_cents), BODY_DB, 0.3);
    if let Some(db) = c4_db {
        add(2.0 * G4_HZ / 3.0, db, 1.1);
    }
    signal
}

/// **A high note never hands down to a tone at a third of it** (`T-020`, `docs/adr/0031`). A G4
/// over a tone near G4/3 (the body's, 11 dB down, in tune with G4/3 or 30 or 54 ¢ sharp of it), with
/// or without a C4 ringing in sympathy 20 dB down, from home High. Mid, the verifier, reads their
/// near-common period, ~130.7 Hz (clarity 0.85–0.9 on the recording). As G4 is 3 × 130.7 Hz, the
/// chain took it for a fundamental High could not see, and showed a C3, octave known, in every Mid
/// frame: in 20 of these 24 cases, up to 577 frames; 20 frames on the recording. High sees 130.7 Hz
/// and reads G4, so it is no hidden fundamental: no judged frame shows another note, none leaves
/// High, and G4 is shown known. A G4 that is a bare sine, or a tone 6 dB down, is a chord High
/// itself reads at the common period: `T-014`'s.
#[test]
fn a_high_note_over_a_tone_at_a_third_of_it_never_hands_down_to_that_tone() {
    std::thread::scope(|scope| {
        for levels in &G4_SPECTRA {
            for body_cents in [0.0, 30.0, 54.0] {
                for c4_db in [None, Some(-20.0)] {
                    for rate in SUPPORTED_RATES {
                        scope.spawn(move || {
                            let signal = over_a_third(rate, levels, body_cents, c4_db);
                            let mut tuner = Tuner::new(rate, Selection::Auto(Range::High));
                            let mut judge = Judge::new(tuner.table(), 0, G4_HZ);
                            let (mut wrong, mut lower, mut known) = (0, 0, 0);
                            let (mut first_known, mut settled) = (None, None);
                            tuner.push(&signal, |frame| {
                                let at = index_to_f64(usize::try_from(frame.end).unwrap()) * 1e3
                                    / f64::from(rate);
                                let shown = frame.estimate.is_some() && octave_known(frame);
                                if shown {
                                    first_known.get_or_insert(at);
                                }
                                since(&mut settled, shown, at);
                                if !judge.judged(frame) {
                                    return;
                                }
                                wrong += usize::from(shows_other_than(frame, G4_HZ));
                                lower += usize::from(frame.range != Range::High);
                                known += usize::from(shown);
                            });
                            let what = format_args!(
                                "G4 {levels:?} over G4/3 {body_cents:+} ¢, C4 {c4_db:?} dB, at \
                                 {rate} Hz"
                            );
                            report(format_args!(
                                "{what}: {wrong} judged wrong, {lower} frames below High, \
                                 {known} known, first {first_known:?} ms, settled {settled:?} ms"
                            ));
                            assert_eq!((wrong, lower), (0, 0), "{what}");
                            // Known within High's fail line; for the recording's spectrum, for
                            // good. Under the gentler one with a C4, High's pick flips to G4/2 and
                            // the guard's bridge holds G, ambiguous, through much of the note.
                            let line = fail_line_ms(Range::High);
                            assert!(first_known.is_some_and(|ms| ms <= line), "{what}");
                            if *levels == G4_SPECTRA[0] {
                                assert!(settled.is_some_and(|ms| ms <= line), "{what}");
                            }
                        });
                    }
                }
            }
        }
    });
}

fn weak_odd(out: &mut [f32], f0: f64, rate: u32, amplitude: f64, phase: f64) {
    synth::partials(out, f0, rate, amplitude, phase, &synth::WEAK_ODD);
}

/// What a steady note from silence showed of its octave, in ms after the onset.
#[derive(Debug, Default)]
struct OctavesKnown {
    /// Frames with another note or octave shown as known, on the estimate or the needle.
    wrong: usize,
    /// The last of them.
    last_wrong_ms: Option<f64>,
    /// The first frame with the note's own octave known.
    first_ms: Option<f64>,
    /// Whether every frame of the last quarter second had it known.
    settled: bool,
}

fn octaves_known(rate: u32, home: Range, generate: Generator, hz: f64) -> OctavesKnown {
    let onset = samples(0.5, rate);
    let mut signal = vec![0.0_f32; onset + samples(1.5, rate)];
    generate(&mut signal[onset..], hz, rate, 0.25, 0.0);
    let mut result = OctavesKnown {
        settled: true,
        ..OctavesKnown::default()
    };
    let mut tuner = Tuner::new(rate, Selection::Auto(home));
    tuner.push(&signal, |frame| {
        let end = index_to_f64(usize::try_from(frame.end).unwrap());
        let ms = (end - index_to_f64(onset)) * 1e3 / f64::from(rate);
        let known = frame.octave == Octave::Known;
        let off = |shown: f64| cents(shown, hz).abs() > WRONG_NOTE_CENTS;
        let estimate = frame.estimate.map(|e| e.frequency_hz);
        if known && (estimate.is_some_and(off) || frame.display.is_some_and(off)) {
            result.wrong += 1;
            result.last_wrong_ms = Some(ms);
        }
        let right = known && estimate.is_some_and(|shown| !off(shown));
        if right {
            result.first_ms.get_or_insert(ms);
        }
        result.settled &= right || ms <= 1_250.0;
    });
    result
}

/// **A string whose odd partials are weak never shows the octave above as known** (`T-035`,
/// `docs/adr/0038`). A real low E through a phone has them under 5 % of its energy, so `Mpm` takes
/// half its period, in a range that sees the whole of it too: Mid sent it to High as an E3, and
/// then vouched for that E3, for as long as the note rang. From every home, at both rates, no frame
/// shows it so, and the string itself is known by the time Low can test it. From 107 Hz up High sees
/// the string, and reads it an octave up until its window fills ([`ONSET_MS`]): recorded, 6 frames
/// at most, where there were 22 to 65 ms.
#[test]
fn a_string_with_weak_odd_partials_never_shows_the_octave_above_as_known() {
    for_each_home(&[82.41, 98.0, 110.0, 123.47, 146.83], |rate, home, hz| {
        let what = format_args!("weak odd partials {hz} Hz at {rate} Hz from home {home:?}");
        let seen = octaves_known(rate, home, weak_odd, hz);
        report(format_args!("{what}: {seen:?}"));
        if hz < 107.0 {
            assert_eq!(seen.wrong, 0, "{what}: {seen:?}");
        }
        assert_known_after_the_onset(&seen, what);
    });
}

/// High's window and a hop or two: before it fills, a frame holds part of a note, and may misread it.
const ONSET_MS: f64 = 25.0;

fn assert_known_after_the_onset(seen: &OctavesKnown, what: std::fmt::Arguments<'_>) {
    let quiet = seen.last_wrong_ms.is_none_or(|ms| ms <= ONSET_MS);
    let known = seen.first_ms.is_some_and(|ms| ms <= 250.0);
    assert!(quiet && known && seen.settled, "{what}: {seen:?}");
}

/// The other side of the rule above: a note that *is* the octave is never taken down to the one below.
#[test]
fn a_real_octave_is_not_taken_for_the_string_below_it() {
    for generate in [synth::sawtooth as Generator, weak_fundamental] {
        for_each_home(&[164.82, 196.0, 220.0, 246.94, 293.66], |rate, home, hz| {
            let what = format_args!("a real {hz} Hz at {rate} Hz from home {home:?}");
            let seen = octaves_known(rate, home, generate, hz);
            report(format_args!("{what}: {seen:?}"));
            assert_known_after_the_onset(&seen, what);
        });
    }
}

/// `check` for each of `notes`, from every home range at both rates, a thread each.
fn for_each_home(notes: &[f64], check: impl Fn(u32, Range, f64) + Copy + Send) {
    std::thread::scope(|scope| {
        for &hz in notes {
            for rate in SUPPORTED_RATES {
                for home in Range::ALL {
                    scope.spawn(move || check(rate, home, hz));
                }
            }
        }
    });
}

/// **Half of a pitch the range sees can still be its hidden fundamental** (`docs/adr/0031`). A
/// note at 107–150 Hz with weak odd partials, from home High, reads 2f₀ there, with its octave
/// known, until Mid, the verifier, reads f₀ twice and moves the chain. Limiting moves to pitches
/// High cannot see left 2f₀ on screen for the whole note (521–593 frames); the rule spares half.
/// The right note, octave known, arrives within High's fail line. Its first judged frames were
/// wrong, 16 or 17 of them, until `docs/adr/0038`: at most two now.
#[test]
fn a_note_with_weak_odd_partials_reaches_its_octave_from_high() {
    for rate in SUPPORTED_RATES {
        std::thread::scope(|scope| {
            for hz in [107.3, 110.0, 123.47, 146.83, 150.0] {
                scope.spawn(move || {
                    let second = (weak_odd as Generator, hz);
                    let trap =
                        octave_trap(rate, Range::High, (silence, 0.0), second, Ending::Stopped).raw;
                    report(format_args!(
                        "weak odd partials {hz} Hz at {rate} Hz from home High: {} wrong, note \
                         {:?} ms",
                        trap.wrong, trap.note_ms
                    ));
                    assert!(
                        trap.wrong <= 2
                            && trap
                                .note_ms
                                .is_some_and(|ms| ms <= fail_line_ms(Range::High)),
                        "{hz} Hz at {rate} Hz: {trap:?}"
                    );
                });
            }
        });
    }
}

/// A pinch harmonic (strong second and third partials) and a bass's low B with a weak fundamental
/// (`synth::PINCH_HARMONIC`, `synth::WEAK_LOW_B`), from silence and from every home: no judged
/// frame shows a wrong octave, and the right note, octave known, arrives within 1 s.
#[test]
fn pinch_harmonics_and_a_weak_low_b_show_no_wrong_octave_from_any_home() {
    let notes: [(&str, Generator, f64); 5] = [
        ("pinch", pinch_harmonic, 82.41),
        ("pinch", pinch_harmonic, 110.0),
        ("pinch", pinch_harmonic, 196.0),
        ("pinch", pinch_harmonic, 329.63),
        ("low B", weak_low_b, 30.87),
    ];
    for rate in SUPPORTED_RATES {
        std::thread::scope(|scope| {
            for (name, generate, hz) in notes {
                for home in Range::ALL {
                    scope.spawn(move || {
                        let second = (generate, hz);
                        let traps =
                            octave_trap(rate, home, (silence, 0.0), second, Ending::Stopped);
                        let trap = traps.raw;
                        report(format_args!(
                            "{name} {hz} Hz at {rate} Hz from home {home:?}: {} wrong, needle \
                             {:?} ms, octave known {:?} ms",
                            trap.wrong, trap.needle_ms, trap.known_ms
                        ));
                        assert_eq!(
                            traps.wrong(),
                            (0, 0),
                            "{name} {hz} Hz, {home:?}, {rate} Hz: {traps:?}"
                        );
                        assert!(
                            trap.note_ms.is_some_and(|ms| ms <= 1_000.0),
                            "{name} {hz} Hz, {home:?}, {rate} Hz: {trap:?}"
                        );
                    });
                }
            }
        });
    }
}

/// A melody over a held bass note keeps its range: D5 (587.33 Hz) over a bass E (41.2 Hz).
/// Low, analysed as the reference, reads the bass, and 587.33 Hz is 14 × 41.2 Hz + 31 ¢: with no
/// cap on the multiple (`range::MAX_HARMONIC`), the chain fell to the bass's range.
#[test]
fn a_melody_over_a_held_bass_note_keeps_its_range() {
    for rate in SUPPORTED_RATES {
        let mut tuner = Tuner::new(rate, Selection::Auto(Range::High));
        let length = samples(0.8, rate);
        let mut bass = vec![0.0_f32; length];
        synth::sawtooth(&mut bass, 41.2, rate, 0.3, 0.0);
        let mut melody = vec![0.0_f32; length];
        synth::sine(&mut melody, 587.33, rate, 0.3, 0.0);
        for (b, m) in bass.iter_mut().zip(&melody) {
            *b += m;
        }
        let settled = u64::try_from(samples(0.2, rate)).unwrap();
        let (mut frames, mut moved) = (0, None);
        tuner.push(&bass, |frame| {
            if frame.end < settled {
                return;
            }
            frames += 1;
            let off = frame
                .estimate
                .is_some_and(|e| cents(e.frequency_hz, 587.33).abs() > WRONG_NOTE_CENTS);
            if (frame.range != Range::High || off) && moved.is_none() {
                moved = Some(*frame);
            }
        });
        assert!(frames > 100, "{rate} Hz: {frames} frames");
        assert_eq!(moved, None, "{rate} Hz: the melody lost its range");
    }
}

// ── Leaps ───────────────────────────────────────────────────────────────────────────────────

/// One note for 0.3 s, then another with no gap, under the selector from home Mid. Returns the
/// clear frames that break the rule below, on the estimate and on the needle, and the range
/// switches from the onset on.
fn leap(rate: u32, generate: Generator, from: f64, to: f64) -> (usize, usize) {
    let mut tuner = Tuner::new(rate, Selection::Auto(Range::Mid));
    let half = samples(0.3, rate);
    let mut signal = vec![0.0_f32; 2 * half];
    generate(&mut signal[..half], from, rate, 0.5, 0.0);
    generate(&mut signal[half..], to, rate, 0.5, 0.0);
    let onset = u64::try_from(half).unwrap();
    let mut judge = Judge::new(tuner.table(), onset, to);
    let (mut wrong, mut switches, mut previous) = (0, 0, None);
    tuner.push(&signal, |frame| {
        if judge.judged(frame) {
            wrong += usize::from(shows_other_than(frame, to));
            wrong += usize::from(shows_other_than(&displayed(frame), to));
        }
        if frame.end > onset && previous.is_some_and(|range| range != frame.range) {
            switches += 1;
        }
        previous = Some(frame.range);
    });
    (wrong, switches)
}

/// No-gap leaps up and down by a fourth, a fifth and an octave, from notes in every range, at both
/// rates: sine, sawtooth, a weak fundamental and a pinch harmonic. **The rule:** the range changes
/// at most once from the onset on, and every clear frame is within ±50 ¢ of the new note once it is
/// judged, or, flagged `ambiguous octave`, of its pitch class (`docs/adr/0029`):
/// - a frame of the range that was playing at the onset, once that range's window (filter taps
///   included) lies wholly after the onset. Before, the window holds both notes and finds their
///   common period: that is inherent to the window, and only a range switch could hide it;
/// - a frame of a range switched into, from the moment the new note's own range would have filled
///   its window. Switching into a range that shows a wrong note is the selector's fault.
///
/// Before `T-003b` round 3's freshness rules, 161 of the reviewer's 364 no-gap leaps showed wrong
/// clear notes, and upward leaps from Mid flipped Mid and High on every frame for 50 ms. Before
/// `T-003c`, a weak fundamental an octave down still showed 18–26 (the octave trap).
#[test]
fn a_leap_with_no_gap_shows_no_wrong_note_once_the_window_holds_only_the_new_one() {
    let starts = [55.0, 82.41, 130.81, 196.0, 293.66];
    let ratios = [1.5, 4.0 / 3.0, 2.0, 2.0 / 3.0, 0.75, 0.5];
    let leaps: Vec<(f64, f64)> = starts
        .iter()
        .flat_map(|&from| ratios.map(|ratio| (from, from * ratio)))
        .filter(|&(_, to)| (31.0..=HIGHEST_HZ).contains(&to))
        .collect();
    let signals = SIGNALS.into_iter().chain([
        ("weak", weak_fundamental as Generator),
        ("pinch", pinch_harmonic as Generator),
    ]);
    for rate in SUPPORTED_RATES {
        for (name, generate) in signals.clone() {
            std::thread::scope(|scope| {
                for &(from, to) in &leaps {
                    scope.spawn(move || {
                        let (wrong, switches) = leap(rate, generate, from, to);
                        report(format_args!(
                            "leap, {name} {from} → {to:.2} Hz at {rate} Hz: {wrong} wrong, \
                             {switches} switches"
                        ));
                        assert!(
                            wrong == 0 && switches <= 1,
                            "{name} {from} → {to:.2} Hz at {rate} Hz: {wrong} wrong clear frames \
                             once the window held only the new note, {switches} range switches"
                        );
                    });
                }
            });
        }
    }
}

// ── The gate in a loud room ─────────────────────────────────────────────────────────────────

/// `samples` of uniform noise whose RMS is `dbfs`.
fn room(dbfs: f64, seconds: f64, rate: u32, seed: u64) -> Vec<f32> {
    let mut out = vec![0.0_f32; samples(seconds, rate)];
    Noise::new(seed).fill(&mut out, 10_f64.powf(dbfs / 20.0) * 3_f64.sqrt());
    out
}

/// `docs/PRODUCT_SPEC.md` §2: ambient noise raises the gate. Room noise at −45 dBFS, above the
/// −50 dBFS minimum, opens the gate from the first block. After `UNPITCHED_SECONDS` without a clear
/// pitch the analysis says so, the floor learns the room, and the gate closes within 2 s more.
/// (Held in one range to keep a debug build quick: the report is the same under the selector.)
#[test]
fn a_loud_room_raises_the_gate_and_closes_it() {
    for rate in SUPPORTED_RATES {
        let mut tuner = Tuner::new(rate, Selection::Fixed(Range::Mid));
        let noise = room(-45.0, UNPITCHED_SECONDS + 2.0, rate, 3);
        let block = samples(0.01, rate);
        let mut closed_at = None;
        for (i, chunk) in noise.chunks(block).enumerate() {
            tuner.push(chunk, |_| {});
            if i == 0 {
                assert!(tuner.gate_is_open(), "{rate} Hz: −45 dBFS opens the gate");
            }
            if !tuner.gate_is_open() && closed_at.is_none() {
                closed_at = Some(index_to_f64(i + 1) * 0.01);
            }
        }
        let threshold = tuner.front.gate().open_threshold_dbfs();
        report(format_args!(
            "loud room at {rate} Hz: closed after {closed_at:?} s, open threshold {threshold:.1} dBFS"
        ));
        assert!(
            !tuner.gate_is_open() && threshold > -45.0,
            "{rate} Hz: {threshold} dBFS"
        );
        assert!(closed_at.is_some_and(|s| s > UNPITCHED_SECONDS));
    }
}

/// A room as the owner's phone hears one, at −55 dBFS with a 64 Hz hum in it, and an A2 plucked over it
/// and damped a second later (`T-039`). The A2 shows within Mid's budget. Nothing shows before it, nor from
/// 0.6 s after it: the room must not be read as a note for as long as it lasts, which it was.
#[test]
fn a_humming_room_shows_no_note_before_or_after_the_one_played() {
    for rate in SUPPORTED_RATES {
        let at = |seconds| samples(seconds, rate);
        let mut signal = vec![0.0_f32; at(8.0)];
        synth::room_noise(&mut signal, rate, 10_f64.powf(-58.0 / 20.0), 5);
        let mut hum = vec![0.0_f32; signal.len()];
        let level = 10_f64.powf(-58.0 / 20.0) * 2_f64.sqrt();
        synth::partials(&mut hum, 64.0, rate, level, 0.0, &[1.0, 0.3]);
        let mut note = vec![0.0_f32; at(1.0)];
        synth::pluck(&mut note, 110.0, rate, 0.1, &synth::Pluck::default());
        for (s, h) in signal.iter_mut().zip(&hum) {
            *s += h;
        }
        for (s, n) in signal[at(3.0)..].iter_mut().zip(&note) {
            *s += n;
        }

        let mut tuner = Tuner::new(rate, Selection::Auto(Range::Mid));
        let (mut stray, mut first, mut last) = (0, None, 0.0);
        tuner.push(&signal, |frame| {
            let Some(shown) = frame.display else { return };
            let now = index_to_f64(usize::try_from(frame.end).unwrap()) / f64::from(rate);
            if !(3.0..4.6).contains(&now) {
                stray += 1;
            } else if first.is_none() && cents(shown, 110.0).abs() < SETTLED_CENTS {
                first = Some(now - 3.0);
            }
            last = now;
        });
        report(format_args!(
            "humming room at {rate} Hz: A2 after {first:?} s, last note at {last:.2} s, {stray} stray"
        ));
        assert_eq!(
            stray, 0,
            "{rate} Hz: notes shown with nobody playing, until {last:.2} s"
        );
        // Mid's 110 ms (§1), less the lines of the ledger after the needle.
        assert!(
            first.is_some_and(|s| s <= 0.110 - 0.0468),
            "{rate} Hz: {first:?}"
        );
    }
}

/// A room loud enough to have opened the gate by itself, under a note as the tuner starts, so the floor
/// has learned nothing (`T-039`, seen on the Redmi at −53 dBFS). `Mpm` finds a pitch in such a room every second
/// or so, and the chord test two strings. Hardly any is shown, so the room is unpitched all the same: the
/// gate closes [`UNPITCHED_SECONDS`] and its hold after the note, or after one stray needle. A loud moment
/// may open it again, for no longer than its hold.
#[test]
fn a_real_room_is_unpitched_once_the_note_is_over() {
    for rate in SUPPORTED_RATES {
        for (dbfs, seed) in [-55.0, -53.0, -50.0, -45.0, -40.0]
            .into_iter()
            .flat_map(|dbfs| (1..=4).map(move |seed| (dbfs, seed)))
        {
            let mut signal = vec![0.0_f32; samples(8.0, rate)];
            synth::room_noise(&mut signal, rate, 10_f64.powf(dbfs / 20.0), seed);
            let mut note = vec![0.0_f32; samples(0.5, rate)];
            synth::sine(&mut note, 440.0, rate, 0.1, 0.0);
            for (s, n) in signal.iter_mut().zip(&note) {
                *s += n;
            }
            let mut tuner = Tuner::new(rate, Selection::Auto(Range::Mid));
            let (mut closed_at, mut open_again) = (None, 0);
            for (i, block) in signal.chunks(samples(0.01, rate)).enumerate() {
                tuner.push(block, |_| {});
                if !tuner.gate_is_open() {
                    closed_at.get_or_insert(index_to_f64(i) * 0.01 - 0.5);
                } else if closed_at.is_some() {
                    open_again += 1;
                }
            }
            report(format_args!(
                "room at {dbfs} dBFS, {rate} Hz, seed {seed}: closed {closed_at:?} s after the note, \
                 then open for {open_again} blocks"
            ));
            assert!(
                closed_at.is_some_and(|s| s < 2.0 * UNPITCHED_SECONDS + 0.5) && open_again <= 50,
                "{dbfs} dBFS, {rate} Hz, seed {seed}: {closed_at:?} s, then {open_again} blocks"
            );
        }
    }
}

/// And the counterpart that makes learning while open safe: a held note keeps a clear pitch, so
/// the analysis never calls it noise, and the gate stays open throughout. Five seconds is more
/// than twice what a gate that learned the note would last (it closed at 2.26 s, `T-003b`); the
/// gate's own ten-second test is `gate::tests`.
#[test]
fn a_held_note_keeps_the_gate_open_through_the_chain() {
    for rate in SUPPORTED_RATES {
        let mut tuner = Tuner::new(rate, Selection::Fixed(Range::High));
        tuner.push(&room(-65.0, 1.0, rate, 4), |_| {});
        let mut note = vec![0.0_f32; samples(5.0, rate)];
        // −30 dBFS RMS: a sawtooth's RMS is its peak over √3.
        synth::sawtooth(
            &mut note,
            196.0,
            rate,
            10_f64.powf(-30.0 / 20.0) * 3_f64.sqrt(),
            0.0,
        );
        let block = samples(0.01, rate);
        for (i, chunk) in note.chunks(block).enumerate() {
            tuner.push(chunk, |_| {});
            assert!(
                tuner.gate_is_open(),
                "{rate} Hz: closed after {} s",
                index_to_f64(i) * 0.01
            );
        }
    }
}

// ── The needle ──────────────────────────────────────────────────────────────────────────────

/// `docs/AUDIO_ENGINE.md` §1's display stability: a held note wobbles at most this much, peak to
/// peak, on the needle.
const STABILITY_CENTS: f64 = 1.0;

/// **Display stability** (`T-003f`): a held sawtooth with seeded uniform noise mixed in at
/// `snr_db` (`synth::mix_at_snr`, `Noise::new(7)`), 2 s under the selector from home Mid; from
/// 0.5 s on, the needle's span in cents, the estimate's, and the frames the needle showed nothing.
fn held_note(rate: u32, hz: f64, snr_db: f64) -> (f64, f64, usize) {
    let mut tuner = Tuner::new(rate, Selection::Auto(Range::Mid));
    let mut signal = vec![0.0_f32; samples(2.0, rate)];
    synth::sawtooth(&mut signal, hz, rate, 0.3, 0.0);
    let mut noise = vec![0.0_f32; signal.len()];
    Noise::new(7).fill(&mut noise, 1.0);
    synth::mix_at_snr(&mut signal, &noise, snr_db);
    let held = u64::try_from(samples(0.5, rate)).unwrap();
    let span = |range: &mut [f64; 2], hz_shown: f64| {
        let off = cents(hz_shown, hz);
        *range = [range[0].min(off), range[1].max(off)];
    };
    let mut raw = [f64::INFINITY, f64::NEG_INFINITY];
    let mut shown = raw;
    let mut blank = 0;
    tuner.push(&signal, |frame| {
        if frame.end < held {
            return;
        }
        if let Some(e) = frame.estimate {
            span(&mut raw, e.frequency_hz);
        }
        match frame.display {
            Some(hz) => span(&mut shown, hz),
            None => blank += 1,
        }
    });
    (shown[1] - shown[0], raw[1] - raw[0], blank)
}

/// §1: a held note wobbles ≤ 1 ¢ peak to peak on the needle, at both rates, from a bass's E to
/// E6, on [`held_note`]'s fixture at 20 dB SNR, where the estimate itself wobbles past the budget
/// on every note but the bass E (asserted on the worst), so the smoothing is what meets it; and
/// the needle never goes blank on a held note. At 10 dB SNR the figure is recorded (0.92 ¢ worst
/// in `T-003f`).
#[test]
fn a_held_note_holds_the_needle_within_a_cent() {
    let notes = [41.2, 82.41, 110.0, 196.0, 329.63, 659.26, 1_318.5];
    let mut raw_worst: f64 = 0.0;
    for rate in SUPPORTED_RATES {
        let measured: Vec<_> = std::thread::scope(|scope| {
            let handles: Vec<_> = notes
                .iter()
                .flat_map(|&hz| [20.0, 10.0].map(|snr| (hz, snr)))
                .map(|(hz, snr)| scope.spawn(move || (hz, snr, held_note(rate, hz, snr))))
                .collect();
            handles.into_iter().map(|h| h.join().unwrap()).collect()
        });
        for (hz, snr, (needle, raw, blank)) in measured {
            report(format_args!(
                "held {hz} Hz at {rate} Hz, {snr} dB SNR: needle {needle:.2} ¢ peak to peak, \
                 estimate {raw:.2} ¢, {blank} blank frames"
            ));
            if snr < 20.0 {
                continue;
            }
            raw_worst = raw_worst.max(raw);
            assert!(
                needle <= STABILITY_CENTS && blank == 0,
                "{hz} Hz at {rate} Hz: needle {needle:.2} ¢, {blank} blank"
            );
        }
    }
    assert!(
        raw_worst > STABILITY_CENTS,
        "the fixture no longer tests the smoothing: the estimate wobbles {raw_worst:.2} ¢"
    );
}

/// **Lock detection through the chain** (`T-003f`, `docs/AUDIO_ENGINE.md` §3): a sawtooth held
/// 1 ¢ sharp of its target locks on `frequency_raw`, never sooner than 250 ms after the onset and
/// within 250 ms of the estimate settling (its range's chain line), and stays locked; held 4 ¢
/// sharp, past the default ±3 ¢, it never locks. At both rates, in each range, from home Mid.
#[test]
fn a_note_in_tune_locks_on_the_audio_clock_and_one_out_of_tune_does_not() {
    for rate in SUPPORTED_RATES {
        let table = RangeTable::new(rate).unwrap();
        for target in [41.2, 110.0, 329.63] {
            for (detune_cents, locks) in [(1.0, true), (4.0, false)] {
                let mut tuner = Tuner::new(rate, Selection::Auto(Range::Mid));
                let mut lock = Lock::new(rate, DEFAULT_TOLERANCE_CENTS);
                let onset = samples(0.05, rate);
                let mut signal = vec![0.0_f32; onset + samples(1.0, rate)];
                let hz = detune(target, detune_cents);
                synth::sawtooth(&mut signal[onset..], hz, rate, 0.5, 0.0);
                let onset = u64::try_from(onset).unwrap();
                let mut locked_at: Option<u64> = None;
                let mut unlocked_after = false;
                tuner.push(&signal, |frame| {
                    let cents = frame.estimate.map(|e| cents(e.frequency_hz, target));
                    let clarity = frame.estimate.map_or(0.0, |e| e.clarity);
                    let locked = lock.observe(cents, clarity, frame.end);
                    if locked {
                        locked_at.get_or_insert(frame.end - onset);
                    } else if locked_at.is_some() {
                        unlocked_after = true;
                    }
                });
                let ms = |samples: u64| {
                    index_to_f64(usize::try_from(samples).unwrap()) * 1e3 / f64::from(rate)
                };
                let line = table.ledger(table.range_for(hz)).chain_seconds() * 1e3;
                report(format_args!(
                    "lock, {target} Hz {detune_cents:+} ¢ at {rate} Hz: locked after {:?} ms \
                     (chain line {line:.1} ms)",
                    locked_at.map(ms)
                ));
                let what = format_args!("{target} Hz {detune_cents:+} ¢ at {rate} Hz");
                if locks {
                    let at = ms(locked_at.unwrap_or_else(|| panic!("{what}: never locks")));
                    assert!(
                        (250.0..=line + 250.0).contains(&at) && !unlocked_after,
                        "{what}: locked after {at:.1} ms, unlocked again: {unlocked_after}"
                    );
                } else {
                    assert_eq!(locked_at, None, "{what}");
                }
            }
        }
    }
}
