//! The tuner's tap on the callback's input (`docs/adr/0040`): [`Front`] on every sample, and what it
//! produces across a lock-free ring to the [`crate::Analyzer`].

use diapason_audio_io::{CallbackInfo, StreamTimestamp};
use diapason_dsp::chain::{ChainError, Front};
use diapason_dsp::gate::{GateConfig, GateState};
use diapason_dsp::range::SUPPORTED_RATES;

/// The most samples one [`Block`] carries. A longer callback is cut into several.
pub(crate) const BLOCK_SAMPLES: usize = 256;

/// Blocks the ring holds. A callback pushes at least one block however short it is, so what this
/// lasts depends on the burst: 256 ms at 96 frames and 48 kHz, and 640 ms at the Redmi's 960.
pub(crate) const RING_BLOCKS: usize = 128;

/// Consecutive samples of the first input channel, through the front end.
#[derive(Debug, Clone, Copy)]
pub(crate) struct Block {
    /// The stream frame of the first sample: its time on the audio clock.
    pub(crate) frame: u64,
    /// How many samples the microphone had delivered before the first one. A block that does not start
    /// where the last one ended follows a gap, because the ring was full. The microphone being late is
    /// no gap: the stream clock goes on, and the samples join (`docs/adr/0041`).
    pub(crate) position: u64,
    /// The rate the stream ran at, one of [`SUPPORTED_RATES`].
    pub(crate) rate: u32,
    /// The gate's state after these samples.
    pub(crate) gate: GateState,
    /// [`CallbackInfo::timestamp`] of the callback it came in.
    pub(crate) clock: StreamTimestamp,
    /// [`CallbackInfo::called_ns`] of the same.
    pub(crate) called_ns: u64,
    len: u16,
    samples: [f32; BLOCK_SAMPLES],
}

impl Block {
    /// The samples it carries. None if the microphone delivered nothing in that callback, which the
    /// consumer still has to hear about: a microphone that stays silent ends the reading.
    pub(crate) fn samples(&self) -> &[f32] {
        self.samples.get(..usize::from(self.len)).unwrap_or(&[])
    }
}

/// The callback's end. Allocates only in [`Tap::new`].
pub(crate) struct Tap {
    /// A front per supported rate, built up front: building one allocates, and the callback learns
    /// the rate the device granted only while it runs.
    fronts: [(u32, Front); SUPPORTED_RATES.len()],
    blocks: rtrb::Producer<Block>,
    unpitched: triple_buffer::Output<bool>,
    /// Samples the microphone has delivered so far.
    position: u64,
    dropped: u64,
}

impl Tap {
    /// # Errors
    /// [`ChainError`] if a front cannot be built, which the supported rates rule out.
    pub(crate) fn new(
        blocks: rtrb::Producer<Block>,
        unpitched: triple_buffer::Output<bool>,
    ) -> Result<Self, ChainError> {
        let front = |rate| Front::new(rate, GateConfig::default());
        let [low, high] = SUPPORTED_RATES;
        Ok(Self {
            fronts: [(low, front(low)?), (high, front(high)?)],
            blocks,
            unpitched,
            position: 0,
            dropped: 0,
        })
    }

    /// Blocks lost so far because the ring was full.
    pub(crate) fn dropped(&self) -> u64 {
        self.dropped
    }

