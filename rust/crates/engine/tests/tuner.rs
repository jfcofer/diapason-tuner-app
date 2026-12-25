//! The tuner's path offline: callback, ring, [`Analyzer::pump`] and the reading that comes out
//! (`docs/adr/0040`), on the audio clock alone.

use std::f64::consts::TAU;
use std::path::Path;

use diapason_audio_io::{
    AudioBackend, AudioCallback, BlockPattern, CallbackInfo, OfflineBackend, StreamConfig,
    StreamTimestamp,
};
use diapason_dsp::chain::{Analysis, Front};
use diapason_dsp::convert::{index_to_f64, to_f32};
use diapason_dsp::gate::{GateConfig, GateState};
use diapason_dsp::octave::Octave;
use diapason_dsp::range::{Range, SUPPORTED_RATES};
use diapason_dsp::synth::Noise;
use diapason_engine::{Analyzer, Engine, Phase, Reading, Selection, TunerSettings};

const MAX_BLOCK: usize = 2_048;
const HOME: Selection = Selection::Auto(Range::Mid);

struct Rig {
    engine: Engine,
    analyzer: Analyzer,
    backend: OfflineBackend,
    /// The newest reading pumped.
    reading: Option<Reading>,
}

impl Rig {
    fn new(sample_rate: u32, pattern: BlockPattern) -> Self {
        // Always prepared for 48 kHz: at 44.1 the callback follows the rate the stream was granted.
        let (engine, processor, analyzer) =
            Engine::prepare_tuner(MAX_BLOCK, 48_000, TunerSettings::default()).expect("prepare");
        let mut backend = OfflineBackend::new(pattern);
        let config = StreamConfig {
            sample_rate,
            exact_rate: false,
            max_block_frames: MAX_BLOCK,
            input_channels: 1,
            output_channels: 1,
        };
        backend.open(config, Box::new(processor)).expect("open");
        Self {
            engine,
            analyzer,
            backend,
            reading: None,
        }
    }

    /// Play `input` into the callback, with nobody analysing.
    fn play(&mut self, input: &[f32]) {
        let mut output = vec![0.0; input.len()];
        self.backend.render(input, &mut output).expect("render");
    }

    /// Play `input`, pumping after every `chunk` frames, and return every reading.
    fn hear(&mut self, input: &[f32], chunk: usize) -> Vec<Reading> {
        let mut readings = Vec::new();
        for input in input.chunks(chunk) {
            self.play(input);
            let newest = self
                .analyzer
                .pump_each(|reading| readings.extend([*reading]));
            self.reading = newest.or(self.reading);
        }
        readings
    }

    fn pump(&mut self) {
        self.reading = self.analyzer.pump().or(self.reading);
    }
}

fn sine(hz: f64, seconds: f64, rate: u32) -> Vec<f32> {
    let frames = diapason_dsp::convert::index_from_f64(seconds * f64::from(rate));
    (0..frames)
        .map(|n| to_f32(0.3 * (TAU * hz * index_to_f64(n) / f64::from(rate)).sin()))
        .collect()
}

fn cents(hz: f64, target: f64) -> f64 {
    1_200.0 * (hz / target).log2()
}

fn irregular() -> BlockPattern {
    BlockPattern::Cycle(vec![1, 17, 96, 960, 256, 511, 3])
}

#[test]
fn a_sine_reads_within_half_a_cent_and_its_phase_turns_at_its_frequency() {
    for rate in SUPPORTED_RATES {
        for hz in [41.2, 82.41, 110.0, 329.63, 1_318.51] {
            let mut rig = Rig::new(rate, irregular());
            let readings = rig.hear(&sine(hz, 1.5, rate), 800);
            let last = *readings.last().expect("readings");
            assert_eq!(rig.reading, Some(last), "the newest is returned");
            assert_eq!((last.rate, last.octave), (rate, Octave::Known));

            let raw = last.estimate.expect("a clear sine").frequency_hz;
            let shown = last.display.expect("a needle");
            assert!(cents(raw, hz).abs() < 0.5, "{hz} Hz at {rate}: raw {raw}");
            assert!(cents(shown, hz).abs() < 0.5, "{hz} Hz at {rate}: {shown}");

            // Half a second apart, both integrals have turned f · t: within half a cent of it.
            let from = readings[readings.len() - 90];
            let turned = |to: Phase, from: Phase| {
                (to.cycles - from.cycles) * f64::from(rate)
                    / index_to_f64(usize::try_from(to.samples - from.samples).expect("small"))
            };
            assert!(cents(turned(last.raw_phase, from.raw_phase), hz).abs() < 0.5);
            assert!(cents(turned(last.display_phase, from.display_phase), hz).abs() < 0.5);
            // No frame went without a pitch, so the integrals cover every sample between the two.
            assert_eq!(
                last.raw_phase.samples - from.raw_phase.samples,
                last.end - from.end,
                "{hz} Hz at {rate}"
            );
        }
    }
}

