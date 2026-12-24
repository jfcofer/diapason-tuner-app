//! The analysis side of the tuner, with no thread of its own (`docs/adr/0040`).

use diapason_dsp::chain::{Analysis, Frame, Selection};
use diapason_dsp::convert::{index_from_f64, index_to_f64};
use diapason_dsp::gate::GateState;
use diapason_dsp::octave::Octave;
use diapason_dsp::pitch::PitchEstimate;
use diapason_dsp::range::{DECIMATION, Path, Range, RangeTable};

use crate::tap::{BLOCK_SAMPLES, Block, RING_BLOCKS};

/// A frequency integrated over the frames that had one: how far a strobe has turned.
///
/// Integrated here, over every analysed frame, because a consumer reading 60 times a second would
/// miss most of the 400 frames a second there are. Only differences between two readings mean
/// anything, and only while neither the stream nor its rate changed.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct Phase {
    /// Cycles: the sum of `f · Δsamples / rate`.
    pub cycles: f64,
    /// The input samples they were summed over. Less than the stream's own advance wherever a frame
    /// had no frequency, so a phase error is `Δcycles − f_target · Δsamples / rate`.
    pub samples: u64,
}

impl Phase {
    fn advance(&mut self, hz: Option<f64>, samples: u64, rate: u32) {
        if let Some(hz) = hz {
            let turned = index_to_f64(usize::try_from(samples).unwrap_or(0));
            self.cycles += hz * turned / f64::from(rate);
            self.samples += samples;
        }
    }
}

/// What the tuner heard, as of [`Reading::end`]. `Copy` and fixed-size: it crosses to
/// [`crate::Engine::reading`] latest-wins, like an [`crate::EngineSnapshot`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Reading {
    /// The stream frame just after the newest sample it depends on: its time on the audio clock.
    /// Zero until something has been analysed.
    pub end: u64,
    /// The rate the stream ran at; zero until something has been analysed.
    pub rate: u32,
    /// Whether anything was being played. Closed, there is no estimate.
    pub gate: GateState,
    /// The latest frame's pitch, `frequency_raw` and its clarity (`docs/AUDIO_ENGINE.md` §3).
    pub estimate: Option<PitchEstimate>,
    /// `frequency_display`, in hertz: what the needle shows.
    pub display: Option<f64>,
    /// Whether the octave is known, or only the letter and the cents.
    pub octave: Octave,
    /// Two strings ring at once, and [`Self::display`] holds the note before them
    /// (`docs/adr/0033`).
    pub held: bool,
    /// [`Self::estimate`]'s frequency, integrated.
    pub raw_phase: Phase,
    /// [`Self::display`], integrated.
    pub display_phase: Phase,
}

impl Reading {
    pub(crate) const NONE: Self = Self {
        end: 0,
        rate: 0,
        gate: GateState::Closed,
        estimate: None,
        display: None,
        octave: Octave::Known,
        held: false,
        raw_phase: Phase {
            cycles: 0.0,
            samples: 0,
        },
        display_phase: Phase {
            cycles: 0.0,
            samples: 0,
        },
    };

    /// Take the frame that ended at stream frame `end`, a hop of `hop` samples after the last one.
    fn follow(&mut self, frame: &Frame, end: u64, hop: u64) {
        // A frame after a silence, or of a range just switched to, is not one hop after the last.
        let new = hop.min(end.saturating_sub(self.end));
        let raw = frame.estimate.map(|e| e.frequency_hz);
        self.raw_phase.advance(raw, new, self.rate);
        self.display_phase.advance(frame.display, new, self.rate);
        self.end = end;
        self.estimate = frame.estimate;
        self.display = frame.display;
        self.octave = frame.octave;
        self.held = frame.held;
    }

    /// Nothing is played as of `end`.
    fn silence(&mut self, end: u64) {
        *self = Self {
            end,
            rate: self.rate,
            raw_phase: self.raw_phase,
            display_phase: self.display_phase,
            ..Self::NONE
        };
    }
}

/// Input samples between frames of `range`.
fn input_hop(table: &RangeTable, range: Range) -> u64 {
    let spec = table.spec(range);
    let factor = match spec.path {
        Path::Decimated => DECIMATION,
        Path::Full => 1,
    };
    u64::try_from(spec.hop * factor).unwrap_or(u64::MAX)
}

