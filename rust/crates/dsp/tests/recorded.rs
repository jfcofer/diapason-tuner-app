//! The tuner's chain on recorded notes (`docs/AUDIO_ENGINE.md` §1, `docs/TESTING.md` §2,
//! `docs/adr/0030`).
//!
//! Each fixture in `fixtures/audio/manifest.json` is streamed through the shipped chain at its
//! native rate, glued as the engine will glue it (`common::Tuner`: `chain::Front`, then
//! `chain::Analysis`), from the first sample of the file, under `Selection::Auto` from the home
//! range its instrument's preset would pick ([`home`]). Nothing is resampled or normalised.
//!
//! **The truth** is the manifest's `reference.hz`: the harmonic consensus over
//! `reference.window_ms`, the amplitude-weighted mean of `f_k / k` over the first six partials,
//! measured by `cargo xtask fixtures reference` with phase advance, which shares no code with
//! `Mpm` (owner, 2026-10-30). Against the first partial alone, which a guitar's body pulls off the
//! series, five of the nine gold notes missed ±2 ¢; the manifest keeps it as `first_partial_hz`.
//!
//! **Which frames.** A frame counts when every input sample it depends on lies inside the
//! reference window: `start ≤ end − span` and `end ≤ stop`, where `end` is [`Frame::end`] (input
//! samples taken when the frame completed, the chain's only time stamp), `span` is
//! [`common::span`] for the frame's range (its window at the input rate plus the filter's taps),
//! and `start`, `stop` are `window_ms` in samples, truncated as the reference truncates them. That
//! is the rule the reference applies to its own frames, so both statistics see the same audio.
//!
//! **What is measured,** per fixture, over those frames:
//! - the median estimate's error in cents against the reference (the upper median, `sorted[n/2]`,
//!   as the reference takes its own);
//! - *gross* frames: an estimate more than [`GROSS_CENTS`] from the reference, by frequency, so an
//!   octave error counts even when the frame is flagged `ambiguous octave`;
//! - *unvoiced* frames: no estimate at all (unclear, or withheld by the octave guard);
//! - on the needle (`Frame::display`, `T-003f`): gross needle frames, by the estimate's rule, and,
//!   over the whole recording, *flicker*: the needle blank while the estimate shows the note it
//!   showed last, in any octave, within a gap it outlives (`smooth::HELD_GAP_FRAMES`). A new
//!   pitch class or a longer gap warms up, which is the rule, not flicker;
//! - over the whole recording, *held* frames (`Frame::held`): a single note taken for two strings
//!   ringing at once (`docs/adr/0033`, `0034`). Gated on `gold` only: a ukulele's open strings
//!   ring in sympathy, and `T-014` held 5 frames of `ukulele_a4` and `ukulele_g4`.
//!
//! **What is gated,** by the manifest's `set`:
//! - `gold`, recorded acoustic guitar: |median| within §1's ±2 ¢, no gross and no unvoiced frame,
//!   on the estimate or the needle, no blank one, and no held one;
//! - `ceiling`: |median| under its entry in [`CEILINGS`], a regression ceiling, not a budget
//!   (`T-003g` owns budgets for the instruments §1 does not name), and no unvoiced, gross or
//!   blank frame, on the estimate or the needle: a wrong note is no instrument's regression to
//!   allow, nor a needle that flickers on a held one. `bass_b0` is the octave guard on a
//!   real low B, M2's exit criterion; `ukulele_g4` a G4 over a tone at a third of it (`T-020`);
//! - `stress`: reported only;
//! - `phone`, the owner's guitar through the reference phone (`docs/adr/0037`): over the whole
//!   recording, no frame shows the note in another octave with that octave known, on the estimate
//!   or the needle (`T-035`). Three of them are harmonics and one is two strings, by `variant`, each with a
//!   test of its own (`docs/adr/0052`, `0053`). Its cents, and the other notes its attacks and tails show, are
//!   reported: no budget covers them yet (`T-003g`).
//!
//! `cargo test -p diapason_dsp --test recorded -- --nocapture` prints the table.

use std::fs;
use std::path::{Path, PathBuf};

use diapason_dsp::chain::{Frame, Selection};
use diapason_dsp::convert::{index_to_f64, to_f32};
use diapason_dsp::lock::{DEFAULT_TOLERANCE_CENTS, NoteLock};
use diapason_dsp::note;
use diapason_dsp::octave::Octave;
use diapason_dsp::range::Range;
use diapason_dsp::smooth::HELD_GAP_FRAMES;
use serde_json::Value;