#[test]
fn a_recording_reads_as_the_chain_reads_it() {
    let audio = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../fixtures/audio");
    for name in ["phone_e2.wav", "steel_a2.wav", "ukulele_g4.wav"] {
        let mut wav = hound::WavReader::open(audio.join(name)).expect("a fixture");
        let spec = wav.spec();
        assert_eq!((spec.channels, spec.bits_per_sample), (1, 24), "{name}");
        let input: Vec<f32> = wav
            .samples::<i32>()
            .map(|sample| to_f32(f64::from(sample.expect("pcm")) / f64::from(1 << 23)))
            .collect();
        let rate = spec.sample_rate;

        let mut front = Front::new(rate, GateConfig::default()).expect("a supported rate");
        let mut analysis = Analysis::new(rate, HOME).expect("a supported rate");
        let mut expected = Vec::new();
        for chunk in input.chunks(256) {
            let mut block = chunk.to_vec();
            let gate = front.process(&mut block);
            analysis.push(&block, gate, |f| {
                expected.extend([(f.end, f.estimate, f.display, f.octave, f.held)]);
            });
            front.set_unpitched(analysis.unpitched());
        }

        let mut rig = Rig::new(rate, BlockPattern::Fixed(256));
        let got: Vec<_> = rig
            .hear(&input, 256)
            .into_iter()
            .filter(|r| r.gate != GateState::Closed)
            .map(|r| (r.end, r.estimate, r.display, r.octave, r.held))
            .collect();
        assert!(expected.iter().any(|(_, e, ..)| e.is_some()), "{name}");
        assert_eq!(got, expected, "{name}");
    }
}

#[test]
fn a_loud_room_raises_the_gate_through_the_flag_that_goes_back() {
    let rate = 48_000;
    let mut room = vec![0.0_f32; 6 * 48_000];
    Noise::new(11).fill(&mut room, 0.02); // over −50 dBFS: it opens the gate at first
    let mut rig = Rig::new(rate, BlockPattern::Fixed(960));
    let readings = rig.hear(&room, 960);
    let open = |r: &Reading| r.gate != GateState::Closed;
    assert!(
        readings.iter().take(200).any(open),
        "the room never opened it"
    );
    let last = readings.last().expect("readings");
    assert_eq!((last.gate, last.estimate), (GateState::Closed, None));
}

#[test]
fn an_overflow_keeps_the_stream_clock_and_shows_no_wrong_note() {
    let rate = 48_000;
    for hz in [82.41, 110.0, 196.0, 329.63, 1_318.51] {
        let tone = sine(hz, 4.0, rate);
        let (before, rest) = tone.split_at(48_000);
        // Longer than the ring holds, at 960 frames a callback.
        let (stalled, after) = rest.split_at(48_000);
        let mut rig = Rig::new(rate, BlockPattern::Fixed(960));
        let mut readings = rig.hear(before, 960);
        rig.play(stalled);
        readings.extend(rig.hear(after, 960));
        assert!(rig.engine.snapshot().blocks_dropped > 0);

        assert!(
            readings.windows(2).all(|w| w[0].end <= w[1].end),
            "{hz} Hz: the clock ran backwards"
        );
        let last = readings.last().expect("readings");
        // One frame never turns the phase by more than a hop, though the clock jumps over the gap.
        assert!(
            readings
                .windows(2)
                .all(|w| w[1].raw_phase.samples - w[0].raw_phase.samples <= 240),
            "{hz} Hz: the gap was integrated"
        );
        // The last frame ends within a Low hop of the last sample played.
        assert!(
            (4 * 48_000 - 240..=4 * 48_000).contains(&last.end),
            "{last:?}"
        );
        // The first reading past the longest jump: where the sound the ring lost ends.
        let resumed = readings
            .windows(2)
            .max_by_key(|w| w[1].end - w[0].end)
            .map_or(0, |w| w[1].end);
        for shown in &readings {
            let Some(display) = shown.display else {
                continue;
            };
            // An octave not yet known shows only its letter and cents.
            let off = cents(display, hz);
            let off = match shown.octave {
                Octave::Known => off,
                Octave::Ambiguous => off - 1_200.0 * (off / 1_200.0).round(),
            };
            // It is an onset like any other: the letter is right from the first, and the cents once the
            // ledger's slowest chain and smoothing lines have passed (`docs/AUDIO_ENGINE.md` §1).
            let settled = (6_400..48_000).contains(&shown.end) || shown.end > resumed + 6_400;
            let limit = if settled { 5.0 } else { 50.0 };
            assert!(off.abs() < limit, "{hz} Hz: {shown:?}");
        }
        assert!(cents(last.display.expect("a needle"), hz).abs() < 0.5);
    }
}

