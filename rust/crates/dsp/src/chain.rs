//! The tuner's analysis chain, split where the ring buffer splits it (`docs/AUDIO_ENGINE.md` §2).
//!
//! - [`Front`] runs in the audio callback: the DC block, then the gate. What crosses the ring
//!   buffer is the filtered block *and* the gate's state after it.
//! - [`Analysis`] runs on the analysis thread. It takes each block with its gate state and does:
//!   - the band-limit and the ×4 decimation;
//!   - the frames of every range, and `Mpm` on the selected range's;
//!   - the [`OctaveGuard`] on each estimate, and the [`RangeSelector`], with the frames of the
//!     ranges below the selected one that verify its octave (`docs/adr/0029`);
//!   - the [`Needle`] on the guarded estimate: what the needle shows (`docs/adr/0032`), held while
//!     two strings ring at once (`docs/adr/0033`);
//!   - the report, back to the gate, that the open gate has heard no pitch for a while
//!     ([`Analysis::unpitched`], [`Front::set_unpitched`]).
//!
//! So `engine` owns only the ring and one flag going back, and `session` the thread
//! (`docs/adr/0040`).
//! Both types allocate only in their constructors; processing is allocation-free and panic-free
//! (`tests/no_alloc.rs`).

use std::fmt;

use crate::convert::{index_from_f64, index_to_f64, to_f32};
use crate::filter::{DcBlock, Decimator, FilterError};
use crate::frame::{FrameAssembler, FrameError};
use crate::gate::{GateConfig, GateError, GateState, NoiseGate};
use crate::octave::{
    AFTER_NOTE_CLARITY, CONFIRM_FRAMES, Guarded, Octave, OctaveGuard, REPEATS, SAME_NOTE_CENTS,
    UNVERIFIED_CLARITY,
};
use crate::pitch::{Mpm, MpmConfig, MpmError, PitchEstimate, partial_near};
use crate::range::{
    DECIMATION, LOWEST_FUNDAMENTAL_HZ, Observation, Path, Range, RangeSelector, RangeTable,
};
use crate::smooth::Needle;

/// Seconds the gate may stay open with no pitch shown before the analysis calls it noise and
/// the gate's floor learns from it ([`NoiseGate::set_unpitched`]). Long enough that a note's
/// attack, or a scan through the ranges (at most 150 ms per range), never counts; as long as the
/// floor's own memory, so the room is learned on the same time scale it is forgotten.
pub const UNPITCHED_SECONDS: f64 = 2.0;

/// The least share of a frame's power ([`crate::pitch::Partial::share`]) at a reading's own
/// frequency for a third or a quarter of the locked note to be a string, not two strings' common
/// period (`docs/adr/0033`). The common period of two strings has none: measured, at most
/// 10⁻⁵ of the frame. A string has its fundamental, weak or not: a guitar's low E with a weak one,
/// ringing under the E4 it is a quarter of, is 0.03.
pub const FUNDAMENTAL_SHARE: f64 = 1e-3;

/// Bins of a window (its rate over its length) a fundamental must lie above for
/// [`partial_near`] to tell it from its own octave: a Hann window's main lobe is four bins wide.
/// 40 Hz in Low's window. Below it a common period is never taken for a string: a weak low B's
/// peak, alone, lands 27.5 ¢ sharp, and G2's third, 32.67 Hz, over a low B, reads as one.
pub const RESOLVED_BINS: f64 = 4.0;

/// The least share of a frame's power at 3f, against the locked string's at 2f, for a reading
/// half the locked note to be a fifth's common period (`docs/adr/0034`): a string plucked a fifth
/// above the locked one rings about as loud as it. A partial of a string ringing in sympathy is
/// far weaker: a ukulele's E4, whose octave partial is 3 × 220 Hz, under its A4.
pub const FIFTH_UPPER_SHARE: f64 = 0.25;

/// A reading whose clarity is under this fraction of the NSDF's peak at twice its period is half a
/// period, or two sounds (`docs/adr/0038`): a note is as periodic at its period as at twice it.
pub const HALF_PERIOD: f32 = 0.98;

/// The least share of a frame's power in one partial for the frame to be that partial alone, and so one
/// string (`docs/adr/0052`): no second string sounds within 6 dB of it. A string touched at a node, a
/// harmonic, is one; no open string of the phone's takes is, past its second partial.
pub const LONE_SHARE: f64 = 0.8;

/// How near, in cents, two measures of one partial lie: a lone one in its range's window and in Low's,
/// and a whole multiple of two strings' common period.
pub const AGREES_CENTS: f64 = 25.0;

/// The highest multiple of a reading looked at for a partial that is alone ([`LONE_SHARE`]).
const LONE_MULTIPLES: u32 = 8;

/// What a range read in one frame.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Reading {
    estimate: PitchEstimate,
    /// The frame is clearly more periodic an octave below, and nothing proves a string there: the
    /// octave is not known, and this reading vouches for none.
    undecided: bool,
}

/// What sounds an octave below a reading (`docs/adr/0038`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Below {
    String,
    Hint,
    Nothing,
}

/// What two strings ringing at once rang over: the chord latch of [`Analysis`].
#[derive(Debug, Clone, Copy, PartialEq)]
enum Over {
    /// The note locked before, as it locked ([`OctaveGuard::anchor`]).
    Note(f64),
    /// No note: the two were struck together, and no note had locked to hold (`docs/adr/0034`).
    Nothing,
}

/// Why a chain could not be built.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum ChainError {
    /// A filter, or the range table: an unsupported rate, in practice.
    Filter(FilterError),
    /// The gate's configuration.
    Gate(GateError),
    /// A frame shape.
    Frame(FrameError),
    /// A detector's configuration.
    Mpm(MpmError),
}

impl fmt::Display for ChainError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Filter(error) => write!(f, "filter: {error}"),
            Self::Gate(error) => write!(f, "gate: {error}"),
            Self::Frame(error) => write!(f, "frames: {error}"),
            Self::Mpm(error) => write!(f, "detector: {error}"),
        }
    }
}

impl std::error::Error for ChainError {}

impl From<FilterError> for ChainError {
    fn from(error: FilterError) -> Self {
        Self::Filter(error)
    }
}

impl From<GateError> for ChainError {
    fn from(error: GateError) -> Self {
        Self::Gate(error)
    }
}

impl From<FrameError> for ChainError {
    fn from(error: FrameError) -> Self {
        Self::Frame(error)
    }
}

impl From<MpmError> for ChainError {
    fn from(error: MpmError) -> Self {
        Self::Mpm(error)
    }
}

/// The real-time side: DC block, then gate.
///
/// ```
/// use diapason_dsp::chain::Front;
/// use diapason_dsp::gate::{GateConfig, GateState};
///
/// let mut front = Front::new(48_000, GateConfig::default())?;
/// let mut block = [0.1_f32; 480]; // a DC step at −20 dBFS: the gate opens, the DC goes
/// assert_eq!(front.process(&mut block), GateState::Open);
/// assert!(block[479].abs() < 0.1);
/// # Ok::<(), diapason_dsp::chain::ChainError>(())
/// ```
#[derive(Debug, Clone)]
pub struct Front {
    dc: DcBlock,
    gate: NoiseGate,
}