pub mod common;
use common::{Tuner, cents, report, span};

/// `docs/AUDIO_ENGINE.md` §1: recorded acoustic guitar fixtures, ±2 cents (fails at ±4).
const GOLD_BUDGET_CENTS: f64 = 2.0;
/// An estimate further than this from the reference names another note (half a semitone).
const GROSS_CENTS: f64 = 50.0;
/// The fixtures that hold the octave guard to a real low B (B0, 30.9 Hz) and to a high note over a
/// tone at a third of it (`T-020`): both must stay in the ceiling set, where no frame may be gross.
const OCTAVE_GUARDS: [&str; 2] = ["bass_b0", "ukulele_g4"];

/// **Not budgets.** Regression ceilings on |median error| in cents for the `ceiling` set, the
/// convention of `tests/accuracy.rs`: the value measured when the fixtures landed (`T-003e`, in the
/// comment beside each) rounded up to a whole cent, plus a cent. The chain is deterministic, so the
/// margin is for platforms' `f64` kernels and for small changes elsewhere in the chain, not for
/// noise. They catch a detector that gets worse; whether these instruments meet a budget, and
/// which, is `T-003g`'s to decide.
const CEILINGS: [(&str, f64); 14] = [
    ("bass_a1", 2.0),        // +0.188
    ("bass_b0", 2.0),        // −0.043
    ("bass_d2", 3.0),        // +1.545
    ("bass_e1", 2.0),        // −0.131
    ("electric_a2", 2.0),    // +0.496
    ("electric_a4", 2.0),    // −0.066
    ("electric_e2", 3.0),    // +1.265
    ("ukulele_a4", 2.0),     // −0.052
    ("ukulele_c4", 2.0),     // +0.259
    ("ukulele_e4", 3.0),     // +1.651
    ("ukulele_g4", 4.0),     // −2.577 since `T-020` (−2.583, with 20 gross frames, before)
    ("violin_pizz_a4", 2.0), // +0.432
    ("violin_pizz_e5", 2.0), // +0.162
    ("violin_pizz_g3", 3.0), // −1.025
];

/// The manifest's `variant` of a string touched at a node, and of two strings struck together.
const HARMONIC: &str = "harmonic";
const TWO_STRINGS: &str = "two-strings";

/// What a fixture is held to: the manifest's `set`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Set {
    Gold,
    Ceiling,
    Stress,
    Phone,
}

impl Set {
    fn name(self) -> &'static str {
        match self {
            Self::Gold => "gold",
            Self::Ceiling => "ceiling",
            Self::Stress => "stress",
            Self::Phone => "phone",
        }
    }
}

fn range_name(range: Range) -> &'static str {
    match range {
        Range::Low => "Low",
        Range::Mid => "Mid",
        Range::High => "High",
    }
}

/// The subset of a manifest entry this test reads. The schema's home is
/// `rust/crates/xtask/src/fixtures/manifest.rs`.
#[derive(Debug)]
struct Fixture {
    id: String,
    file: String,
    instrument: String,
    variant: String,
    set: Set,
    sample_rate: u32,
    bits: u16,
    reference_hz: f64,
    window_ms: [u64; 2],
}

/// One fixture's result: the row of the table, and what the gates read.
#[derive(Debug)]
struct Row {
    id: String,
    set: Set,
    home: Range,
    reference_hz: f64,
    /// Frames inside the window.
    frames: usize,
    /// Cents from the reference of the median estimate; NaN when there is none.
    median_cents: f64,
    /// The estimate furthest from the reference, in cents; NaN when there is none.
    worst_cents: f64,
    gross: usize,
    unvoiced: usize,
    ambiguous: usize,
    /// Flicker, over the whole recording: frames whose needle shows nothing while the estimate
    /// shows the needle's last note, in any octave, within a gap the needle outlives.
    blank: usize,
    /// Over the whole recording: frames held as two strings ringing ([`Frame::held`]).
    held: usize,
    /// Needle frames more than [`GROSS_CENTS`] from the reference, by frequency.
    needle_gross: usize,
    /// Over the whole recording: frames that show the note in another octave, with that octave known,
    /// on the estimate or the needle.
    wrong_octave: usize,
}