#[test]
fn sampled_at_sixty_hertz_a_held_note_does_not_flicker() {
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    let mut shown = Vec::new();
    // 60 Hz is every 800 samples, while the bursts come every 960.
    for input in sine(110.0, 2.0, 48_000).chunks(800) {
        rig.play(input);
        rig.pump();
        shown.extend([rig.reading.and_then(|r| r.display)]);
    }
    let first = shown.iter().position(Option::is_some).expect("a note");
    assert!(first < 10, "nothing for {first} snapshots");
    assert!(shown[first..].iter().all(Option::is_some));
}

#[test]
fn a_reading_ends_with_its_note() {
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    assert_eq!(rig.reading, None, "nothing has been analysed");
    rig.hear(&sine(110.0, 1.0, 48_000), 960);
    let note = rig.reading.expect("a reading");
    assert!(note.display.is_some());

    rig.hear(&vec![0.0; 48_000], 960);
    let silence = rig.reading.expect("a reading");
    assert_eq!((silence.gate, silence.display), (GateState::Closed, None));
    assert_eq!(silence.end, 96_000);
    // A strobe stops where the note left it, and goes on from there.
    assert!(silence.raw_phase.cycles >= note.raw_phase.cycles);
}

#[test]
fn a_note_that_fades_out_leaves_no_reading_behind_when_the_gate_closes() {
    // Clear to the last frame before the gate closes, unlike a note cut short, whose needle the hold
    // has already blanked.
    let mut note = sine(110.0, 2.5, 48_000);
    for (n, sample) in note.iter_mut().enumerate() {
        *sample *= to_f32((-index_to_f64(n) / 48_000.0 / 0.25).exp());
    }
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    let readings = rig.hear(&note, 960);
    let closed = readings
        .iter()
        .rposition(|r| r.gate != GateState::Closed)
        .expect("it rang")
        + 1;
    assert!(
        readings[closed - 1].display.is_some(),
        "blank before it closed"
    );
    assert!(closed < readings.len(), "the gate never closed");
    for reading in &readings[closed..] {
        assert_eq!((reading.estimate, reading.display), (None, None));
    }
}

#[test]
fn a_gap_ends_the_reading_before_the_next_frame_does() {
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    let tone = sine(110.0, 1.0, 48_000);
    rig.play(&tone);
    rig.pump();
    let before_gap = rig.reading.expect("a reading");
    assert!(before_gap.display.is_some());
    assert!(rig.engine.snapshot().blocks_dropped > 0);

    // Too short to complete a frame in any range.
    rig.play(&tone[..17]);
    rig.pump();
    let after_gap = rig.reading.expect("a reading");
    assert_eq!((after_gap.end, after_gap.display), (48_000, None));
}

#[test]
fn a_stream_that_changes_rate_is_read_at_the_new_one() {
    let (_engine, mut processor, mut analyzer) =
        Engine::prepare_tuner(MAX_BLOCK, 48_000, TunerSettings::default()).expect("prepare");
    let mut frame = 0;
    for rate in [48_000, 44_100] {
        let mut newest = None;
        for input in sine(110.0, 1.0, rate).chunks(480) {
            let info = CallbackInfo {
                frames: input.len(),
                sample_rate: rate,
                input_channels: 1,
                input_frames: input.len(),
                output_channels: 1,
                timestamp: StreamTimestamp {
                    frame,
                    host_time_ns: 0,
                },
                called_ns: 0,
            };
            processor.process(input, &mut vec![0.0; input.len()], &info);
            newest = analyzer.pump().or(newest);
            frame += input.len() as u64;
        }
        let reading = newest.expect("a reading");
        assert_eq!(reading.rate, rate);
        assert!(cents(reading.display.expect("a needle"), 110.0).abs() < 0.5);
    }
}