impl Front {
    /// The front end for `sample_rate`.
    ///
    /// # Errors
    ///
    /// [`ChainError`] for a rate the DC block or the gate rejects, or a bad gate configuration.
    pub fn new(sample_rate: u32, gate: GateConfig) -> Result<Self, ChainError> {
        Ok(Self {
            dc: DcBlock::new(sample_rate)?,
            gate: NoiseGate::new(sample_rate, gate)?,
        })
    }

    /// Filter `block` in place and run the gate over it; return the gate's state after the block,
    /// which travels across the ring buffer with it.
    pub fn process(&mut self, block: &mut [f32]) -> GateState {
        self.dc.process(block);
        self.gate.process(block);
        self.gate.state()
    }

    /// Pass on [`Analysis::unpitched`] (see [`NoiseGate::set_unpitched`]).
    pub fn set_unpitched(&mut self, unpitched: bool) {
        self.gate.set_unpitched(unpitched);
    }

    /// The gate, for its levels and thresholds.
    #[must_use]
    pub fn gate(&self) -> &NoiseGate {
        &self.gate
    }
}

/// How [`Analysis`] picks its range.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Selection {
    /// Always this range, and only its path runs: a range locked by hand, and how the accuracy
    /// and latency tests measure one range. No range below it is analysed, so nothing verifies an
    /// octave: an estimate the range cannot test itself stays [`Octave::Ambiguous`] for as long as
    /// it lasts (a low E, 82.41 Hz, in `Fixed(Range::Mid)`). That is the decision, not a gap: a
    /// range locked by hand has given up the ranges that could tell.
    Fixed(Range),
    /// The [`RangeSelector`], starting at, and returning to on silence, this home range.
    Auto(Range),
}

/// One analysed frame of the selected range.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Frame {
    /// Input samples taken when the frame completed: its time on the audio clock.
    pub end: u64,
    /// The range it was analysed in.
    pub range: Range,
    /// What `Mpm` found, through the octave guard: `None` also while a jump waits for confirmation
    /// (`crate::octave`). Its frequency is `frequency_raw` (`docs/AUDIO_ENGINE.md` §3).
    pub estimate: Option<PitchEstimate>,
    /// `frequency_display`, in hertz: the estimate through the [`Needle`]'s median and one-euro
    /// filter. `None` with no estimate, and while a new note's first frames come in.
    pub display: Option<f64>,
    /// Whether the estimate's octave is known, or only its pitch class and cents
    /// (`docs/PRODUCT_SPEC.md` §2, `ambiguous octave`). [`Octave::Known`] when there is no estimate.
    pub octave: Octave,
    /// Two strings ring at once: a range read their common period within its last window, and the
    /// chain withheld it (`docs/adr/0033`). The estimate is `None`, so nothing locks on it, and the
    /// display holds the last value the needle showed of the note that rang before, flagged
    /// [`Octave::Ambiguous`]. Struck together from silence, no note rang before, and the display
    /// shows none (`docs/adr/0034`).
    pub held: bool,
}

/// The analysis side. Under [`Selection::Auto`] both filters and all three frame assemblers run on
/// every sample, so a range switch finds its window already full and costs one hop, not a window
/// (`docs/adr/0028`). Frames are analysed only for the selected range, and only while the gate is
/// open. Each frame of a range below the selected one is analysed too, as a verifier: Mid and Low
/// under High, Low under Mid. They decide the octave of estimates the selected range cannot test
/// and catch a range locked on the octave above ([`RangeSelector::observe_verifier`]). Each
/// estimate passes the [`OctaveGuard`] first, with its NSDF's peaks at τ/2 and 2τ
/// ([`Mpm::peak_near`]).
///
/// ```
/// use diapason_dsp::chain::{Analysis, Selection};
/// use diapason_dsp::gate::GateState;
/// use diapason_dsp::range::Range;
/// use diapason_dsp::synth::sine;
///
/// let mut analysis = Analysis::new(48_000, Selection::Auto(Range::Mid))?;
/// let mut tone = vec![0.0_f32; 4_800];
/// sine(&mut tone, 110.0, 48_000, 0.5, 0.0);
/// let mut last = None;
/// analysis.push(&tone, GateState::Open, |frame| last = frame.estimate);
/// assert!((last.expect("a clear A2").frequency_hz - 110.0).abs() < 0.01);
/// # Ok::<(), diapason_dsp::chain::ChainError>(())
/// ```
pub struct Analysis {
    table: RangeTable,
    selection: Selection,
    selector: RangeSelector,
    decimator: Decimator,
    band_limit: Decimator,
    frames: [FrameAssembler; 3],
    detectors: [Mpm; 3],
    guard: OctaveGuard,
    display: Needle,
    /// The latest clear reading of each range below the selected one (Low, Mid), in hertz, and
    /// the stream position of its frame: what corroborates a blind estimate
    /// ([`Self::corroborated`]).
    below: [Option<(f64, u64)>; 2],
    /// Low's latest reading as a verifier did not vouch for its octave ([`Self::vouches`]).
    low_doubts: bool,
    /// The clarity of the current range's latest estimate, before any test: what a watcher's
    /// reading must exceed ([`RangeSelector::observe_watcher`]).
    current_clarity: Option<f32>,
    /// The position up to which a chord's common period is within the window of the range that read
    /// it ([`Self::in_chord`]).
    chord_until: u64,
    /// The locked note a chord was read over ([`OctaveGuard::anchor`]), or [`Over::Nothing`] if
    /// the strings were struck together: until another note locks, the two strings may still both ring ([`Self::in_chord`]), even
    /// once the guard forgets the old note, whose string may still beat under the new one.
    chord_over: Option<Over>,
    /// The longest common period read of the two strings, struck together, that [`Over::Nothing`] stands
    /// for, in hertz: while they ring, no multiple of it is a note of its own (`docs/adr/0053`).
    chord_period: Option<f64>,
    /// Since when suspected common periods have had no fundamental, and from when that is longer
    /// than one takes to resolve: then the two strings are taken to ring, and frames are held
    /// ([`Frame::held`]). Before, a low string just plucked may only not be resolved yet.
    chord_since: Option<(u64, u64)>,
    /// Suspected common periods in a row that had a fundamental: [`CONFIRM_FRAMES`] of them and
    /// a string is sounding there, so the strings are no longer taken to ring together.
    strings: usize,
    /// What the needle last showed of the locked note ([`OctaveGuard::is_anchor_note`]): the last
    /// confident estimate, which a [`Frame::held`] frame shows.
    confident: Option<f64>,
    position: u64,
    gate: GateState,
    /// The end of the block the gate last opened in, from closed or from its hold: no earlier than
    /// an onset ([`GateState::Holding`] takes nothing new to be played).
    opened_at: u64,
    /// The position of the latest frame that showed a pitch, or of the latest closed-gate block.
    pitched_at: u64,
    unpitched_after: u64,
}

impl fmt::Debug for Analysis {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Analysis")
            .field("table", &self.table)
            .field("selection", &self.selection)
            .field("current", &self.current())
            .field("position", &self.position)
            .finish_non_exhaustive()
    }
}

/// The index of a range's assembler and detector.
fn slot(range: Range) -> usize {
    match range {
        Range::Low => 0,
        Range::Mid => 1,
        Range::High => 2,
    }
}