fn fixtures_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../fixtures/audio")
}

fn text<'a>(entry: &'a Value, key: &str) -> &'a str {
    entry[key]
        .as_str()
        .unwrap_or_else(|| panic!("manifest: `{key}` is not a string in {entry}"))
}

fn number(entry: &Value, key: &str) -> u64 {
    entry[key]
        .as_u64()
        .unwrap_or_else(|| panic!("manifest: `{key}` is not an integer in {entry}"))
}

/// Every fixture in the manifest, in its order (sorted by id).
fn manifest() -> Vec<Fixture> {
    let path = fixtures_dir().join("manifest.json");
    let json: Value = serde_json::from_str(&fs::read_to_string(&path).unwrap()).unwrap();
    json["fixtures"]
        .as_array()
        .expect("manifest: `fixtures` is an array")
        .iter()
        .map(|entry| {
            let reference = &entry["reference"];
            let window = reference["window_ms"]
                .as_array()
                .and_then(|w| Some([w.first()?.as_u64()?, w.get(1)?.as_u64()?]))
                .unwrap_or_else(|| panic!("manifest: no reference window in {entry}"));
            Fixture {
                id: text(entry, "id").to_owned(),
                file: text(entry, "file").to_owned(),
                instrument: text(entry, "instrument").to_owned(),
                variant: text(entry, "variant").to_owned(),
                set: match text(entry, "set") {
                    "gold" => Set::Gold,
                    "ceiling" => Set::Ceiling,
                    "stress" => Set::Stress,
                    "phone" => Set::Phone,
                    other => panic!("manifest: unknown set `{other}`"),
                },
                sample_rate: u32::try_from(number(entry, "sample_rate")).unwrap(),
                bits: u16::try_from(number(entry, "bits")).unwrap(),
                reference_hz: reference["hz"]
                    .as_f64()
                    .unwrap_or_else(|| panic!("manifest: no reference pitch in {entry}")),
                window_ms: window,
            }
        })
        .collect()
}

/// The fixture's samples in [−1, 1): integer PCM over 2^(bits−1), as the reference reads them.
/// The header must agree with the manifest; `cargo xtask fixtures check` holds the bytes.
fn samples(fixture: &Fixture) -> Vec<f32> {
    let mut reader = hound::WavReader::open(fixtures_dir().join(&fixture.file)).unwrap();
    let spec = reader.spec();
    assert_eq!(
        (
            spec.channels,
            spec.sample_format,
            spec.sample_rate,
            spec.bits_per_sample
        ),
        (
            1,
            hound::SampleFormat::Int,
            fixture.sample_rate,
            fixture.bits
        ),
        "{}: the header disagrees with the manifest",
        fixture.id
    );
    let scale = f64::from(1_u32 << (fixture.bits - 1));
    reader
        .samples::<i32>()
        .map(|sample| to_f32(f64::from(sample.unwrap()) / scale))
        .collect()
}

/// The home range the instrument's preset would pick (`docs/AUDIO_ENGINE.md` §2's range table:
/// guitar E-standard Mid, the bass Low, violin and ukulele High). The presets themselves are M3's;
/// a new instrument in the manifest must be given one here.
fn home(instrument: &str) -> Range {
    match instrument {
        "acoustic-guitar" | "electric-guitar" | "guitar" => Range::Mid,
        "electric-bass" => Range::Low,
        "ukulele" | "violin" => Range::High,
        other => panic!("no home range for instrument `{other}`"),
    }
}

/// `ms` milliseconds in samples at `rate`, truncated, as `xtask fixtures reference` converts them.
fn at(ms: u64, rate: u32) -> u64 {
    ms * u64::from(rate) / 1_000
}