/// Plays `input` through a callback of 960 frames whose microphone runs late, as AAudio's does: in the
/// callback numbers `late` the last `short` frames have not arrived, are padded with silence, and come
/// first in the next one. Returns every reading, and the input RMS after each callback.
fn play_late(input: &[f32], rate: u32, late: &[usize], short: usize) -> (Vec<Reading>, Vec<f32>) {
    const BURST: usize = 960;
    let (mut engine, mut processor, mut analyzer) =
        Engine::prepare_tuner(MAX_BLOCK, rate, TunerSettings::default()).expect("prepare");
    let (mut readings, mut levels) = (Vec::new(), Vec::new());
    let (mut taken, mut frame) = (0, 0);
    for callback in 0.. {
        let wanted = if late.contains(&callback) {
            BURST - short
        } else {
            BURST
        };
        let got = wanted.min(input.len() - taken);
        if got == 0 && !late.contains(&callback) {
            break;
        }
        let mut block = [0.0; BURST];
        block[..got].copy_from_slice(&input[taken..taken + got]);
        taken += got;
        let info = CallbackInfo {
            frames: BURST,
            sample_rate: rate,
            input_channels: 1,
            input_frames: got,
            output_channels: 1,
            timestamp: StreamTimestamp {
                frame,
                host_time_ns: 0,
            },
            called_ns: 0,
        };
        processor.process(&block, &mut [0.0; BURST], &info);
        analyzer.pump_each(|reading| readings.extend([*reading]));
        levels.extend([engine.snapshot().input_rms]);
        frame += BURST as u64;
    }
    assert_eq!(engine.snapshot().blocks_dropped, 0);
    (readings, levels)
}

#[test]
fn a_late_microphone_never_moves_a_held_note() {
    // All a reading says but its time: the stream clock counts the silence that was padded in.
    let heard = |r: &Reading| Reading {
        end: 0,
        clock: StreamTimestamp::default(),
        ..*r
    };
    for rate in SUPPORTED_RATES {
        for hz in [41.2, 110.0, 329.63] {
            let note = sine(hz, 1.5, rate);
            let (on_time, _) = play_late(&note, rate, &[], 0);
            assert!(on_time.iter().any(|r| r.display.is_some()));
            // 96 frames short, 500 short, and three callbacks in a row with nothing at all.
            for (late, short) in [(&[20, 41][..], 96), (&[25], 500), (&[30, 31, 32], 960)] {
                let (readings, _) = play_late(&note, rate, late, short);
                assert!(
                    readings.windows(2).all(|w| w[0].end <= w[1].end),
                    "{hz} Hz at {rate}, {short} late"
                );
                let (got, expected): (Vec<_>, Vec<_>) = (
                    readings.iter().map(heard).collect(),
                    on_time.iter().map(heard).collect(),
                );
                assert_eq!(got, expected, "{hz} Hz at {rate}, {short} late");
            }
        }
    }
}

#[test]
fn a_late_microphone_does_not_lower_the_level() {
    let note = sine(440.0, 1.0, 48_000);
    let (_, levels) = play_late(&note, 48_000, &[20, 25, 30], 800);
    // A window of 50 ms is under three callbacks: full by the fourth.
    for level in &levels[4..levels.len() - 1] {
        assert!((level - 0.3 / 2.0_f32.sqrt()).abs() < 0.005, "{level}");
    }
}

#[test]
fn a_microphone_that_stops_delivering_ends_the_reading_and_comes_back() {
    let note = sine(110.0, 2.0, 48_000);
    // Callbacks 40 to 59 bring nothing: 400 ms.
    let silent: Vec<usize> = (40..60).collect();
    let (readings, _) = play_late(&note, 48_000, &silent, 960);
    let stopped = 40 * 960;
    let resumed = 60 * 960;
    let shown = |r: &&Reading| r.display.is_some();
    // Its 110 ms are up in the sixth callback, and from then on the reading says so every time.
    let quiet: Vec<_> = readings
        .iter()
        .filter(|r| (stopped + 1..=resumed).contains(&r.end))
        .collect();
    assert_eq!(quiet.len(), 14, "{quiet:?}");
    assert!(
        quiet
            .iter()
            .all(|r| r.gate == GateState::Closed && r.display.is_none())
    );
    // Then an onset like any other.
    let after = readings.iter().filter(|r| r.end > resumed);
    assert!(after.clone().filter(shown).count() > 100);
    for reading in after {
        assert!(
            reading
                .display
                .is_none_or(|hz| cents(hz, 110.0).abs() < 50.0)
        );
    }
}

/// Frames after which `readings` are locked, as the stream frame of the first.
fn locked_at(readings: &[Reading]) -> Option<u64> {
    readings.iter().find(|r| r.locked).map(|r| r.end)
}