impl Analysis {
    /// The analysis side for `sample_rate`, one of [`crate::range::SUPPORTED_RATES`].
    ///
    /// # Errors
    ///
    /// [`ChainError::Filter`] for an unsupported rate.
    pub fn new(sample_rate: u32, selection: Selection) -> Result<Self, ChainError> {
        let table = RangeTable::new(sample_rate)?;
        let home = match selection {
            Selection::Fixed(range) | Selection::Auto(range) => range,
        };
        let [low, mid, high] = Range::ALL.map(|range| table.spec(range));
        let frames = [
            FrameAssembler::new(low.window, low.hop)?,
            FrameAssembler::new(mid.window, mid.hop)?,
            FrameAssembler::new(high.window, high.hop)?,
        ];
        let detectors = [
            Mpm::new(MpmConfig::with_window(low.window))?,
            Mpm::new(MpmConfig::with_window(mid.window))?,
            Mpm::new(MpmConfig::with_window(high.window))?,
        ];
        let unpitched_after = index_from_f64((UNPITCHED_SECONDS * f64::from(sample_rate)).round());
        Ok(Self {
            selector: RangeSelector::new(&table, home),
            decimator: table.decimator()?,
            band_limit: table.band_limit()?,
            frames,
            detectors,
            guard: OctaveGuard::new(),
            display: Needle::new(sample_rate),
            below: [None; 2],
            low_doubts: false,
            current_clarity: None,
            chord_until: 0,
            chord_over: None,
            chord_period: None,
            chord_since: None,
            strings: 0,
            confident: None,
            table,
            selection,
            position: 0,
            gate: GateState::Closed,
            opened_at: 0,
            pitched_at: 0,
            unpitched_after: u64::try_from(unpitched_after).unwrap_or(u64::MAX),
        })
    }

    /// The range table in use.
    #[must_use]
    pub fn table(&self) -> &RangeTable {
        &self.table
    }

    /// The range the next frame is analysed in.
    #[must_use]
    pub fn current(&self) -> Range {
        match self.selection {
            Selection::Fixed(range) => range,
            Selection::Auto(_) => self.selector.current(),
        }
    }

    /// Input samples taken so far: the audio clock.
    #[must_use]
    pub fn position(&self) -> u64 {
        self.position
    }

    /// Whether the gate has been open for [`UNPITCHED_SECONDS`] with no pitch shown: the open
    /// gate is hearing noise. The engine hands this to [`Front::set_unpitched`].
    #[must_use]
    pub fn unpitched(&self) -> bool {
        self.gate.is_open() && self.position.saturating_sub(self.pitched_at) >= self.unpitched_after
    }

    /// Take `block`, with the gate's state after it ([`Front::process`]), and hand each analysed
    /// frame of the selected range to `on_frame`.
    pub fn push(&mut self, block: &[f32], gate: GateState, mut on_frame: impl FnMut(&Frame)) {
        if self.gate != GateState::Open && gate == GateState::Open {
            self.opened_at = self
                .position
                .saturating_add(u64::try_from(block.len()).unwrap_or(u64::MAX));
        }
        self.gate = gate;
        for &sample in block {
            self.position += 1;
            if self.runs(Path::Full)
                && let Some(full) = self.band_limit.process_sample(sample)
            {
                self.feed(Range::High, full, &mut on_frame);
            }
            if self.runs(Path::Decimated)
                && let Some(decimated) = self.decimator.process_sample(sample)
            {
                self.feed(Range::Low, decimated, &mut on_frame);
                self.feed(Range::Mid, decimated, &mut on_frame);
            }
        }
        if !gate.is_open() {
            self.pitched_at = self.position;
        }
    }

    fn runs(&self, path: Path) -> bool {
        match self.selection {
            Selection::Fixed(range) => range.path() == path,
            Selection::Auto(_) => true,
        }
    }

    /// `range`'s reading of the frame it just completed.
    fn analyse(&mut self, range: Range) -> Option<Reading> {
        let rate = self.table.spec(range).analysis_rate;
        let index = slot(range);
        let window = self.frames.get(index)?.window();
        let pick = self.detectors.get_mut(index)?.analyze(window, rate)?;
        Some(self.fundamental(range, pick))
    }

    /// `pick`, or the note an octave below it that `Mpm` passed over (`docs/adr/0038`). `Mpm` takes
    /// the first NSDF peak within 0.9 of the highest, and a string whose odd partials hold under
    /// about 5 % of its energy has one at half its period: a low E through a phone's microphone.
    ///
    /// Where the NSDF is clearly higher at twice `pick`'s period ([`HALF_PERIOD`]), the odd partials
    /// of the note an octave below decide ([`Self::below_it`]): a string there is the reading, and a
    /// hint of one leaves the octave undecided.
    ///
    /// Or the one partial that is all there is of the frame, at a multiple of `pick` ([`Self::lone_multiple`]).
    fn fundamental(&self, range: Range, pick: PitchEstimate) -> Reading {
        if let Some(estimate) = self.lone_multiple(range, &pick) {
            return Reading {
                estimate,
                undecided: false,
            };
        }
        let low = pick.frequency_hz / 2.0;
        // A string left ringing an octave below the one just plucked sounds the same partials
        // (`docs/adr/0029`): only having heard the upper one enter tells the two apart.
        let double = self
            .longer_period(range, &pick)
            .filter(|double| pick.clarity < HALF_PERIOD * double.clarity)
            .filter(|_| !self.guard.octave_above_entered(low));
        let (estimate, undecided) = match double.map(|double| (double, self.below_it(low))) {
            Some((double, Below::String)) => (double, false),
            Some((_, Below::Hint)) => (pick, true),
            Some((_, Below::Nothing)) | None => (pick, false),
        };
        Reading {
            estimate,
            undecided,
        }
    }

    /// The partial that is alone in the frame ([`Self::is_lone`]), if it is a multiple of `pick` and no string
    /// sounds at `pick` itself (`docs/adr/0052`). A string touched at its 7th fret sounds its third partial
    /// and hardly another; what is left of the open string, and the room, lengthen the period `Mpm`
    /// picks to two or three of the harmonic's, which then reads as two strings. With another note
    /// locked nothing is looked for: two strings ring at multiples of a common period too.
    ///
    /// A partial with [`LONE_SHARE`] of the power puts the NSDF at its period at `2 · LONE_SHARE − 1` or
    /// more, whatever the rest is: one look at each multiple rules out nearly every frame.
    fn lone_multiple(&self, range: Range, pick: &PitchEstimate) -> Option<PitchEstimate> {
        let hz = pick.frequency_hz;
        (2..=LONE_MULTIPLES).find_map(|multiple| {
            let k = f64::from(multiple);
            let lag = pick.period_samples / k;
            let may_be = f64::from(self.value_at(range, lag)) >= 2.0 * LONE_SHARE - 1.0
                && (self.guard.anchor().is_none() || self.guard.is_anchor_note(k * hz));
            (may_be && self.is_lone(range, k * hz) && !self.string_under(range, hz, multiple))
                .then(|| self.peak_near(range, lag))?
        })
    }