/// Stream `fixture` through the chain and measure it over its reference window.
fn measure(fixture: &Fixture) -> Row {
    let audio = samples(fixture);
    let home = home(&fixture.instrument);
    let mut tuner = Tuner::new(fixture.sample_rate, Selection::Auto(home));
    let spans = Range::ALL.map(|range| (range, span(tuner.table(), range)));
    let [start, stop] = fixture.window_ms.map(|ms| at(ms, fixture.sample_rate));
    // Frames after the window are judged for flicker only.
    let mut errors = Vec::new();
    let (mut frames, mut unvoiced, mut ambiguous, mut blank, mut needle_gross) = (0, 0, 0, 0, 0);
    let (mut held, mut wrong_octave) = (0, 0);
    let another_octave = |hz: f64| {
        cents(hz, fixture.reference_hz).abs() > GROSS_CENTS
            && pitch_class_cents(hz, fixture.reference_hz).abs() <= GROSS_CENTS
    };
    // The needle's last value, and the frames since it without an estimate.
    let mut last: Option<(f64, usize)> = None;
    tuner.push(&audio, |frame: &Frame| {
        held += usize::from(frame.held);
        let shown = [frame.estimate.map(|e| e.frequency_hz), frame.display];
        wrong_octave += usize::from(
            frame.octave == Octave::Known && shown.into_iter().flatten().any(another_octave),
        );
        // Flicker, over the whole recording (`T-003f`'s review found 29 frames in a decay): the
        // needle blank while the estimate shows the note it showed last, in any octave, after no
        // longer a gap than the needle outlives.
        match (frame.display, frame.estimate) {
            (Some(hz), _) => last = Some((hz, 0)),
            (None, Some(e)) => {
                let same = last.is_some_and(|(hz, gap)| {
                    gap <= HELD_GAP_FRAMES
                        && pitch_class_cents(e.frequency_hz, hz).abs() <= GROSS_CENTS
                });
                blank += usize::from(same);
            }
            (None, None) => {
                if let Some((_, gap)) = &mut last {
                    *gap += 1;
                }
            }
        }
        let span = spans
            .iter()
            .find_map(|&(range, span)| (range == frame.range).then_some(span))
            .unwrap();
        if frame.end > stop || frame.end < start + span {
            return;
        }
        frames += 1;
        match frame.estimate {
            Some(estimate) => {
                errors.extend([cents(estimate.frequency_hz, fixture.reference_hz)]);
                if frame.octave == Octave::Ambiguous {
                    ambiguous += 1;
                }
            }
            None => unvoiced += 1,
        }
        if let Some(hz) = frame.display {
            needle_gross += usize::from(cents(hz, fixture.reference_hz).abs() > GROSS_CENTS);
        }
    });
    errors.sort_by(f64::total_cmp);
    Row {
        id: fixture.id.clone(),
        set: fixture.set,
        home,
        reference_hz: fixture.reference_hz,
        frames,
        median_cents: errors.get(errors.len() / 2).copied().unwrap_or(f64::NAN),
        worst_cents: errors
            .iter()
            .copied()
            .max_by(|a, b| a.abs().total_cmp(&b.abs()))
            .unwrap_or(f64::NAN),
        gross: errors.iter().filter(|e| e.abs() > GROSS_CENTS).count(),
        unvoiced,
        ambiguous,
        blank,
        held,
        needle_gross,
        wrong_octave,
    }
}

/// Measure every fixture of `set`, a thread each, and report the table.
fn measure_set(set: Set) -> Vec<Row> {
    let fixtures: Vec<Fixture> = manifest().into_iter().filter(|f| f.set == set).collect();
    assert!(!fixtures.is_empty(), "no {set:?} fixtures in the manifest");
    let rows: Vec<Row> = std::thread::scope(|scope| {
        let handles: Vec<_> = fixtures
            .iter()
            .map(|fixture| scope.spawn(move || measure(fixture)))
            .collect();
        handles
            .into_iter()
            .map(|handle| handle.join().unwrap())
            .collect()
    });
    report(format_args!(
        "{:<20} {:<8} {:<5} {:>10} {:>7} {:>10} {:>10} {:>6} {:>9} {:>10} {:>6} {:>12} {:>12}",
        "fixture",
        "set",
        "home",
        "ref Hz",
        "frames",
        "median ¢",
        "worst ¢",
        "gross",
        "unvoiced",
        "ambiguous",
        "flicker",
        "needle gross",
        "wrong octave"
    ));
    for row in &rows {
        report(format_args!(
            "{:<20} {:<8} {:<5} {:>10.4} {:>7} {:>+10.3} {:>+10.1} {:>6} {:>9} {:>10} {:>6} {:>12} {:>12}",
            row.id,
            row.set.name(),
            range_name(row.home),
            row.reference_hz,
            row.frames,
            row.median_cents,
            row.worst_cents,
            row.gross,
            row.unvoiced,
            row.ambiguous,
            row.blank,
            row.needle_gross,
            row.wrong_octave
        ));
    }
    rows
}