#[test]
fn a_note_in_tune_locks_after_a_quarter_of_a_second_and_not_before() {
    for rate in SUPPORTED_RATES {
        let mut rig = Rig::new(rate, irregular());
        let readings = rig.hear(&sine(110.0, 1.0, rate), 800);
        let heard = readings.iter().find(|r| r.estimate.is_some());
        let heard = heard.expect("a pitch").end;
        let locked = locked_at(&readings).expect("it is in tune");
        let hold = u64::from(rate / 4);
        // The clock starts at the first frame in tolerance, within the chain's own settling.
        assert!((heard + hold..heard + hold + 6_400).contains(&locked));
        assert!(rig.reading.expect("a reading").locked);

        // The note ends, and the lock with it.
        rig.hear(&vec![0.0; 48_000], 800);
        assert!(!rig.reading.expect("a reading").locked);
    }
}

#[test]
fn a_new_note_has_to_earn_its_own_lock() {
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    rig.hear(&sine(110.0, 1.0, 48_000), 960);
    // B2, just as much in tune: without a gap, only the pitch class tells them apart.
    let readings = rig.hear(&sine(123.470_825, 1.0, 48_000), 960);
    let b = |r: &&Reading| r.display.is_some_and(|hz| cents(hz, 123.47).abs() < 10.0);
    let first = readings.iter().find(b).expect("the new note").end;
    let locked = readings.iter().filter(b).find(|r| r.locked);
    assert!(locked.expect("it locks").end >= first + 11_000);
}

#[test]
fn the_reference_and_the_tolerance_decide_what_is_in_tune_and_can_change_under_a_note() {
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    // 8 cents sharp of A2 at 440 Hz, and in tune at 442.
    let hz = 110.5;
    assert_eq!(locked_at(&rig.hear(&sine(hz, 1.0, 48_000), 960)), None);

    let at_442 = TunerSettings {
        a4_hz: 442.0,
        ..TunerSettings::default()
    };
    rig.engine.set_tuner(at_442);
    // Whole cycles so far, so the wave goes on where it stopped.
    let note = sine(hz, 2.0, 48_000);
    assert!(locked_at(&rig.hear(&note, 960)).is_some());

    rig.engine.set_tuner(TunerSettings::default());
    assert!(!rig.hear(&note, 960).iter().any(|r| r.locked));
    rig.engine.set_tuner(TunerSettings {
        tolerance_cents: 10.0,
        ..TunerSettings::default()
    });
    assert!(locked_at(&rig.hear(&note, 960)).is_some());
}

#[test]
fn a_new_selection_is_heard_without_a_new_stream() {
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    let low_b = sine(30.87, 1.0, 48_000);
    // High cannot see a low B, and fixed there it never looks elsewhere.
    rig.engine.set_tuner(TunerSettings {
        selection: Selection::Fixed(Range::High),
        ..TunerSettings::default()
    });
    let deaf = rig.hear(&low_b, 960);
    assert!(deaf.iter().all(|r| r.display.is_none()));

    rig.engine.set_tuner(TunerSettings {
        selection: Selection::Fixed(Range::Low),
        ..TunerSettings::default()
    });
    let readings = rig.hear(&low_b, 960);
    let last = readings.last().expect("readings");
    assert!(cents(last.display.expect("a needle"), 30.87).abs() < 1.0);
    assert!(last.end > 90_000, "the clock is still the stream's");
}

#[test]
fn a_reading_carries_the_clock_of_the_callback_it_came_in() {
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    rig.hear(&vec![0.0; 1_920], 960);
    let reading = rig.reading.expect("silence is a reading");
    // The second callback starts at frame 960, 20 ms in, however many blocks it was cut into.
    assert_eq!((reading.end, reading.clock.frame), (1_920, 960));
    assert_eq!(reading.clock.host_time_ns, 20_000_000);
    assert_eq!(reading.called_ns, 20_000_000);
}

#[test]
fn an_analyzer_knows_when_its_stream_is_gone() {
    let mut rig = Rig::new(48_000, BlockPattern::Fixed(960));
    assert!(!rig.analyzer.is_abandoned());
    rig.backend.close().expect("close");
    assert!(rig.analyzer.is_abandoned());
}

#[test]
fn an_engine_without_a_tuner_analyses_nothing() {
    let (mut engine, _processor) = Engine::prepare(MAX_BLOCK, 48_000).expect("prepare");
    assert!(!engine.snapshot().analysing);
}