    /// Whether a string sounds at `hz`, under its partial `multiple` that holds nearly all the power. Its
    /// third partial tells: under a second of 80 % or more, a low E through a phone keeps about 2 to 5 % of
    /// its power there, and a harmonic under 0.1 %. Its fundamental does not tell: either can have 1 % at
    /// it, the harmonic from the open string it was touched on. Where the third is the one that is
    /// alone, the fundamental has to. Two strings struck together ([`Self::struck`]) have none at all.
    fn string_under(&self, range: Range, hz: f64, multiple: u32) -> bool {
        let telling = if multiple == 3 { hz } else { 3.0 * hz };
        self.rings(Range::Low, telling) && !self.struck(range, hz)
    }

    /// Whether the frame is one partial, at `hz`: it holds [`LONE_SHARE`] of the power in `range`, and most of
    /// it in Low's window, at the same pitch. `range` alone cannot tell: in High's 19 ms two strings a
    /// fourth apart are one peak. Low's window takes them apart, and the beat between them moves the
    /// shorter one's reading off it.
    fn is_lone(&self, range: Range, hz: f64) -> bool {
        let rate = self.table.spec(Range::Low).analysis_rate;
        self.partial_share(range, hz, 1.0) >= LONE_SHARE
            && self
                .frames
                .get(slot(Range::Low))
                .and_then(|frames| partial_near(frames.window(), rate, hz))
                .is_some_and(|partial| partial.share >= 0.5 && agrees(partial.frequency_hz, hz))
    }

    /// The NSDF's peak at twice `pick`'s period, if it is the higher. The NSDF as it stands at the two
    /// lags rules out nearly every frame first: a refined peak costs a pass over the window.
    fn longer_period(&self, range: Range, pick: &PitchEstimate) -> Option<PitchEstimate> {
        let lag = pick.period_samples;
        let higher = self.searches_double(range, pick)
            && self.value_at(range, lag) < self.value_at(range, 2.0 * lag);
        higher
            .then(|| self.peak_near(range, 2.0 * lag))?
            .filter(|double| pick.clarity < double.clarity)
    }

    /// What sounds at `hz`, an octave below a reading, by its odd partials: the even ones are the
    /// reading's own. A string sounds its fundamental, or its third and fifth. The third alone is a
    /// hint: a fifth's upper string sounds there (A2 and E3 over A1). In Low's window, the longest:
    /// a shorter one runs neighbours an octave apart together.
    fn below_it(&self, hz: f64) -> Below {
        let at = |k: f64| self.rings(Range::Low, k * hz);
        if at(1.0) {
            Below::String
        } else if !at(3.0) {
            Below::Nothing
        } else if at(5.0) {
            Below::String
        } else {
            Below::Hint
        }
    }

    /// Whether the range the next frame is analysed in, if not `range`, can test the octave below `hz`.
    fn known_after(&self, range: Range, hz: f64) -> bool {
        let next = self.current();
        next == range || self.table.tests_octave(next, hz)
    }

    /// Whether a verifier's `reading` makes the octave of the current pitch known: not if it is
    /// undecided itself, nor if the frame is at all more periodic an octave below and a string
    /// sounds there, unless the current note entered over that string and has stood since
    /// ([`RangeSelector::stands`]). Low, which hears the longest window, overrules Mid.
    fn vouches(&mut self, range: Range, reading: &Reading) -> bool {
        let hz = reading.estimate.frequency_hz;
        // Of another pitch than the current one, it makes no octave known either way.
        let asked = self
            .selector
            .pitch()
            .is_some_and(|pitch| (1_200.0 * (hz / pitch).log2()).abs() <= SAME_NOTE_CENTS);
        if !asked {
            return !reading.undecided;
        }
        let vouches = !reading.undecided
            && if self.guard.octave_above_entered(hz / 2.0) {
                self.selector.stands(self.position)
            } else {
                self.selector.verified(self.current(), hz)
                    || self.longer_period(range, &reading.estimate).is_none()
                    || self.below_it(hz / 2.0) != Below::String
            };
        if range == Range::Low {
            self.low_doubts = !vouches;
        }
        vouches && !self.low_doubts
    }

    fn feed(&mut self, range: Range, sample: f32, on_frame: &mut impl FnMut(&Frame)) {
        let completed = self
            .frames
            .get_mut(slot(range))
            .is_some_and(|frames| frames.push_sample(sample));
        if !completed {
            return;
        }
        let current = self.current();
        if range == current {
            if !self.gate.is_open() {
                self.guard.reset();
                self.display.reset();
                self.release_chord();
                self.observe(Observation::Silent);
                return;
            }
            let (estimate, octave) = self.judge(range);
            // Another note has locked: whatever rang with the old one, this one is no chord.
            if self.chord_over.is_some_and(|over| {
                self.guard.anchor().is_some()
                    && match over {
                        Over::Note(hz) => !self.guard.is_anchor_note(hz),
                        Over::Nothing => true,
                    }
            }) {
                self.release_chord();
            }
            let held = estimate.is_none()
                && self.in_chord()
                && self
                    .chord_since
                    .is_some_and(|(_, confirmed)| self.position >= confirmed);
            // A held frame leaves the needle's history alone: no miss, so the note it held goes on
            // when the chord resolves back to it.
            let display = if held {
                self.confident
            } else {
                self.display
                    .update(estimate.map(|e| e.frequency_hz), self.position)
            };
            if let (Some(e), Some(shown)) = (estimate, display)
                && self.guard.is_anchor_note(e.frequency_hz)
            {
                self.confident = Some(shown);
            }
            // Only what is shown is a pitch. `Mpm` finds one in noise now and then, and so does the chord
            // test: counted, either would keep a room from ever being unpitched (`docs/adr/0046`).
            if display.is_some() {
                self.pitched_at = self.position;
            }
            // While two strings ring the octave is not decided: a held frame shows the letter and the
            // cents of the note held, not its octave (a low E under the E4 it is a quarter of).
            let octave = if held { Octave::Ambiguous } else { octave };
            on_frame(&Frame {
                end: self.position,
                range,
                estimate,
                display,
                octave,
                held,
            });
        } else if matches!(self.selection, Selection::Auto(_))
            && self.gate.is_open()
            && range < current
        {
            // A verifier's reading must pass the same tests, or a chord's would verify an octave.
            let read = self.analyse(range);
            if range == Range::Low {
                self.low_doubts = false;
            }
            let analysed = read.map(|r| r.estimate);
            if let Some(e) = analysed {
                self.guard.heard(e.frequency_hz);
            }
            let chord = self.chord(range, analysed);
            let raw = analysed.filter(|e| !chord && self.within_range(range, e));
            if let (Some(below), Some(e)) = (self.below.get_mut(slot(range)), raw) {
                *below = Some((e.frequency_hz, self.position));
            }
            let reading = raw
                .filter(|e| self.proven(range, e) && self.one_string(range, e))
                .map(|e| e.frequency_hz);
            let vouches = read.is_some_and(|r| self.vouches(range, &r));
            self.selector
                .observe_verifier(range, reading, vouches, self.position);
            if self.selector.current() != current {
                self.guard.switched();
            }
        } else if matches!(self.selection, Selection::Auto(_))
            && self.gate.is_open()
            && current.above() == Some(range)
        {
            let reading = self
                .analyse(range)
                .map(|r| r.estimate)
                .filter(|e| self.within_range(range, e))
                .map(|e| (e.frequency_hz, e.clarity));
            self.selector
                .observe_watcher(range, reading, self.current_clarity, self.position);
            if self.selector.current() != current {
                self.guard.switched();
            }
        }
    }