/// Cents from `hz` to the nearest octave of `other`, in [−600, 600].
fn pitch_class_cents(hz: f64, other: f64) -> f64 {
    let off = cents(hz, other);
    off - 1_200.0 * (off / 1_200.0).round()
}

/// Whether `cents` is within ±`limit`; a NaN (no estimate) never is.
fn within(cents: f64, limit: f64) -> bool {
    cents.abs() <= limit
}

fn ceiling(id: &str) -> Option<f64> {
    CEILINGS
        .iter()
        .find_map(|&(name, ceiling)| (name == id).then_some(ceiling))
}

#[test]
fn every_ceiling_fixture_has_exactly_one_ceiling_and_the_octave_guards_are_there() {
    let fixtures = manifest();
    let ceilings: Vec<&str> = fixtures
        .iter()
        .filter(|f| f.set == Set::Ceiling)
        .map(|f| f.id.as_str())
        .collect();
    let mut named: Vec<&str> = CEILINGS.iter().map(|&(id, _)| id).collect();
    named.sort_unstable();
    named.dedup();
    assert_eq!(named.len(), CEILINGS.len(), "a fixture has two ceilings");
    assert_eq!(
        named, ceilings,
        "CEILINGS and the manifest's ceiling set differ"
    );
    for id in OCTAVE_GUARDS {
        assert!(ceilings.contains(&id), "{id} is not a ceiling fixture");
    }
    assert!(fixtures.iter().any(|f| f.set == Set::Gold));
}

/// §1's budget, gated: every recorded acoustic guitar note within ±2 ¢ over its window, with no
/// frame on another note and none withheld: a guard that withholds every frame must not pass. The
/// needle shows no other note either, and never flickers.
#[test]
fn recorded_acoustic_guitar_is_within_two_cents_and_never_on_another_note() {
    let rows = measure_set(Set::Gold);
    let failing: Vec<&Row> = rows
        .iter()
        .filter(|row| {
            !within(row.median_cents, GOLD_BUDGET_CENTS)
                || row.gross > 0
                || row.unvoiced > 0
                || row.needle_gross > 0
                || row.blank > 0
                || row.held > 0
                || row.frames == 0
        })
        .collect();
    assert!(
        failing.is_empty(),
        "over §1's ±{GOLD_BUDGET_CENTS} ¢, or with a gross, unvoiced or held frame, or a \
         flickering or gross needle: {failing:#?}"
    );
}

/// **Not the budget.** The other instruments under their regression ceilings, never on another
/// note. None withholds a frame today, so none may start to.
#[test]
fn other_instruments_stay_under_their_ceilings_and_never_show_another_note() {
    let rows = measure_set(Set::Ceiling);
    let failing: Vec<(&Row, Option<f64>)> = rows
        .iter()
        .map(|row| (row, ceiling(&row.id)))
        .filter(|&(row, limit)| {
            !limit.is_some_and(|limit| within(row.median_cents, limit))
                || row.frames == 0
                || row.unvoiced > 0
                || row.gross > 0
                || row.needle_gross > 0
                || row.blank > 0
        })
        .collect();
    assert!(
        failing.is_empty(),
        "over a ceiling, or with an unvoiced or a gross frame, or a flickering or gross needle: \
         {failing:#?}"
    );
}

/// Reported, never gated: notes whose pitch will not hold still (vibrato).
#[test]
fn stress_fixtures_are_recorded() {
    let rows = measure_set(Set::Stress);
    assert!(rows.iter().all(|row| row.frames > 0));
}

/// A real string through a phone never shows another octave as its own (`T-035`): the low E whose
/// weak odd partials read as an E3, octave known, on one frame in ten, and an A2 that never did.
#[test]
fn a_string_through_the_phone_never_shows_another_octave_as_known() {
    let rows = measure_set(Set::Phone);
    // Judged from the pluck on, in `a_harmonic_shows_its_note`.
    let harmonics: Vec<String> = manifest()
        .into_iter()
        .filter(|f| f.variant == HARMONIC)
        .map(|f| f.id)
        .collect();
    let failing: Vec<&Row> = rows
        .iter()
        .filter(|row| row.frames == 0 || (row.wrong_octave > 0 && !harmonics.contains(&row.id)))
        .collect();
    assert!(
        failing.is_empty(),
        "another octave shown as known: {failing:#?}"
    );
}

