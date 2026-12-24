//! The analysis side of the tuner, with no thread of its own (`docs/adr/0040`).

use diapason_dsp::chain::{Analysis, Frame, Selection};
use diapason_dsp::convert::{index_from_f64, index_to_f64};
use diapason_dsp::gate::GateState;
use diapason_dsp::octave::Octave;
use diapason_dsp::pitch::PitchEstimate;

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

    /// Take the frame that ended at stream frame `end`: its frequency is that of the `new` samples heard
    /// since the last one, or since a silence or a gap ([`Self::silence`]).
    fn follow(&mut self, frame: &Frame, end: u64, new: u64) {
        let raw = frame.estimate.map(|e| e.frequency_hz);
        self.raw_phase.advance(raw, new, self.rate);
        self.display_phase.advance(frame.display, new, self.rate);
        self.end = end;
        self.estimate = frame.estimate;
        self.display = frame.display;
        self.octave = frame.octave;
        self.held = frame.held;
    }

    /// Nothing is played as of `end`, or nothing is known of what was.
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
    /// How many samples the microphone had delivered by the end of the last block: where the next one
    /// starts if nothing was lost.
    position: u64,
    /// The stream frame just after the newest sample.
    heard_until: u64,
    /// [`Analysis::position`] as of [`Self::reading`]: what the phase has been integrated over.
    integrated: u64,
    /// The microphone has delivered nothing for [`FORGET_SECONDS`], and the chain has forgotten.
    starved: bool,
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
            position: 0,
            heard_until: 0,
            integrated: 0,
            starved: false,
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
        let samples = block.samples();
        let len = u64::try_from(samples.len()).unwrap_or(0);
        let contiguous = block.position == self.position;
        self.position = block.position + len;
        if self.analysis.is_none() || block.rate != self.reading.rate {
            // The callback pushes only supported rates, so this fails for none it can send.
            self.analysis = Analysis::new(block.rate, self.selection).ok();
            self.integrated = 0;
            self.reading.rate = block.rate;
            self.reading.silence(block.frame);
        }
        let Some(analysis) = &mut self.analysis else {
            return;
        };
        // A late microphone's samples still join, but one silent for longer than the chain remembers has
        // stopped, and no note may outlive it.
        let silent_for = block.frame.saturating_sub(self.heard_until);
        let starved = silent_for >= u64::try_from(forget_samples(analysis)).unwrap_or(u64::MAX);
        if !contiguous || (starved && !self.starved) {
            forget(analysis);
            self.integrated = analysis.position();
            self.reading.silence(block.frame);
        }
        self.starved = starved && samples.is_empty();
        if samples.is_empty() {
            if starved {
                self.reading.silence(block.frame);
                each(&self.reading);
            }
            return;
        }
        self.heard_until = block.frame + len;
        // `Analysis` counts the samples it was given; the stream counts the ones that were played.
        let before = analysis.position();
        let reading = &mut self.reading;
        let integrated = &mut self.integrated;
        analysis.push(samples, block.gate, |frame| {
            let end = block.frame + (frame.end - before);
            reading.gate = block.gate;
            reading.follow(frame, end, frame.end.saturating_sub(*integrated));
            *integrated = frame.end;
            each(reading);
        });
        if block.gate == GateState::Closed {
            self.integrated = analysis.position();
            reading.silence(self.heard_until);
            each(reading);
        } else {
            reading.gate = block.gate;
        }
    }
}

/// Seconds of silence that make [`Analysis`] forget what it heard: its longest window, 100 ms, and
/// its filters' few milliseconds.
const FORGET_SECONDS: f64 = 0.11;

/// [`FORGET_SECONDS`] in input samples.
fn forget_samples(analysis: &Analysis) -> usize {
    index_from_f64(FORGET_SECONDS * f64::from(analysis.table().sample_rate()))
}

/// Samples were lost. The sound on either side of the gap does not join, and a window over both would
/// read a period neither has, so the chain starts again as after a silence, without rebuilding its
/// buffers. The silence is as long as that takes, whatever was lost: a longer one tells it no more.
fn forget(analysis: &mut Analysis) {
    let silence = [0.0; BLOCK_SAMPLES];
    for _ in 0..forget_samples(analysis).div_ceil(BLOCK_SAMPLES) {
        analysis.push(&silence, GateState::Closed, |_| {});
    }
}

#[cfg(test)]
mod tests {
    use diapason_dsp::range::Range;
    use diapason_dsp::synth::{Pluck, pluck};

    use super::*;

    #[test]
    fn a_chain_told_to_forget_reads_as_one_that_never_heard_the_note_before() {
        for rate in [44_100, 48_000] {
            for home in Range::ALL {
                for (before, after) in [(41.2, 110.0), (110.0, 82.41), (329.63, 41.2)] {
                    let mut note = vec![0.0_f32; 24_000];
                    let mut used = Analysis::new(rate, Selection::Auto(home)).expect("a chain");
                    pluck(&mut note, before, rate, 0.5, &Pluck::default());
                    used.push(&note, GateState::Open, |_| {});
                    let mut fresh = Analysis::new(rate, Selection::Auto(home)).expect("a chain");
                    // The same number of samples, so that both have their frames on the same grid.
                    fresh.push(&vec![0.0; 24_000], GateState::Closed, |_| {});

                    let heard = |analysis: &mut Analysis, note: &[f32]| {
                        forget(analysis);
                        let mut frames: Vec<Frame> = Vec::new();
                        analysis.push(note, GateState::Open, |frame| frames.extend([*frame]));
                        frames
                    };
                    pluck(&mut note, after, rate, 0.5, &Pluck::default());
                    let (used, fresh) = (heard(&mut used, &note), heard(&mut fresh, &note));
                    assert!(fresh.iter().any(|frame| frame.display.is_some()));
                    assert_eq!(used, fresh, "{before} → {after} Hz, {home:?}, {rate} Hz");
                }
            }
        }
    }
}