    /// The selected range's frame: `Mpm`, the octave guard, the selector, then the octave.
    fn judge(&mut self, range: Range) -> (Option<PitchEstimate>, Octave) {
        let lock = self.selector.held_frames(range);
        let after_a_note = self.guard.after_a_note();
        // A period longer than the lowest note's is a common period of two notes, not a string; an
        // estimate the range cannot test the octave of is taken only from `UNVERIFIED_CLARITY`; and
        // after a note, which may still sound, an estimate near it must be a period, which a
        // chord's is not (`OctaveGuard::must_repeat`).
        let read = self.analyse(range);
        let undecided = read.is_some_and(|r| r.undecided);
        let analysed = read.map(|r| r.estimate);
        self.current_clarity = analysed.map(|e| e.clarity);
        if let Some(e) = analysed {
            self.guard.heard(e.frequency_hz);
        }
        let chord = self.chord(range, analysed);
        // Struck together from silence: no note locked, so `chord` left none.
        let struck = chord && self.guard.anchor().is_none();
        let raw = analysed.filter(|pick| self.within_range(range, pick));
        let pick =
            raw.filter(|pick| !chord && self.proven(range, pick) && self.one_string(range, pick));
        let guarded = if let Some(pick) = pick {
            let up = self.peak_near(range, pick.period_samples / 2.0);
            let down = self.peak_near(range, pick.period_samples * 2.0);
            let half = self.value_at(range, pick.period_samples / 2.0);
            self.guard.judge(pick, up, down, half, lock)
        } else {
            self.guard.miss(lock);
            None
        };
        let hz = guarded.map(|g| g.estimate.frequency_hz);
        // An estimate under `UNVERIFIED_CLARITY` in the range's band is shown (the locked note in
        // noise, or a blind one a lower range reads too, `Self::corroborated`), but once the
        // selector has a pitch it is withheld from it: no evidence of a change of note, nor that a
        // held note goes on. Taken as a pitch, it restarts or delays the verifiers' freshness:
        // High's 0.6-clear E3 after an E4 delayed Mid by 25 ms. Out of the band it moves the chain
        // as any pitch does: a quiet melody note entering over a bass is first read faint, by the
        // bass's range. (Before `Observation::Holding`, counted as a miss, a string's last faint
        // frames after a 0.15 s gap scanned away from the next note's range: A3 → A2 151 ms, not
        // 79. Since then no gated test needs this rule, as a miss or as a pitch: `T-003c`.)
        let faint = raw.is_some_and(|pick| {
            pick.clarity < UNVERIFIED_CLARITY && self.table.holds(range, pick.frequency_hz)
        }) && self.selector.pitch().is_some();
        // A pitch the range hears but may not show yet is not a miss (`Observation::Withheld`), nor
        // is a frame without one while the gate only holds (`Observation::Holding`). Two strings
        // struck together move the selector as their reading did before `docs/adr/0034`: from
        // silence it has nothing to hold, and a single note it misjudges must scan as it would.
        let observation = match (hz, raw) {
            (Some(_), _) if faint => Observation::Withheld,
            (Some(hz), _) => Observation::Pitch(hz),
            (None, Some(pick)) if struck && pick.clarity >= UNVERIFIED_CLARITY => {
                Observation::Pitch(pick.frequency_hz)
            }
            (None, Some(_)) => Observation::Withheld,
            (None, None) if self.gate == GateState::Holding => Observation::Holding,
            (None, None) => Observation::Unclear,
        };
        self.observe(observation);
        if self.current() != range {
            self.guard.switched();
        }
        let octave = match guarded {
            Some(Guarded {
                ambiguous: true, ..
            }) => Octave::Ambiguous,
            Some(Guarded { estimate, .. }) => {
                let hz = estimate.frequency_hz;
                let verified = matches!(self.selection, Selection::Auto(_))
                    && self.selector.verified(range, hz);
                // After a note, a period the range cannot test for repeating may be a chord's:
                // provisional until a verifier, which can, reads it. Low has none below it.
                let provisional =
                    after_a_note && range != Range::Low && !self.searches_double(range, &estimate);
                let below = self.guard.is_ringing_below(hz);
                if !below && (verified || (self.table.tests_octave(range, hz) && !provisional)) {
                    Octave::Known
                } else {
                    Octave::Ambiguous
                }
            }
            None => Octave::Known,
        };
        let shown = guarded.map(|g| g.estimate.frequency_hz);
        self.guard.shown(
            shown,
            octave == Octave::Known,
            lock,
            self.forget_frames(range),
        );
        // Nor is an octave known if the range taking over could not test it: Mid's first reading of a
        // note above its band. Both doubts are the frame's, not the guard's: a fifth's lower string
        // is undecided too, and the guard must lock it to know the chord (`docs/adr/0033`).
        let doubted = |hz| undecided || !self.known_after(range, hz);
        let octave = if shown.is_some_and(doubted) {
            Octave::Ambiguous
        } else {
            octave
        };
        (guarded.map(|g| g.estimate), octave)
    }

    /// Whether `analysed`, `range`'s reading, is the common period of two strings ringing at once
    /// (`docs/adr/0033`, `0034`). If so, frames without an estimate are [`Frame::held`].
    /// - After a note: 3/2, 3 or 4 times it is the locked note ([`OctaveGuard::is_common_period`]),
    ///   which still sounds, and it has no fundamental of its own ([`Self::sounds`]). Or the
    ///   locked note is twice it ([`OctaveGuard::is_octave_common_period`]), a fifth up: no
    ///   string sounds there, and the upper string rings at 3f ([`FIFTH_UPPER_SHARE`]). A fifth
    ///   is withheld, and every frame must repeat, but the needle holds nothing.
    /// - With no note locked, there is nothing to suspect it against: it is two strings struck
    ///   together if it says so itself ([`Self::struck`]).
    fn chord(&mut self, range: Range, analysed: Option<PitchEstimate>) -> bool {
        let Some(hz) = analysed.map(|e| e.frequency_hz) else {
            return false;
        };
        let Some(anchor) = self.guard.anchor() else {
            if self.undecided(range, hz) {
                return false;
            }
            if !self.struck(range, hz) {
                // A string sounds there. One no range can test at 2τ (`Self::one_string`), below
                // 40 Hz, can never lock and so release the strum: confirmed, it releases it.
                if self.chord_over == Some(Over::Nothing) && !self.testable(range, hz) {
                    self.string_sounds();
                }
                return false;
            }
            self.latch(range, hz);
            self.chord_period = Some(self.chord_period.map_or(hz, |longest| longest.min(hz)));
            if self.chord_over.is_none() {
                // No note rang before them, so there is none to hold: a forgotten one is not.
                self.confident = None;
                self.chord_over = Some(Over::Nothing);
            }
            return true;
        };
        // A real string an octave below, plucked after a gap, is no fifth's period until it can
        // be told from one; while a chord is latched, a dip of the gate is no new string.
        let fifth = self.guard.is_octave_common_period(hz)
            && (self.chord_over.is_some() || !self.undecided(range, hz));
        if !fifth && !self.guard.is_common_period(hz) {
            return false;
        }
        // A note left for one a fifth below it is no chord: the old string has stopped. Only the
        // latch goes: this test flickers under a near-miss chord (G2 over a low B), so the last
        // reading's window still asks for one string, and a held needle keeps its value.
        if !self.rings(range, anchor) {
            self.chord_over = None;
            self.chord_since = None;
            return false;
        }
        let at = |k: f64| self.sounds_partial(range, hz, k);
        // Half the locked note: a string there sounds its fundamental, or, with the microphone's
        // high-pass, 2f, 3f and 5f. It is a fifth's common period only if the upper string rings
        // at 3f about as loud as the locked one at 2f (`FIFTH_UPPER_SHARE`). Anything else, the
        // locked string read an octave low, is the octave guard's, as before `docs/adr/0034`.
        let string = self.sounds(range, hz) || (fifth && at(2.0) && at(3.0) && at(5.0));
        if string {
            self.string_sounds();
            return false;
        }
        let upper = self.partial_share(range, hz, 3.0);
        if fifth && (upper <= 0.0 || upper < FIFTH_UPPER_SHARE * self.partial_share(range, hz, 2.0))
        {
            return false;
        }
        self.guard.ringing();
        self.latch(range, hz);
        self.chord_over = Some(Over::Note(anchor));
        if fifth {
            // Withheld, and every frame must repeat, but the needle holds nothing: a leap down a
            // fourth (C3 → G2, a pinch) reads the same while its window holds both, and the held
            // C3 would show once it holds only G2.
            self.chord_since = None;
        }
        true
    }