/// Every frame of a whole recording, each with its end in ms.
fn frames(fixture: &Fixture) -> Vec<(f64, Frame)> {
    let mut tuner = Tuner::new(
        fixture.sample_rate,
        Selection::Auto(home(&fixture.instrument)),
    );
    let mut frames = Vec::new();
    tuner.push(&samples(fixture), |frame: &Frame| {
        let end = index_to_f64(usize::try_from(frame.end).unwrap());
        let ms = end * 1e3 / f64::from(fixture.sample_rate);
        frames.extend([(ms, *frame)]);
    });
    frames
}

/// Frames whose needle shows the octave below the fixture's reference.
fn on_the_octave_below(fixture: &Fixture) -> usize {
    frames(fixture)
        .into_iter()
        .filter_map(|(_, frame)| frame.display)
        .filter(|&hz| cents(hz, fixture.reference_hz / 2.0).abs() <= GROSS_CENTS)
        .count()
}

/// When the string is plucked, in ms: the first 5 ms whose level is 12 dB over the quietest of the 50 ms
/// before them, and over −35 dBFS, as `T-031` found a pluck.
fn plucked_at(fixture: &Fixture) -> f64 {
    let audio = samples(fixture);
    let block = usize::try_from(fixture.sample_rate / 200).unwrap();
    let levels: Vec<f64> = audio
        .chunks_exact(block)
        .map(|b| 10.0 * (b.iter().map(|&x| f64::from(x).powi(2)).sum::<f64>()).log10())
        .map(|db| db - 10.0 * index_to_f64(block).log10())
        .collect();
    let at = (10..levels.len())
        .find(|&i| {
            let before = levels[i - 10..i].iter().copied().fold(f64::MAX, f64::min);
            levels[i] > -35.0 && levels[i] - before >= 12.0
        })
        .unwrap_or_else(|| panic!("{}: no pluck", fixture.id));
    index_to_f64(at) * 5.0
}

/// **A harmonic shows its note** (`docs/adr/0052`): a string touched at its 5th, 7th or 12th fret is on the
/// needle within 150 ms of the pluck, and for at least three quarters of the second after it. Before, the
/// D string's 7th-fret harmonic took 438 ms and was there for half of it: what is left of the open string
/// made it two strings. From the pluck on, no frame shows another octave as known: before it, the cuts hold
/// the last of the note played before, which a chain that starts there can misread.
#[test]
fn a_harmonic_shows_its_note() {
    let harmonics: Vec<Fixture> = manifest()
        .into_iter()
        .filter(|f| f.variant == HARMONIC)
        .collect();
    assert_eq!(harmonics.len(), 3, "the 5th, the 7th and the 12th fret");
    for fixture in &harmonics {
        let pluck = plucked_at(fixture);
        let near = |hz: f64, cents: fn(f64, f64) -> f64| {
            cents(hz, fixture.reference_hz).abs() <= GROSS_CENTS
        };
        let played: Vec<(f64, Frame)> = frames(fixture)
            .into_iter()
            .filter(|&(ms, _)| ms >= pluck)
            .collect();
        let another_octave = played
            .iter()
            .filter(|(_, frame)| frame.octave == Octave::Known)
            .flat_map(|(_, frame)| [frame.estimate.map(|e| e.frequency_hz), frame.display])
            .flatten()
            .filter(|&hz| near(hz, pitch_class_cents) && !near(hz, cents))
            .count();
        let second: Vec<(f64, bool)> = played
            .iter()
            .take_while(|&&(ms, _)| ms < pluck + 1_000.0)
            .map(|(ms, frame)| (ms - pluck, frame.display.is_some_and(|hz| near(hz, cents))))
            .collect();
        let first = second.iter().find(|(_, on)| *on).map(|&(ms, _)| ms);
        let share =
            index_to_f64(second.iter().filter(|(_, on)| *on).count()) / index_to_f64(second.len());
        report(format_args!(
            "{:<20} first after {first:.0?} ms, {:.0} % of the second",
            fixture.id,
            100.0 * share
        ));
        assert_eq!(another_octave, 0, "{}: another octave, known", fixture.id);
        assert!(
            first.is_some_and(|ms| ms <= 150.0) && share >= 0.75,
            "{}: first after {first:?} ms, {share:.2} of the second",
            fixture.id
        );
    }
}