    /// Pass the first channel of what the microphone delivered through the front end and across the
    /// ring, and none of the silence a late one was padded with. A full ring drops the newest block and
    /// counts it: waiting is not an option here, and the consumer sees the gap.
    ///
    /// `false` if nothing could be analysed: no input, or a rate the tuner's chain does not support.
    pub(crate) fn push(&mut self, input: &[f32], info: &CallbackInfo) -> bool {
        let rate = info.sample_rate;
        let Some((_, front)) = self.fronts.iter_mut().find(|(of, _)| *of == rate) else {
            return false;
        };
        if info.input_channels == 0 {
            return false;
        }
        front.set_unpitched(*self.unpitched.read());
        let mut frame = info.timestamp.frame;
        let delivered = input
            .get(..info.input_frames * info.input_channels)
            .unwrap_or(input);
        if delivered.is_empty() {
            // Not counted if the ring is full: it carries no sound to lose.
            let _ = self.blocks.push(Block {
                frame,
                position: self.position,
                rate,
                gate: front.gate().state(),
                clock: info.timestamp,
                called_ns: info.called_ns,
                len: 0,
                samples: [0.0; BLOCK_SAMPLES],
            });
        }
        for chunk in delivered.chunks(BLOCK_SAMPLES * info.input_channels) {
            let mut samples = [0.0; BLOCK_SAMPLES];
            let mut len = 0_u16;
            let first_channel = chunk.iter().step_by(info.input_channels);
            for (sample, &input) in samples.iter_mut().zip(first_channel) {
                *sample = input;
                len += 1;
            }
            let Some(filled) = samples.get_mut(..usize::from(len)) else {
                break;
            };
            let gate = front.process(filled);
            let block = Block {
                frame,
                position: self.position,
                rate,
                gate,
                clock: info.timestamp,
                called_ns: info.called_ns,
                len,
                samples,
            };
            // The front has run either way, so the gate and the DC block stay with the stream.
            if self.blocks.push(block).is_err() {
                self.dropped += 1;
            }
            frame += u64::from(len);
            self.position += u64::from(len);
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use diapason_audio_io::{AudioBackend, BlockPattern, OfflineBackend, StreamConfig};

    use super::*;
    use crate::{Analyzer, Engine, TunerSettings};

    /// Runs `input` through a tuner's processor in blocks of `pattern`, and hands back what crossed the
    /// ring, taken after each render of `chunk` frames.
    fn blocks(
        input: &[f32],
        config: StreamConfig,
        pattern: BlockPattern,
        chunk: usize,
    ) -> (Vec<Block>, Engine, Analyzer) {
        let (engine, processor, mut analyzer) =
            Engine::prepare_tuner(config.max_block_frames, 48_000, TunerSettings::default())
                .expect("prepare");
        let mut backend = OfflineBackend::new(pattern);
        backend.open(config, Box::new(processor)).expect("open");
        let mut blocks: Vec<Block> = Vec::new();
        for input in input.chunks(chunk * config.input_channels.max(1)) {
            let frames = input.len() / config.input_channels.max(1);
            let mut output = vec![0.0; frames];
            backend.render(input, &mut output).expect("render");
            blocks.extend(std::iter::from_fn(|| analyzer.take_block()));
        }
        (blocks, engine, analyzer)
    }

    fn mono(sample_rate: u32) -> StreamConfig {
        StreamConfig {
            sample_rate,
            exact_rate: false,
            max_block_frames: 2_000,
            input_channels: 1,
            output_channels: 1,
        }
    }

    /// A ramp: every sample says where it was, and the DC block has something to do.
    fn ramp(frames: u16) -> Vec<f32> {
        (0..frames).map(|i| f32::from(i) / 1e5).collect()
    }

    #[test]
    fn irregular_callbacks_reassemble_to_the_front_ends_output() {
        for rate in SUPPORTED_RATES {
            let input = ramp(20_000);
            let pattern = BlockPattern::Cycle(vec![1, 17, 96, 256, 257, 1_999, 3]);
            let (blocks, mut engine, _) = blocks(&input, mono(rate), pattern, 4_000);

            let mut expected = input;
            Front::new(rate, GateConfig::default())
                .expect("a supported rate")
                .process(&mut expected);
            let got: Vec<f32> = blocks.iter().flat_map(Block::samples).copied().collect();
            let bits = |v: &[f32]| v.iter().map(|x| x.to_bits()).collect::<Vec<_>>();
            assert_eq!(bits(&got), bits(&expected));

            let mut frame = 0;
            for block in &blocks {
                assert_eq!((block.frame, block.rate), (frame, rate));
                frame += u64::from(block.len);
            }
            assert_eq!(frame, 20_000);
            let snapshot = engine.snapshot();
            assert!(snapshot.analysing);
            assert_eq!(snapshot.blocks_dropped, 0);
        }
    }

    #[test]
    fn a_full_ring_drops_the_newest_counts_them_and_shows_a_gap() {
        // Nobody takes a block until every one of these has been offered.
        let frames = (RING_BLOCKS + 10) * 96;
        let input = vec![0.1; frames];
        let (first, mut engine, _) = blocks(&input, mono(48_000), BlockPattern::Fixed(96), frames);
        assert_eq!(first.len(), RING_BLOCKS);
        assert_eq!(first.last().map(|b| b.frame), Some(127 * 96));
        assert_eq!(engine.snapshot().blocks_dropped, 10);

        // Taken after the overflow, the next block starts past the ones lost.
        let input = vec![0.1; frames + 96];
        let (all, _, _) = blocks(&input, mono(48_000), BlockPattern::Fixed(96), frames);
        assert_eq!(
            all.last().map(|b| b.frame),
            Some(u64::try_from(frames).expect("small"))
        );
    }

    #[test]
    fn only_the_first_channel_crosses() {
        let stereo: Vec<f32> = ramp(600).into_iter().flat_map(|x| [x, 0.9]).collect();
        let config = StreamConfig {
            input_channels: 2,
            ..mono(48_000)
        };
        let (two, ..) = blocks(&stereo, config, BlockPattern::Fixed(600), 600);
        let (one, ..) = blocks(&ramp(600), mono(48_000), BlockPattern::Fixed(600), 600);
        let samples = |b: &[Block]| {
            b.iter()
                .flat_map(Block::samples)
                .copied()
                .collect::<Vec<_>>()
        };
        assert_eq!(samples(&two), samples(&one));
        assert_eq!(
            two.iter().map(|b| b.len).collect::<Vec<_>>(),
            [256, 256, 88]
        );
    }

    #[test]
    fn nothing_crosses_without_an_input_or_at_an_unsupported_rate() {
        let silent = StreamConfig {
            input_channels: 0,
            ..mono(48_000)
        };
        let mut backend = OfflineBackend::new(BlockPattern::Fixed(256));
        for config in [silent, mono(96_000)] {
            let (mut engine, processor, mut analyzer) =
                Engine::prepare_tuner(2_000, 48_000, TunerSettings::default()).expect("prepare");
            backend.open(config, Box::new(processor)).expect("open");
            let input = vec![0.1; 1_024 * config.input_channels];
            backend.render(&input, &mut [0.0; 1_024]).expect("render");
            assert!(analyzer.take_block().is_none());
            assert!(!engine.snapshot().analysing);
            backend.close().expect("close");
        }
    }
}