    /// A string sounds at a reading suspected of being a common period. [`CONFIRM_FRAMES`] in a
    /// row, and whatever rang before is no chord with it.
    fn string_sounds(&mut self) {
        self.strings += 1;
        if self.strings >= CONFIRM_FRAMES {
            self.release_chord();
        }
    }

    /// `range` read `hz`, two strings' common period: they ring for at least its window, and from
    /// once `hz` would have resolved ([`Self::resolving_samples`]) the frames are held.
    fn latch(&mut self, range: Range, hz: f64) {
        self.strings = 0;
        if self.position > self.chord_until {
            self.chord_since = None;
        }
        let resolve = self.resolving_samples(range, hz);
        self.chord_since
            .get_or_insert((self.position, self.position + resolve));
        self.chord_until = self.position + self.selector.span(range);
    }

    /// Whether the onset is too recent for the partials of `hz` to decide anything: until the onset has
    /// passed through the filters and fills the tail the test reads, the tail holds what came
    /// before it, silence or a gap. An undecided test rejects nothing, so a single note pays
    /// nothing (owner, 2026-10-25).
    fn undecided(&self, range: Range, hz: f64) -> bool {
        let delay = self
            .table
            .group_delay(Path::Decimated)
            .max(self.table.group_delay(Path::Full));
        let needed = self
            .resolving_samples(range, hz)
            .saturating_add(u64::try_from(delay).unwrap_or(u64::MAX));
        self.position.saturating_sub(self.opened_at) < needed
    }

    /// Two strings no longer ring together: the old one stopped, a string sounds at the reading,
    /// another note locked, or the gate closed. Nothing is held, nor must repeat, any more.
    fn release_chord(&mut self) {
        self.chord_until = 0;
        self.chord_over = None;
        self.chord_period = None;
        self.chord_since = None;
        self.strings = 0;
        self.confident = None;
    }

    /// Input samples it takes [`Self::sounds`] to resolve `hz` from its octave: the latest
    /// [`RESOLVED_BINS`] periods of the bin width, at the rate of the window it would use.
    fn resolving_samples(&self, range: Range, hz: f64) -> u64 {
        let spec = self.table.spec(range);
        let factor = match spec.path {
            Path::Decimated => DECIMATION,
            Path::Full => 1,
        };
        let needed = index_from_f64((RESOLVED_BINS * f64::from(spec.analysis_rate) / hz).ceil());
        let samples = needed
            .saturating_mul(factor)
            .min(self.table.spec(Range::Low).window * DECIMATION);
        u64::try_from(samples).unwrap_or(u64::MAX)
    }

    /// Whether two strings may be ringing together: a range read their common period within its
    /// window, or since then no other note has locked and the one they rang over is remembered.
    /// The second keeps the old string's beating off the new one: a D3 sine 10 dB under the G3
    /// it was a fourth below bent High's estimate of G3 by up to 65 ¢, after every range had
    /// stopped reading their common period (`docs/adr/0033`).
    fn in_chord(&self) -> bool {
        self.position <= self.chord_until
            || self.chord_over.is_some_and(|over| {
                self.guard.anchor().is_none()
                    || matches!(over, Over::Note(hz) if self.guard.is_anchor_note(hz))
            })
    }

    /// Whether `pick` may be shown while two strings ring ([`Frame::held`]): the note held, as it
    /// locked ([`OctaveGuard::is_anchor_note`]), or a period that repeats at twice itself ([`REPEATS`]) in the first range, from `range` down,
    /// that can search there ([`Self::repeats_in`]). Two strings read as a period of neither
    /// between their common period's multiples, and that does not repeat; the string just plucked
    /// does, once it rings clear. Two sines, A2 and D3, read 131.8 Hz in Mid; D3 and G3 read their
    /// mean, 174.5 Hz, in High, which cannot search 2τ there, and in Mid, which can. No range below
    /// Low: a reading no range can test is withheld while the chord rings.
    ///
    /// A frame that is one partial is one string without repeating ([`Self::is_lone`]), which a harmonic
    /// over a room's noise does not. A multiple of the common period the two were read at is none,
    /// repeating or not ([`Self::in_common`]).
    fn one_string(&self, range: Range, pick: &PitchEstimate) -> bool {
        let hz = pick.frequency_hz;
        let below = match self.selection {
            Selection::Auto(_) => [Range::Mid, Range::Low],
            Selection::Fixed(fixed) => [fixed, fixed],
        };
        if !self.in_chord() {
            return true;
        }
        if self.in_common(range, hz) {
            return false;
        }
        self.guard.is_anchor_note(hz)
            || self.is_lone(range, hz)
            || [range]
                .into_iter()
                .chain(below.into_iter().filter(|&lower| lower < range))
                .find_map(|range| self.repeats_in(range, hz))
                .unwrap_or(false)
    }

    /// Whether `hz` is a whole multiple of the common period two strings struck together were read at, and no
    /// string sounds there (`docs/adr/0053`). A real low E and A read at 27.4 Hz, and then, as the E's odd
    /// partials fade, at twice it: the partials left are an A1's without its fundamental, and only
    /// having read the 27.4 Hz tells.
    fn in_common(&self, range: Range, hz: f64) -> bool {
        self.chord_period.is_some_and(|common| {
            let multiple = (hz / common).round();
            multiple >= 1.0 && agrees(hz, multiple * common) && !self.sounds(range, hz)
        })
    }