/// **A real fourth shows no third note** (`docs/adr/0053`): a low E and an A struck together through the
/// phone have a common period an A1 would have at twice its own, and showed that A1, which neither string
/// plays, on 230 needle frames of this cut.
#[test]
fn a_real_fourth_never_shows_the_note_of_its_common_period() {
    let fourths: Vec<Fixture> = manifest()
        .into_iter()
        .filter(|f| f.variant == TWO_STRINGS)
        .collect();
    assert_eq!(fourths.len(), 1);
    for fixture in &fourths {
        // The reference is the upper string's, A2.
        let a1 = on_the_octave_below(fixture);
        assert_eq!(a1, 0, "{}: needle frames on A1", fixture.id);
    }
}

/// A string's octave partial outlives the rest of it: a ukulele's E4 showed an E3, no string of its, on 40
/// needle frames of its last half second (`docs/adr/0052`). Over the whole recording, not its window.
#[test]
fn a_decaying_string_never_shows_the_octave_below_it() {
    let fixture = manifest()
        .into_iter()
        .find(|f| f.id == "ukulele_e4")
        .unwrap();
    let below = on_the_octave_below(&fixture);
    assert_eq!(below, 0, "needle frames an octave low");
}

/// The share of the time the needle shows a note, from its first frame to its last, for which the lock is
/// on, when the string is tuned `off` cents from its target: the reference A4 moves, not the recording.
fn locked_share(fixture: &Fixture, off: f64) -> f64 {
    let own = note::nearest(fixture.reference_hz, 440.0, 0).unwrap().cents;
    let a4 = 440.0 * ((own - off) / 1_200.0).exp2();
    let mut tuner = Tuner::new(
        fixture.sample_rate,
        Selection::Auto(home(&fixture.instrument)),
    );
    let mut lock = NoteLock::new(fixture.sample_rate, DEFAULT_TOLERANCE_CENTS);
    let (mut shown, mut locked) = (0_usize, 0_usize);
    tuner.push(&samples(fixture), |frame: &Frame| {
        let on = lock.observe(frame, a4);
        if frame.display.is_some() {
            shown += 1;
            locked += usize::from(on);
        }
    });
    index_to_f64(locked) / index_to_f64(shown.max(1))
}

/// **The lock, on strings** (`docs/adr/0049`): a plucked string tuned to its own pitch is locked for most of the
/// time it is shown, and one well off is not. A steady tone cannot show this: a string's pitch glides
/// down from its attack and then wanders by a few cents, with stray frames far beyond, and the first
/// lock, which asked for 250 ms without one of them, hardly ever came on for a player.
#[test]
fn a_string_in_tune_is_locked_most_of_the_time_and_one_out_of_tune_is_not() {
    let plucked: Vec<Fixture> = manifest()
        .into_iter()
        .filter(|f| f.instrument != "violin" && f.set != Set::Stress && f.variant != TWO_STRINGS)
        .collect();
    let offs = [0.0, 2.0, -2.0, 6.0, -6.0, 10.0, -10.0];
    let shares: Vec<[f64; 7]> = std::thread::scope(|scope| {
        let handles: Vec<_> = plucked
            .iter()
            .map(|fixture| scope.spawn(move || offs.map(|off| locked_share(fixture, off))))
            .collect();
        handles.into_iter().map(|h| h.join().unwrap()).collect()
    });
    report(format_args!(
        "{:<16} locked, by cents off: {offs:?}",
        "fixture"
    ));
    for (fixture, share) in plucked.iter().zip(&shares) {
        report(format_args!("{:<16} {share:.2?}", fixture.id));
    }
    let mean =
        |column: usize| shares.iter().map(|s| s[column]).sum::<f64>() / index_to_f64(shares.len());
    report(format_args!(
        "{:<16} {:.2?}",
        "mean",
        [0, 1, 2, 3, 4, 5, 6].map(mean)
    ));
    assert!(mean(0) > 0.8, "in tune, locked {:.2} of the time", mean(0));
    for (fixture, share) in plucked.iter().zip(&shares) {
        assert!(
            share[0] > 0.5 && share[5].max(share[6]) < 0.05,
            "{}: {share:.2?}",
            fixture.id
        );
    }
}
