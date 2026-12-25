//! The analysis side of the tuner, with no thread of its own (`docs/adr/0040`).

use diapason_audio_io::StreamTimestamp;
use diapason_dsp::chain::{Analysis, ChainError, Frame};
use diapason_dsp::convert::{index_from_f64, index_to_f64};
use diapason_dsp::gate::GateState;
use diapason_dsp::lock::Lock;
use diapason_dsp::note;
use diapason_dsp::octave::Octave;
use diapason_dsp::pitch::PitchEstimate;

use crate::TunerSettings;
use crate::tap::{BLOCK_SAMPLES, Block, RING_BLOCKS};

/// A frequency integrated over the frames that had one: how far a strobe has turned.
///
/// Integrated here, over every analysed frame, because a consumer sees at most 120 readings a second
/// (`docs/adr/0043`) and would miss most of the 400 frames there are. Only differences between two
/// readings mean anything, and only while neither the stream nor its rate changed.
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

/// What the tuner heard, as of [`Reading::end`]. `Copy` and fixed-size.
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
    /// [`Self::estimate`] has stayed in tune with its nearest note long enough to say so
    /// (`docs/AUDIO_ENGINE.md` §3). Decided here because it needs every frame.
    pub locked: bool,
    /// [`Self::estimate`]'s frequency, integrated.
    pub raw_phase: Phase,
    /// [`Self::display`], integrated.
    pub display_phase: Phase,
    /// The newest callback's place on the stream clock and the host clock, to turn [`Self::end`] into
    /// a moment. The host time is when that callback's output is *heard*, not when its input was
    /// captured, so only the rate between two of these means anything for the microphone.
    pub clock: StreamTimestamp,
    /// When the platform made that callback, on the same host clock: what the time a reading takes to
    /// reach the screen is counted from.
    pub called_ns: u64,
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
        locked: false,
        raw_phase: Phase {
            cycles: 0.0,
            samples: 0,
        },
        display_phase: Phase {
            cycles: 0.0,
            samples: 0,
        },
        clock: StreamTimestamp {
            frame: 0,
            host_time_ns: 0,
        },
        called_ns: 0,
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
            clock: self.clock,
            called_ns: self.called_ns,
            ..Self::NONE
        };
    }
}

/// The chain for one rate and one selection, with what follows it frame by frame.
struct Chain {
    analysis: Analysis,
    lock: Lock,
    /// The pitch class the lock is about. The octave is not part of it: the guard may still be settling
    /// that while the cents stand (`docs/adr/0032`).
    class: Option<i32>,
    /// [`Analysis::position`] as of the reading: what the phase has been integrated over.
    integrated: u64,
}

impl Chain {
    /// # Errors
    /// [`ChainError`] at a rate the chain does not support.
    fn new(rate: u32, settings: &TunerSettings) -> Result<Self, ChainError> {
        Ok(Self {
            analysis: Analysis::new(rate, settings.selection)?,
            lock: Lock::new(rate, settings.tolerance_cents),
            class: None,
            integrated: 0,
        })
    }

    /// Nothing is played: the next frame's samples start here, and no lock outlives the note.
    fn quiet(&mut self) {
        self.integrated = self.analysis.position();
        self.unlock();
    }

    fn unlock(&mut self) {
        self.lock.reset();
        self.class = None;
    }

    /// Analyse `block`, and pass each frame through the lock and into `reading`.
    fn listen(
        &mut self,
        block: &Block,
        a4_hz: f64,
        reading: &mut Reading,
        each: &mut impl FnMut(&Reading),
    ) {
        let Self {
            analysis,
            lock,
            class,
            integrated,
        } = self;
        // `Analysis` counts the samples it was given; the stream counts the ones that were played.
        let before = analysis.position();
        analysis.push(block.samples(), block.gate, |frame| {
            let nearest = frame
                .estimate
                .and_then(|e| note::nearest(e.frequency_hz, a4_hz, 0));
            if let Some(nearest) = nearest {
                let heard = Some(nearest.note.rem_euclid(12));
                if *class != heard {
                    lock.reset();
                    *class = heard;
                }
            }
            // Timed by the samples heard: a late microphone neither shortens the hold nor stretches it.
            reading.locked = lock.observe(
                nearest.map(|n| n.cents),
                frame.estimate.map_or(0.0, |e| e.clarity),
                frame.end,
            );
            reading.gate = block.gate;
            let new = frame.end.saturating_sub(*integrated);
            reading.follow(frame, block.frame + (frame.end - before), new);
            *integrated = frame.end;
            each(reading);
        });
    }
}