/// The consumer of the callback's blocks: [`Analysis`] over them, and a [`Reading`] out.
///
/// Sans-IO, as `session`'s supervisor is: [`Analyzer::pump`] does what there is to do and returns, so
/// tests drive the whole path offline, and the thread that calls it on a device lives in `session`,
/// where sleeping is allowed (`T-029`). Created by [`crate::Engine::prepare_tuner`].
pub struct Analyzer {
    blocks: rtrb::Consumer<Block>,
    readings: triple_buffer::Input<Reading>,
    unpitched: triple_buffer::Input<bool>,
    selection: Selection,
    /// Built from the first block's rate, and again if the rate changes.
    analysis: Option<Analysis>,
    reading: Reading,
    /// The stream frame the next block starts at if nothing was lost.
    expected: u64,
}

impl Analyzer {
    pub(crate) fn new(
        blocks: rtrb::Consumer<Block>,
        readings: triple_buffer::Input<Reading>,
        unpitched: triple_buffer::Input<bool>,
        selection: Selection,
    ) -> Self {
        Self {
            blocks,
            readings,
            unpitched,
            selection,
            analysis: None,
            reading: Reading::NONE,
            expected: 0,
        }
    }

    /// The next block, unanalysed.
    #[cfg(test)]
    pub(crate) fn take_block(&mut self) -> Option<Block> {
        self.blocks.pop().ok()
    }

    /// Analyse the blocks waiting in the ring, at most a ring's worth, and publish the newest
    /// [`Reading`] if there were any. Returns how many there were. Never blocks; allocates only when
    /// the stream's rate is new.
    pub fn pump(&mut self) -> usize {
        self.pump_each(|_| {})
    }

    /// [`Self::pump`], handing over the reading after every analysed frame, and after every block with
    /// the gate closed: what a test compares with the chain itself, or a log records.
    pub fn pump_each(&mut self, mut each: impl FnMut(&Reading)) -> usize {
        let mut taken = 0;
        // Bounded, so a caller with other work gets back to it even if it cannot keep up.
        while taken < RING_BLOCKS {
            let Ok(block) = self.blocks.pop() else { break };
            self.analyse(&block, &mut each);
            taken += 1;
        }
        if taken > 0 {
            let unpitched = self.analysis.as_ref().is_some_and(Analysis::unpitched);
            self.unpitched.write(unpitched);
            self.readings.write(self.reading);
        }
        taken
    }

    fn analyse(&mut self, block: &Block, each: &mut impl FnMut(&Reading)) {
        let contiguous = block.frame == self.expected;
        let samples = block.samples();
        self.expected = block.frame + u64::try_from(samples.len()).unwrap_or(0);
        if self.analysis.is_none() || block.rate != self.reading.rate {
            // The callback pushes only supported rates, so this fails for none it can send.
            self.analysis = Analysis::new(block.rate, self.selection).ok();
            self.reading.rate = block.rate;
        } else if !contiguous && let Some(analysis) = &mut self.analysis {
            forget(analysis);
        }
        let Some(analysis) = &mut self.analysis else {
            return;
        };
        let table = *analysis.table();
        // `Analysis` counts the samples it was given; the stream counts the ones that were played.
        let before = analysis.position();
        let reading = &mut self.reading;
        analysis.push(samples, block.gate, |frame| {
            let end = block.frame + (frame.end - before);
            reading.gate = block.gate;
            reading.follow(frame, end, input_hop(&table, frame.range));
            each(reading);
        });
        if block.gate == GateState::Closed {
            reading.silence(self.expected);
            each(reading);
        } else {
            reading.gate = block.gate;
        }
    }
}

/// Seconds of silence that make [`Analysis`] forget what it heard: its longest window, 100 ms, and
/// its filters' few milliseconds.
const FORGET_SECONDS: f64 = 0.11;

/// Samples were lost. The sound on either side of the gap does not join, and a window over both would
/// read a period neither has, so the chain starts again as after a silence, without rebuilding its
/// buffers. The silence is as long as that takes, whatever was lost: a longer one tells it no more.
fn forget(analysis: &mut Analysis) {
    let silence = [0.0; BLOCK_SAMPLES];
    let samples = FORGET_SECONDS * f64::from(analysis.table().sample_rate());
    for _ in 0..index_from_f64(samples).div_ceil(BLOCK_SAMPLES) {
        analysis.push(&silence, GateState::Closed, |_| {});
    }
}