    /// Whether some range, from `range` down, can search twice the period of `hz`, as
    /// [`Self::one_string`] asks.
    fn testable(&self, range: Range, hz: f64) -> bool {
        Range::ALL
            .into_iter()
            .filter(|&lower| lower <= range && self.runs(lower.path()))
            .any(|lower| self.repeats_in(lower, hz).is_some())
    }

    /// Whether `hz` repeats at twice its period in `range`'s last analysed frame: its NSDF's peak
    /// near `2τ` at least [`REPEATS`] of its peak near `τ`. `None` where `range` cannot search `2τ`.
    fn repeats_in(&self, range: Range, hz: f64) -> Option<bool> {
        let index = slot(range);
        let detector = self.detectors.get(index)?;
        let lag = f64::from(self.table.spec(range).analysis_rate) / hz;
        if 2.0 * lag + 1.0 >= index_to_f64(detector.max_lag()) {
            return None;
        }
        let at = self.peak_near(range, lag);
        let double = self.peak_near(range, 2.0 * lag);
        Some(
            at.zip(double)
                .is_some_and(|(at, double)| double.clarity >= REPEATS * at.clarity),
        )
    }

    /// Whether a partial sounds at `hz` itself ([`Self::resolved`]); one no window resolves is taken
    /// to be absent.
    fn sounds(&self, range: Range, hz: f64) -> bool {
        self.resolved(range, hz).unwrap_or(false)
    }

    /// Whether a partial sounds at `hz` itself ([`partial_near`]), in the latest samples of `range`'s
    /// window that resolve it from its octave ([`Self::tail`]). `None` where no window is that long.
    fn resolved(&self, range: Range, hz: f64) -> Option<bool> {
        self.tail(range, hz).map(|(tail, rate)| {
            partial_near(tail, rate, hz).is_some_and(|partial| present(partial, hz))
        })
    }

    /// The latest samples of `range`'s window, or else of Low's, the longest, if the decimated path
    /// runs, that tell partials `spacing` hertz apart ([`RESOLVED_BINS`]), and their rate: as few as
    /// that, so that as little as possible of them is from before the string was plucked. A whole
    /// window spanning the onset puts a low E's fundamental, under the E4 it is a quarter of, 50 to
    /// 150 ¢ flat for 70 ms. The first window long enough decides; `None` where none is.
    fn tail(&self, range: Range, spacing: f64) -> Option<(&[f32], u32)> {
        [range, Range::Low]
            .into_iter()
            .filter(|&range| self.runs(range.path()))
            .find_map(|range| {
                let rate = self.table.spec(range).analysis_rate;
                let window = self.frames.get(slot(range))?.window();
                let needed = index_from_f64((RESOLVED_BINS * f64::from(rate) / spacing).ceil());
                Some((window.get(window.len().checked_sub(needed)?..)?, rate))
            })
    }

    /// Whether `hz`'s partial `k` sounds ([`partial_near`]), told from partials `k ± 1`: in the same
    /// tail that resolves `hz` itself ([`Self::tail`]), whose partials are `hz` apart, or else the
    /// longest window that runs.
    fn sounds_partial(&self, range: Range, hz: f64, k: f64) -> bool {
        self.partial_at(range, hz, k)
            .is_some_and(|partial| present(partial, k * hz))
    }

    /// The share of the frame's power of `hz`'s partial `k` ([`Self::sounds_partial`]); 0 where
    /// none sounds.
    fn partial_share(&self, range: Range, hz: f64, k: f64) -> f64 {
        self.partial_at(range, hz, k)
            .filter(|&partial| present(partial, k * hz))
            .map_or(0.0, |partial| partial.share)
    }

    /// The peak near `hz`'s partial `k` ([`partial_near`]), in the tail that resolves `hz` itself,
    /// or else the longest window that runs.
    fn partial_at(&self, range: Range, hz: f64, k: f64) -> Option<crate::pitch::Partial> {
        let longest = || {
            [range, Range::Low]
                .into_iter()
                .filter(|&range| self.runs(range.path()))
                .filter_map(|range| {
                    let window = self.frames.get(slot(range))?.window();
                    Some((window, self.table.spec(range).analysis_rate))
                })
                .max_by_key(|(window, _)| window.len())
        };
        self.tail(range, hz)
            .or_else(longest)
            .and_then(|(tail, rate)| partial_near(tail, rate, k * hz))
    }

    /// Whether a reading of `hz`, with no note locked, is two strings struck together
    /// (`docs/adr/0034`), from the partials at its multiples ([`Self::sounds_partial`]): it sounds
    /// neither its fundamental nor its octave, as a fourth (3 : 4), a major third (4 : 5) or two
    /// sines read at their mean or a quasi-period do, and no string does. Where no window resolves
    /// `hz` from its octave (below 40 Hz in Low's), no octave but a third partial: the D1 that A2
    /// and D3 share. A fifth (2 : 3) is left alone: a string's attack with a weak fundamental
    /// sounds the same 2f and 3f (a nylon D3, 27 ms in), and its 5f, which would tell them apart,
    /// is under the decimator's edge from 150 Hz up. Under a range fixed by hand, which has given
    /// up the ranges that could tell, nothing is.
    fn struck(&self, range: Range, hz: f64) -> bool {
        if !matches!(self.selection, Selection::Auto(_)) {
            return false;
        }
        let at = |k: f64| self.sounds_partial(range, hz, k);
        match self.resolved(range, hz) {
            Some(true) => false,
            Some(false) => !at(2.0),
            None => !at(2.0) && at(3.0),
        }
    }

    /// Whether a partial sounds at `hz` in `range`'s whole window ([`partial_near`]): the note
    /// that rang before still does. The whole window, because the note was there before the onset
    /// and the next string's partials must fall outside its main lobe: B3's under E4 are 83 Hz
    /// apart, inside the lobe of the 16 ms that would resolve B3 from its octave.
    fn rings(&self, range: Range, hz: f64) -> bool {
        let rate = self.table.spec(range).analysis_rate;
        self.frames
            .get(slot(range))
            .and_then(|frames| partial_near(frames.window(), rate, hz))
            .is_some_and(|partial| present(partial, hz))
    }

    /// Frames of `range` that span Low's window, the longest: how long a locked note no range
    /// reads may still sound in some range's window ([`OctaveGuard::shown`]).
    fn forget_frames(&self, range: Range) -> usize {
        let spec = self.table.spec(range);
        let hop = match spec.path {
            Path::Decimated => spec.hop * DECIMATION,
            Path::Full => spec.hop,
        };
        (self.table.spec(Range::Low).window * DECIMATION).div_ceil(hop.max(1))
    }

    /// Whether `range` can show `pick` at all: no lower than the lowest note, and clear enough if
    /// the range cannot test its octave. A frame failing this is a miss, like an unclear one: the
    /// range does not hear the note, and the selector should scan for one that does.
    fn within_range(&self, range: Range, pick: &PitchEstimate) -> bool {
        let hz = pick.frequency_hz;
        hz >= LOWEST_FUNDAMENTAL_HZ
            && (pick.clarity >= UNVERIFIED_CLARITY
                || self.table.tests_octave(range, hz)
                || (self.corroborated(range, hz)
                    && (!self.guard.after_a_note() || self.guard.is_locked_note(hz))))
    }