/// The consumer of the callback's blocks: [`Analysis`] over them, and a [`Reading`] out.
///
/// Sans-IO, as `session`'s supervisor is: [`Analyzer::pump`] does what there is to do and returns, so
/// tests drive the whole path offline, and the thread that calls it on a device lives in `session`,
/// where sleeping is allowed. Created by [`crate::Engine::prepare_tuner`].
pub struct Analyzer {
    blocks: rtrb::Consumer<Block>,
    unpitched: triple_buffer::Input<bool>,
    updates: triple_buffer::Output<TunerSettings>,
    settings: TunerSettings,
    /// Built from the first block's rate, and again if the rate or the selection changes.
    chain: Option<Chain>,
    reading: Reading,
    /// How many samples the microphone had delivered by the end of the last block: where the next one
    /// starts if nothing was lost.
    position: u64,
    /// The stream frame just after the newest sample.
    heard_until: u64,
    /// The microphone has delivered nothing for [`FORGET_SECONDS`], and the chain has forgotten.
    starved: bool,
}

impl Analyzer {
    pub(crate) fn new(
        blocks: rtrb::Consumer<Block>,
        unpitched: triple_buffer::Input<bool>,
        mut updates: triple_buffer::Output<TunerSettings>,
    ) -> Self {
        let settings = *updates.read();
        Self {
            blocks,
            unpitched,
            updates,
            settings,
            chain: None,
            reading: Reading::NONE,
            position: 0,
            heard_until: 0,
            starved: false,
        }
    }

    /// The next block, unanalysed.
    #[cfg(test)]
    pub(crate) fn take_block(&mut self) -> Option<Block> {
        self.blocks.pop().ok()
    }

    /// The stream is gone: its [`crate::Processor`] was dropped, so no block will ever come again.
    #[must_use]
    pub fn is_abandoned(&self) -> bool {
        self.blocks.is_abandoned()
    }

    /// Analyse the blocks waiting in the ring, at most a ring's worth, and return the newest
    /// [`Reading`], or `None` if there were none. Its [`Reading::end`] has not moved if they were too
    /// short to complete a frame. Never blocks; allocates only when the stream's rate or the selection
    /// is new.
    pub fn pump(&mut self) -> Option<Reading> {
        self.pump_each(|_| {})
    }

    /// [`Self::pump`], handing over the reading after every analysed frame, and after every block with
    /// the gate closed: what a test compares with the chain itself, or a log records.
    pub fn pump_each(&mut self, mut each: impl FnMut(&Reading)) -> Option<Reading> {
        self.follow_settings();
        let mut taken = 0;
        // Bounded, so a caller with other work gets back to it even if it cannot keep up.
        while taken < RING_BLOCKS {
            let Ok(block) = self.blocks.pop() else { break };
            self.analyse(&block, &mut each);
            taken += 1;
        }
        if taken == 0 {
            return None;
        }
        let unpitched = self.chain.as_ref().is_some_and(|c| c.analysis.unpitched());
        self.unpitched.write(unpitched);
        Some(self.reading)
    }

    fn follow_settings(&mut self) {
        let new = *self.updates.read();
        if new == self.settings {
            return;
        }
        if new.selection != self.settings.selection {
            // The next block builds a chain for it.
            self.chain = None;
        } else if let Some(chain) = &mut self.chain {
            chain.lock.set_tolerance(new.tolerance_cents);
            chain.unlock();
        }
        self.settings = new;
    }

    fn analyse(&mut self, block: &Block, each: &mut impl FnMut(&Reading)) {
        let len = u64::try_from(block.samples().len()).unwrap_or(0);
        let contiguous = block.position == self.position;
        self.position = block.position + len;
        self.reading.clock = block.clock;
        self.reading.called_ns = block.called_ns;
        if self.chain.is_none() || block.rate != self.reading.rate {
            // The callback pushes only supported rates, so this fails for none it can send.
            self.chain = Chain::new(block.rate, &self.settings).ok();
            self.reading.rate = block.rate;
            self.reading.silence(block.frame);
        }
        let Some(chain) = &mut self.chain else {
            return;
        };
        // A late microphone's samples still join, but one silent for longer than the chain remembers has
        // stopped, and no note may outlive it.
        let silent_for = block.frame.saturating_sub(self.heard_until);
        let memory = u64::try_from(forget_samples(&chain.analysis)).unwrap_or(u64::MAX);
        let starved = silent_for >= memory;
        if !contiguous || (starved && !self.starved) {
            forget(&mut chain.analysis);
            chain.quiet();
            self.reading.silence(block.frame);
        }
        self.starved = starved && len == 0;
        if len == 0 {
            if starved {
                self.reading.silence(block.frame);
                each(&self.reading);
            }
            return;
        }
        self.heard_until = block.frame + len;
        chain.listen(block, self.settings.a4_hz, &mut self.reading, each);
        if block.gate == GateState::Closed {
            chain.quiet();
            self.reading.silence(self.heard_until);
            each(&self.reading);
        } else {
            self.reading.gate = block.gate;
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
    use diapason_dsp::chain::Selection;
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