    /// Whether a range below `range`, analysed alongside, read the same note in a frame of the
    /// last window of its own (its span: the same sound, not a note before it).
    /// A blind estimate is either the note itself, which a lower range that sees its octave below
    /// reads too, or a partial of a lower fundamental, which it reads as that fundamental: so a
    /// noisy note is told from a partial frame by frame, where clarity cannot tell them apart
    /// (a G2 at −12 dB SNR reads 0.6–0.75, like a weak bass E's second partial).
    fn corroborated(&self, range: Range, hz: f64) -> bool {
        Range::ALL
            .into_iter()
            .filter(|&below| below < range)
            .filter_map(|below| {
                let (reading, end) = self.below.get(slot(below)).copied().flatten()?;
                let span = self.selector.span(below);
                (self.position.saturating_sub(end) <= span).then_some(reading)
            })
            .any(|reading| (1_200.0 * (reading / hz).log2()).abs() <= SAME_NOTE_CENTS)
    }

    /// Whether `pick` has proved it is one note while the last one may still sound. A frame
    /// failing only this is withheld, not missed: the range hears a pitch it may not show yet.
    fn proven(&self, range: Range, pick: &PitchEstimate) -> bool {
        let blind = !self.table.tests_octave(range, pick.frequency_hz);
        (!self.guard.must_repeat(pick) || self.repeats(range, pick))
            && !(blind
                && !self.corroborated(range, pick.frequency_hz)
                && self.guard.after_a_note()
                && !self.guard.is_locked_note(pick.frequency_hz)
                && pick.clarity < AFTER_NOTE_CLARITY)
    }

    /// Whether `range` can search twice `pick`'s period.
    fn searches_double(&self, range: Range, pick: &PitchEstimate) -> bool {
        self.detectors.get(slot(range)).is_some_and(|detector| {
            2.0 * pick.period_samples + 1.0 < index_to_f64(detector.max_lag())
        })
    }

    /// Whether `pick`'s period repeats at twice it ([`REPEATS`]), or its range cannot search there.
    fn repeats(&self, range: Range, pick: &PitchEstimate) -> bool {
        if !self.searches_double(range, pick) {
            return true;
        }
        let index = slot(range);
        let rate = self.table.spec(range).analysis_rate;
        let (Some(frames), Some(detector)) = (self.frames.get(index), self.detectors.get(index))
        else {
            return false;
        };
        let lag = 2.0 * pick.period_samples;
        detector
            .peak_near(frames.window(), rate, lag)
            .is_some_and(|double| double.clarity >= REPEATS * pick.clarity)
    }

    /// The selected range's NSDF at `lag`, from the frame just analysed; 0 where it has none.
    fn value_at(&self, range: Range, lag: f64) -> f32 {
        self.detectors
            .get(slot(range))
            .and_then(|detector| detector.value_at(lag))
            .map_or(0.0, to_f32)
    }

    /// The selected range's NSDF peak near `lag`, from the frame just analysed.
    fn peak_near(&self, range: Range, lag: f64) -> Option<PitchEstimate> {
        let index = slot(range);
        let rate = self.table.spec(range).analysis_rate;
        let window = self.frames.get(index)?.window();
        self.detectors.get(index)?.peak_near(window, rate, lag)
    }

    fn observe(&mut self, observation: Observation) {
        if let Selection::Auto(_) = self.selection {
            self.selector.observe(observation, self.position);
        }
    }
}

/// Whether `partial` is a partial at `hz`: within [`SAME_NOTE_CENTS`] of it, at least
/// [`FUNDAMENTAL_SHARE`] of the frame.
fn present(partial: crate::pitch::Partial, hz: f64) -> bool {
    partial.share >= FUNDAMENTAL_SHARE
        && (1_200.0 * (partial.frequency_hz / hz).log2()).abs() <= SAME_NOTE_CENTS
}

/// Whether two frequencies are one partial's ([`AGREES_CENTS`]).
fn agrees(hz: f64, other: f64) -> bool {
    (1_200.0 * (hz / other).log2()).abs() <= AGREES_CENTS
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::synth::sine;

    #[test]
    fn the_gate_state_travels_with_the_block() {
        let mut front = Front::new(48_000, GateConfig::default()).unwrap();
        let mut analysis = Analysis::new(48_000, Selection::Fixed(Range::Mid)).unwrap();
        let mut tone = vec![0.0_f32; 9_600];
        sine(&mut tone, 110.0, 48_000, 0.5, 0.0);
        let mut silence = vec![0.0_f32; 9_600];
        let mut frames = 0;
        let open = front.process(&mut silence);
        analysis.push(&silence, open, |_| frames += 1);
        assert_eq!(
            (open, frames),
            (GateState::Closed, 0),
            "no frame is analysed with the gate closed"
        );
        let open = front.process(&mut tone);
        analysis.push(&tone, open, |_| frames += 1);
        // 9600 samples at 12 kHz / 4 is 2400 decimated samples: 80 hops of 30.
        assert_eq!((open, frames), (GateState::Open, 80));
        assert_eq!(analysis.position(), 19_200);
    }

    #[test]
    fn unpitched_needs_the_gate_open_and_no_clear_pitch_for_two_seconds() {
        let mut analysis = Analysis::new(48_000, Selection::Auto(Range::Low)).unwrap();
        let mut noise = vec![0.0_f32; 48_000];
        crate::synth::Noise::new(4).fill(&mut noise, 0.05);
        analysis.push(&noise, GateState::Closed, |_| {});
        analysis.push(&noise, GateState::Closed, |_| {});
        assert!(!analysis.unpitched(), "a closed gate is not unpitched");
        analysis.push(&noise, GateState::Open, |_| {});
        assert!(!analysis.unpitched());
        analysis.push(&noise, GateState::Open, |_| {});
        assert!(analysis.unpitched());
        let mut tone = vec![0.0_f32; 9_600];
        sine(&mut tone, 220.0, 48_000, 0.5, 0.0);
        analysis.push(&tone, GateState::Open, |_| {});
        assert!(!analysis.unpitched(), "a clear pitch resets it");
    }

    #[test]
    fn a_fixed_range_never_verifies_an_octave_it_cannot_test() {
        for (hz, expected) in [(82.41, Octave::Ambiguous), (110.0, Octave::Known)] {
            let mut analysis = Analysis::new(48_000, Selection::Fixed(Range::Mid)).unwrap();
            let mut tone = vec![0.0_f32; 48_000];
            crate::synth::sawtooth(&mut tone, hz, 48_000, 0.5, 0.0);
            let mut octaves = Vec::new();
            analysis.push(&tone, GateState::Open, |frame| {
                if frame.end > 4_800 && frame.estimate.is_some() {
                    octaves.extend([frame.octave]);
                }
            });
            assert!(octaves.len() > 300, "{hz} Hz");
            assert!(octaves.iter().all(|&octave| octave == expected), "{hz} Hz");
        }
    }

    #[test]
    fn an_unsupported_rate_is_an_error() {
        assert_eq!(
            Analysis::new(96_000, Selection::Auto(Range::Low)).unwrap_err(),
            ChainError::Filter(FilterError::SampleRate(96_000))
        );
        assert!(Front::new(0, GateConfig::default()).is_err());
    }
}
