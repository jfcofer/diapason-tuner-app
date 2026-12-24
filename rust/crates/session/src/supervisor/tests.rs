//! The supervisor on virtual time, through `OfflineBackend`: no thread, no wall clock.

use diapason_audio_io::{
    AudioBackend, AudioCallback, AudioError, BlockPattern, OfflineBackend, StreamConfig,
    StreamHandle, StreamTimestamp,
};

use std::f32::consts::TAU;

use diapason_engine::{GateState, Range, Selection};

use super::*;

const MS: u64 = 1_000_000;

/// `OfflineBackend`, plus opens that fail on demand and a count of open attempts.
struct Flaky {
    inner: OfflineBackend,
    /// Every open fails with this.
    fail_all: Option<AudioError>,
    /// Opens that ask for the microphone fail with this.
    fail_input: Option<AudioError>,
    /// Open attempts so far, failed or not.
    opens: u32,
    /// Open attempts that asked for the microphone.
    input_opens: u32,
    /// The rate the device runs at unless it is asked for an exact one, as `AAudioBackend`'s does.
    native_rate: u32,
    /// Opens that insist on a rate fail.
    fail_exact: bool,
    /// What `report` says while a stream is open, for the buffer policy.
    report: BackendReport,
    /// Every buffer size the supervisor asked for.
    buffer_requests: Vec<u32>,
}

impl Flaky {
    fn new() -> Self {
        Self {
            inner: OfflineBackend::new(BlockPattern::Fixed(256)),
            fail_all: None,
            fail_input: None,
            opens: 0,
            input_opens: 0,
            native_rate: 48_000,
            fail_exact: false,
            report: BackendReport::default(),
            buffer_requests: Vec::new(),
        }
    }
}

impl AudioBackend for Flaky {
    fn name(&self) -> &'static str {
        "flaky"
    }

    fn open(
        &mut self,
        config: StreamConfig,
        callback: Box<dyn AudioCallback>,
    ) -> diapason_audio_io::Result<StreamHandle> {
        self.opens += 1;
        if config.input_channels > 0 {
            self.input_opens += 1;
        }
        if let Some(error) = &self.fail_all {
            return Err(error.clone());
        }
        if config.input_channels > 0
            && let Some(error) = &self.fail_input
        {
            return Err(error.clone());
        }
        if config.exact_rate && self.fail_exact {
            return Err(platform_error());
        }
        let mut granted = config;
        if !config.exact_rate {
            granted.sample_rate = self.native_rate;
        }
        self.inner.open(granted, callback)
    }

    fn actual_config(&self) -> Option<StreamConfig> {
        self.inner.actual_config()
    }

    fn timestamp(&self) -> Option<StreamTimestamp> {
        self.inner.timestamp()
    }

    fn report(&self) -> BackendReport {
        if self.inner.actual_config().is_some() {
            self.report
        } else {
            BackendReport::default()
        }
    }

    fn set_buffer_frames(&mut self, frames: u32) -> Option<u32> {
        self.buffer_requests.push(frames);
        self.report.buffer_frames = Some(frames);
        Some(frames)
    }

    fn close(&mut self) -> diapason_audio_io::Result<()> {
        self.inner.close()
    }
}

/// A device that grants two 192-frame bursts and could hold eight.
fn tunable() -> BackendReport {
    BackendReport {
        output_xruns: Some(0),
        buffer_frames: Some(384),
        buffer_capacity_frames: Some(1536),
        frames_per_burst: Some(192),
        ..BackendReport::default()
    }
}

/// Push `frames` through whatever stream is open, so the engine applies its commands.
fn render(supervisor: &mut Supervisor<Flaky>, frames: usize) {
    let config = supervisor
        .backend_mut()
        .inner
        .actual_config()
        .expect("a stream is open");
    let input = vec![0.0; frames * config.input_channels];
    let mut output = vec![0.0; frames * config.output_channels];
    supervisor
        .backend_mut()
        .inner
        .render(&input, &mut output)
        .expect("render");
}

/// Play `hz` for `ms` milliseconds into the open stream, with `feed` analysing as it comes, and
/// collect what the supervisor hands out.
fn listen(
    supervisor: &mut Supervisor<Flaky>,
    feed: &mut Feed,
    hz: f32,
    ms: u32,
) -> Vec<TunerReading> {
    let config = supervisor.backend_mut().inner.actual_config();
    let config = config.expect("a stream is open");
    let rate = f32::from(u16::try_from(config.sample_rate).expect("44.1 or 48 kHz"));
    let mut turn = 0.0_f32;
    let samples: Vec<f32> = (0..config.sample_rate / 1000 * ms)
        .map(|_| {
            turn = (turn + hz / rate).fract();
            0.3 * (TAU * turn).sin()
        })
        .collect();
    let mut readings = Vec::new();
    for input in samples.chunks(960) {
        let mut output = vec![0.0; input.len() * config.output_channels];
        let backend = &mut supervisor.backend_mut().inner;
        backend.render(input, &mut output).expect("render");
        feed.analyzer.pump();
        readings.extend(supervisor.new_reading());
    }
    readings
}

fn platform_error() -> AudioError {
    AudioError::Platform {
        operation: "open the output stream",
        code: -899,
    }
}

#[test]
fn a_stopped_session_reports_nothing_open() {
    let mut supervisor = Supervisor::new(Flaky::new());
    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Stopped);
    assert_eq!(snapshot.config, None);
    assert!(!snapshot.input_active);
    assert_eq!(snapshot.backend, "flaky");
}

#[test]
fn start_opens_a_duplex_stream_and_plays_the_tone_asked_for_before_it() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start_tone(440.0, 0.5);
    supervisor.start(true, 0);
    render(&mut supervisor, 1024);

    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Running);
    assert!(snapshot.input_active);
    assert_eq!(snapshot.config.map(|c| c.input_channels), Some(1));
    assert_eq!(snapshot.engine.tone_hz, Some(440.0));
    assert!(snapshot.callbacks > 0);
}

#[test]
fn a_disconnect_rebuilds_after_the_first_backoff_and_replays_the_tone() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(true, 0);
    supervisor.start_tone(220.0, 0.25);
    render(&mut supervisor, 512);
    supervisor.backend_mut().inner.simulate_disconnect();

    supervisor.tick(100 * MS);
    assert_eq!(supervisor.snapshot().state, SessionState::Recovering);
    assert_eq!(
        supervisor.snapshot().config,
        None,
        "the broken stream is closed"
    );

    supervisor.tick(149 * MS);
    assert_eq!(supervisor.snapshot().state, SessionState::Recovering);
    supervisor.tick(150 * MS);
    render(&mut supervisor, 512);

    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Running);
    assert_eq!(snapshot.rebuilds, 1);
    assert!(snapshot.input_active);
    assert_eq!(
        snapshot.engine.tone_hz,
        Some(220.0),
        "desired state was replayed"
    );
}

#[test]
fn recovery_backs_off_exponentially_and_gives_up_after_ten_seconds() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(false, 0);
    supervisor.backend_mut().fail_all = Some(platform_error());
    supervisor.backend_mut().inner.simulate_disconnect();
    supervisor.tick(0);

    // Step virtual time 1 ms at a time and note when each reopen is attempted.
    let mut attempts = Vec::new();
    let mut now = 0;
    while supervisor.snapshot().state == SessionState::Recovering {
        now += MS;
        let before = supervisor.backend_mut().opens;
        supervisor.tick(now);
        if supervisor.backend_mut().opens > before {
            attempts.push(now / MS);
        }
        assert!(now < 30_000 * MS, "never gave up");
    }

    assert_eq!(&attempts[..6], &[50, 150, 350, 750, 1550, 3150]);
    let gaps: Vec<u64> = attempts.windows(2).map(|w| w[1] - w[0]).collect();
    assert!(
        gaps.iter().all(|&gap| gap <= 2000),
        "capped at 2 s: {gaps:?}"
    );
    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Failed);
    assert_eq!(snapshot.fault, Some(Fault::DeviceUnavailable));
    assert!(now >= 10_000 * MS, "gave up early, at {now}");
    assert_eq!(snapshot.rebuilds, 0);
}

#[test]
fn a_failed_microphone_falls_back_to_output_only_without_a_rebuild_loop() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().fail_input = Some(AudioError::PermissionDenied);
    supervisor.start(true, 0);

    let snapshot = supervisor.snapshot();
    assert_eq!(
        snapshot.state,
        SessionState::Running,
        "the output still runs"
    );
    assert!(!snapshot.input_active);
    assert_eq!(snapshot.input_fault, Some(Fault::PermissionDenied));

    let opens = supervisor.backend_mut().opens;
    for tick in 1..100 {
        supervisor.tick(tick * 33 * MS);
    }
    assert_eq!(
        supervisor.backend_mut().opens,
        opens,
        "no retry until asked"
    );

    // Asking again, say once the permission is granted, retries the microphone.
    supervisor.backend_mut().fail_input = None;
    supervisor.start(true, 4000 * MS);
    supervisor.tick(4033 * MS);
    let snapshot = supervisor.snapshot();
    assert!(snapshot.input_active);
    assert_eq!(snapshot.input_fault, None);
}

#[test]
fn changing_whether_the_microphone_is_wanted_rebuilds_without_counting_a_route_change() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(false, 0);
    assert!(!supervisor.snapshot().input_active);

    supervisor.start(true, 10 * MS);
    supervisor.tick(20 * MS);
    assert!(supervisor.snapshot().input_active);

    supervisor.start(false, 30 * MS);
    supervisor.tick(40 * MS);
    let snapshot = supervisor.snapshot();
    assert!(!snapshot.input_active, "the microphone is released");
    assert_eq!(snapshot.rebuilds, 0);
}

#[test]
fn a_refused_configuration_fails_at_once_and_start_retries_it() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().fail_all =
        Some(AudioError::UnsupportedConfiguration("no stereo".to_owned()));
    supervisor.start(false, 0);
    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Failed);
    assert_eq!(snapshot.fault, Some(Fault::ConfigurationUnsupported));
    assert!(snapshot.last_error.is_some());

    supervisor.backend_mut().fail_all = None;
    supervisor.start(false, MS);
    assert_eq!(supervisor.snapshot().state, SessionState::Running);
    assert_eq!(supervisor.snapshot().fault, None);
}

#[test]
fn stop_closes_the_stream_and_ends_recovery() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(true, 0);
    supervisor.backend_mut().inner.simulate_disconnect();
    supervisor.tick(MS);
    supervisor.stop();

    let opens = supervisor.backend_mut().opens;
    supervisor.tick(10_000 * MS);
    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Stopped);
    assert_eq!(snapshot.config, None);
    assert_eq!(supervisor.backend_mut().opens, opens);
}

#[test]
fn a_stopped_tone_stays_stopped_across_a_rebuild() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(false, 0);
    supervisor.start_tone(440.0, 0.5);
    supervisor.stop_tone();
    supervisor.backend_mut().inner.simulate_disconnect();
    supervisor.tick(0);
    supervisor.tick(FIRST_RETRY_NS);
    render(&mut supervisor, 512);
    assert_eq!(supervisor.snapshot().engine.tone_hz, None);
}

#[test]
fn a_device_lost_for_a_moment_keeps_the_microphone_wanted() {
    // Found in review: both opens failing used to be blamed on the microphone, so recovery came
    // back output-only and the tuner stayed deaf until restart.
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(true, 0);
    supervisor.backend_mut().inner.simulate_disconnect();
    supervisor.tick(0);

    supervisor.backend_mut().fail_all = Some(platform_error());
    supervisor.tick(FIRST_RETRY_NS);
    assert_eq!(supervisor.snapshot().state, SessionState::Recovering);
    assert_eq!(
        supervisor.snapshot().input_fault,
        None,
        "the device failed, not the microphone"
    );

    supervisor.backend_mut().fail_all = None;
    supervisor.tick(FIRST_RETRY_NS + 100 * MS);
    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Running);
    assert!(
        snapshot.input_active,
        "the microphone came back with the device"
    );
    assert_eq!(snapshot.rebuilds, 1);
}

#[test]
fn a_command_dropped_on_a_full_queue_is_restored_on_the_next_tick() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(false, 0);
    // No callbacks run, so nothing drains the queue: fill it, then lose the StopTone.
    while supervisor.snapshot().commands_dropped == 0 {
        supervisor.start_tone(440.0, 0.5);
    }
    let dropped = supervisor.snapshot().commands_dropped;
    supervisor.stop_tone();
    assert_eq!(
        supervisor.snapshot().commands_dropped,
        dropped + 1,
        "the StopTone was dropped"
    );

    render(&mut supervisor, 256); // the audio thread drains the queue: the tone is on
    supervisor.tick(33 * MS); // the supervisor sends the desired state again
    render(&mut supervisor, 256);
    assert_eq!(
        supervisor.snapshot().engine.tone_hz,
        None,
        "the lost StopTone was restored"
    );
}

#[test]
fn stopping_clears_a_microphone_fault() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().fail_input = Some(AudioError::PermissionDenied);
    supervisor.start(true, 0);
    assert!(supervisor.snapshot().input_fault.is_some());
    supervisor.stop();
    assert_eq!(supervisor.snapshot().input_fault, None);
}

/// What `AAudio` returns for an input opened without `RECORD_AUDIO`: generic, so it says nothing
/// about the permission (`T-002b` part 2a, on the Redmi).
fn refused_input() -> AudioError {
    AudioError::Platform {
        operation: "open the input stream",
        code: -896,
    }
}

#[test]
fn a_denied_microphone_is_never_asked_for_and_is_reported_as_denied() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.set_microphone_access(MicrophoneAccess::Denied);
    supervisor.start(true, 0);

    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Running, "the output runs");
    assert!(!snapshot.input_active);
    assert_eq!(snapshot.input_fault, Some(Fault::PermissionDenied));
    assert_eq!(
        supervisor.backend_mut().input_opens,
        0,
        "the platform was never asked"
    );

    for tick in 1..100 {
        supervisor.tick(tick * 33 * MS);
    }
    assert_eq!(
        supervisor.backend_mut().input_opens,
        0,
        "and is not asked on a tick"
    );
}

#[test]
fn granting_the_microphone_while_running_brings_it_back_and_replays_the_tone() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.set_microphone_access(MicrophoneAccess::Denied);
    supervisor.start(true, 0);
    supervisor.start_tone(440.0, 0.5);

    supervisor.set_microphone_access(MicrophoneAccess::Granted);
    assert_eq!(supervisor.snapshot().input_fault, None, "cleared at once");
    supervisor.tick(33 * MS);
    render(&mut supervisor, 512);

    let snapshot = supervisor.snapshot();
    assert!(snapshot.input_active);
    assert_eq!(
        snapshot.engine.tone_hz,
        Some(440.0),
        "desired state was replayed"
    );
    assert_eq!(snapshot.rebuilds, 0, "not a route change");
}

#[test]
fn denying_the_microphone_while_running_releases_it_and_keeps_the_output() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.set_microphone_access(MicrophoneAccess::Granted);
    supervisor.start(true, 0);
    supervisor.start_tone(220.0, 0.25);
    assert!(supervisor.snapshot().input_active);

    supervisor.set_microphone_access(MicrophoneAccess::Denied);
    assert_eq!(
        supervisor.snapshot().input_fault,
        Some(Fault::PermissionDenied)
    );
    supervisor.tick(33 * MS);
    render(&mut supervisor, 512);

    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Running);
    assert!(!snapshot.input_active, "the microphone is released");
    assert_eq!(snapshot.input_fault, Some(Fault::PermissionDenied));
    assert_eq!(
        snapshot.engine.tone_hz,
        Some(220.0),
        "desired state was replayed"
    );
}

#[test]
fn a_granted_microphone_that_still_fails_is_blamed_on_the_device() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.set_microphone_access(MicrophoneAccess::Granted);
    supervisor.backend_mut().fail_input = Some(refused_input());
    supervisor.start(true, 0);

    let snapshot = supervisor.snapshot();
    assert!(!snapshot.input_active);
    assert_eq!(snapshot.input_fault, Some(Fault::DeviceUnavailable));
    assert_eq!(snapshot.last_error, Some(refused_input()));
}

#[test]
fn the_permission_outlives_a_stop_and_a_restart() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.set_microphone_access(MicrophoneAccess::Denied);
    supervisor.start(true, 0);
    supervisor.stop();
    assert_eq!(
        supervisor.snapshot().input_fault,
        None,
        "stop clears the fault"
    );

    supervisor.start(true, 10 * MS);
    assert_eq!(
        supervisor.snapshot().input_fault,
        Some(Fault::PermissionDenied)
    );
    assert_eq!(supervisor.backend_mut().input_opens, 0);
}

#[test]
fn a_denial_reported_before_the_microphone_is_wanted_still_names_the_permission() {
    // Found in review: the engine contract's order. The fault was stored only when the denial
    // arrived with the microphone already wanted, and start() wiped it.
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(false, 0);
    supervisor.set_microphone_access(MicrophoneAccess::Denied);
    supervisor.start(true, MS);
    supervisor.tick(33 * MS);

    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Running);
    assert!(!snapshot.input_active);
    assert_eq!(snapshot.input_fault, Some(Fault::PermissionDenied));
    assert_eq!(supervisor.backend_mut().input_opens, 0);

    // A retry, as the UI's "Retry microphone" sends, keeps saying why.
    supervisor.start(true, 66 * MS);
    supervisor.tick(99 * MS);
    assert_eq!(
        supervisor.snapshot().input_fault,
        Some(Fault::PermissionDenied)
    );
}

#[test]
fn a_new_grant_retries_a_microphone_that_failed_while_the_permission_was_unknown() {
    // Under Unknown, AAudio's -896 is most likely the missing permission, so the grant that
    // follows is worth one retry.
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().fail_input = Some(refused_input());
    supervisor.start(true, 0);
    assert_eq!(
        supervisor.snapshot().input_fault,
        Some(Fault::DeviceUnavailable)
    );

    supervisor.backend_mut().fail_input = None;
    supervisor.set_microphone_access(MicrophoneAccess::Granted);
    supervisor.tick(33 * MS);
    assert!(supervisor.snapshot().input_active);
}

#[test]
fn repeating_a_grant_is_not_a_retry_so_a_failing_microphone_cannot_loop() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.set_microphone_access(MicrophoneAccess::Granted);
    supervisor.backend_mut().fail_input = Some(refused_input());
    supervisor.start(true, 0);
    let opens = supervisor.backend_mut().opens;

    for tick in 1..100 {
        supervisor.set_microphone_access(MicrophoneAccess::Granted);
        supervisor.tick(tick * 33 * MS);
    }
    assert_eq!(
        supervisor.backend_mut().opens,
        opens,
        "no reopen without a new fact"
    );
    assert_eq!(
        supervisor.snapshot().input_fault,
        Some(Fault::DeviceUnavailable)
    );
}

#[test]
fn an_output_underrun_grows_the_buffer_by_one_burst_and_only_once_per_underrun() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().report = tunable();
    supervisor.start(false, 0);
    supervisor.tick(33 * MS);
    assert!(
        supervisor.backend_mut().buffer_requests.is_empty(),
        "no underrun, no growth"
    );

    supervisor.backend_mut().report.output_xruns = Some(1);
    supervisor.tick(66 * MS);
    supervisor.tick(99 * MS);
    assert_eq!(
        supervisor.backend_mut().buffer_requests,
        [576],
        "one burst, once"
    );

    supervisor.backend_mut().report.output_xruns = Some(3);
    supervisor.tick(132 * MS);
    assert_eq!(supervisor.backend_mut().buffer_requests, [576, 768]);
    assert_eq!(supervisor.snapshot().report.buffer_frames, Some(768));
}

#[test]
fn the_buffer_never_grows_past_its_capacity() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().report = BackendReport {
        buffer_frames: Some(1500),
        ..tunable()
    };
    supervisor.start(false, 0);
    for xruns in 1..5 {
        supervisor.backend_mut().report.output_xruns = Some(xruns);
        supervisor.tick(u64::from(xruns) * 33 * MS);
    }
    assert_eq!(
        supervisor.backend_mut().buffer_requests,
        [1536],
        "capped once, then left alone"
    );
}

#[test]
fn a_new_stream_counts_underruns_from_zero() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().report = BackendReport {
        output_xruns: Some(5),
        ..tunable()
    };
    supervisor.start(false, 0);
    supervisor.tick(33 * MS);
    assert_eq!(supervisor.backend_mut().buffer_requests.len(), 1);

    // A rebuild: the new stream's counter restarts, so its first underrun must still count.
    supervisor.backend_mut().inner.simulate_disconnect();
    supervisor.tick(66 * MS);
    supervisor.backend_mut().report = BackendReport {
        output_xruns: Some(1),
        ..tunable()
    };
    supervisor.tick(66 * MS + FIRST_RETRY_NS);
    supervisor.tick(66 * MS + FIRST_RETRY_NS + 33 * MS);
    assert_eq!(supervisor.backend_mut().buffer_requests.len(), 2);
}

#[test]
fn an_underrun_count_reset_by_the_platform_does_not_switch_growth_off() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().report = BackendReport {
        output_xruns: Some(4),
        ..tunable()
    };
    supervisor.start(false, 0);
    supervisor.tick(33 * MS);
    supervisor.backend_mut().report.output_xruns = Some(0);
    supervisor.tick(66 * MS);
    supervisor.backend_mut().report.output_xruns = Some(1);
    supervisor.tick(99 * MS);
    assert_eq!(
        supervisor.backend_mut().buffer_requests.len(),
        2,
        "the underrun after the reset grew the buffer"
    );
}

#[test]
fn a_stream_reopened_at_another_rate_is_analysed_at_it_in_a_new_epoch() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(true, 0);
    let mut feed = supervisor.take_feed().expect("the microphone is open");
    assert!(supervisor.take_feed().is_none(), "handed over once");
    let before = listen(&mut supervisor, &mut feed, 110.0, 500);
    let before = before.last().expect("readings");
    assert_eq!((before.epoch, before.reading.rate), (1, 48_000));

    // The headphones go, and what is left runs at 44.1 kHz.
    supervisor.backend_mut().native_rate = 44_100;
    supervisor.backend_mut().inner.simulate_disconnect();
    supervisor.tick(0);
    assert!(feed.analyzer.is_abandoned(), "its thread can let it go");
    assert!(!supervisor.listening());
    assert_eq!(supervisor.new_reading(), None);

    supervisor.tick(FIRST_RETRY_NS);
    let mut feed = supervisor.take_feed().expect("a new analyzer");
    let after = listen(&mut supervisor, &mut feed, 110.0, 500);
    let first = after.first().expect("readings").reading.end;
    assert!(first < before.reading.end, "the stream clock starts again");
    let after = after.last().expect("readings");
    assert_eq!((after.epoch, after.reading.rate), (2, 44_100));
    let shown = after.reading.display.expect("a needle");
    assert!((shown / 110.0 - 1.0).abs() < 1e-3, "{shown} Hz");
}

#[test]
fn an_output_only_stream_has_nothing_to_analyse() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(false, 0);
    assert!(supervisor.take_feed().is_none());
    assert!(!supervisor.listening());
    render(&mut supervisor, 4_800);
    assert_eq!(supervisor.new_reading(), None);
    assert!(!supervisor.snapshot().engine.analysing);

    // Nor one whose microphone failed to open.
    supervisor.stop();
    supervisor.backend_mut().fail_input = Some(refused_input());
    supervisor.start(true, 0);
    assert_eq!(supervisor.snapshot().state, SessionState::Running);
    assert!(supervisor.take_feed().is_none() && !supervisor.listening());
}

#[test]
fn no_reading_follows_a_stop_and_a_new_start_is_a_new_epoch() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(true, 0);
    let mut feed = supervisor.take_feed().expect("an analyzer");
    listen(&mut supervisor, &mut feed, 110.0, 200);
    // One more is waiting to be read when the stop comes.
    render(&mut supervisor, 960);
    feed.analyzer.pump();
    supervisor.stop();
    feed.analyzer.pump();
    assert_eq!(supervisor.new_reading(), None);

    supervisor.start(true, MS);
    assert_eq!(supervisor.new_reading(), None, "not the last stream's");
    let mut feed = supervisor.take_feed().expect("an analyzer");
    let readings = listen(&mut supervisor, &mut feed, 110.0, 200);
    assert!(readings.iter().all(|r| r.epoch == 2));

    // Stopped before anyone took it: there is no stream for it to follow.
    supervisor.stop();
    supervisor.start(true, 2 * MS);
    supervisor.stop();
    assert!(supervisor.take_feed().is_none());
}

#[test]
fn a_reading_is_handed_out_once() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.start(true, 0);
    let mut feed = supervisor.take_feed().expect("an analyzer");
    assert_eq!(supervisor.new_reading(), None, "nothing was heard yet");
    render(&mut supervisor, 960);
    feed.analyzer.pump();
    let silence = supervisor.new_reading().expect("silence is a reading");
    assert_eq!(silence.reading.gate, GateState::Closed);
    // The last of its four blocks started at 768.
    assert_eq!((silence.reading.end, silence.clock.frame), (960, 768));
    assert_eq!(supervisor.new_reading(), None, "the clock has not moved");
}

#[test]
fn the_tuners_settings_are_replayed_into_every_stream() {
    // In tune at A4 = 442 Hz, and 8 cents sharp at 440.
    let hz = 110.5;
    let at_442 = TunerSettings {
        a4_hz: 442.0,
        ..TunerSettings::default()
    };
    let locks = |supervisor: &mut Supervisor<Flaky>, feed: &mut Feed| {
        let readings = listen(supervisor, feed, hz, 1_000);
        readings.iter().any(|r| r.reading.locked)
    };
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.set_tuner(at_442); // before there is any stream
    supervisor.start(true, 0);
    let mut feed = supervisor.take_feed().expect("an analyzer");
    assert!(locks(&mut supervisor, &mut feed));

    supervisor.set_tuner(TunerSettings::default()); // while one runs
    assert!(!locks(&mut supervisor, &mut feed));
    supervisor.set_tuner(at_442);
    supervisor.backend_mut().inner.simulate_disconnect();
    supervisor.tick(0);
    supervisor.tick(FIRST_RETRY_NS); // and after a rebuild
    let mut feed = supervisor.take_feed().expect("an analyzer");
    assert!(locks(&mut supervisor, &mut feed));

    // The selection too, set while only the output runs.
    supervisor.start(false, 0);
    supervisor.tick(FIRST_RETRY_NS);
    supervisor.set_tuner(TunerSettings {
        selection: Selection::Fixed(Range::High),
        ..at_442
    });
    supervisor.start(true, FIRST_RETRY_NS);
    supervisor.tick(2 * FIRST_RETRY_NS);
    let mut feed = supervisor.take_feed().expect("an analyzer");
    let deaf = listen(&mut supervisor, &mut feed, 41.2, 500);
    assert!(deaf.iter().all(|r| r.reading.display.is_none()));
}

#[test]
fn the_thread_is_told_how_often_the_device_moves_audio() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().report = tunable(); // 192 frames a burst
    supervisor.start(true, 0);
    let feed = supervisor.take_feed().expect("an analyzer");
    assert_eq!(feed.burst, Duration::from_millis(4));

    supervisor.stop();
    supervisor.backend_mut().report = BackendReport::default();
    supervisor.start(true, 0);
    let feed = supervisor.take_feed().expect("an analyzer");
    assert_eq!(feed.burst, Duration::ZERO, "unknown");
}

#[test]
fn a_rate_the_tuner_cannot_analyse_is_traded_for_one_it_can() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().native_rate = 96_000;
    supervisor.start(true, 0);
    let config = supervisor.snapshot().config.expect("a stream");
    assert_eq!((config.sample_rate, config.exact_rate), (48_000, true));
    assert_eq!(supervisor.backend_mut().opens, 2);
    let mut feed = supervisor.take_feed().expect("an analyzer");
    let readings = listen(&mut supervisor, &mut feed, 110.0, 500);
    let shown = readings.last().expect("readings").reading.display;
    assert!((shown.expect("a needle") / 110.0 - 1.0).abs() < 1e-3);

    // Without the microphone there is nothing to analyse, so nothing to pay for.
    supervisor.start(false, 0);
    supervisor.tick(MS);
    let config = supervisor.snapshot().config.expect("a stream");
    assert_eq!((config.sample_rate, config.exact_rate), (96_000, false));
}

#[test]
fn a_rate_the_tuner_can_analyse_is_never_traded() {
    for native_rate in [44_100, 48_000] {
        let mut supervisor = Supervisor::new(Flaky::new());
        supervisor.backend_mut().native_rate = native_rate;
        supervisor.start(true, 0);
        assert_eq!(supervisor.backend_mut().opens, 1);
        let config = supervisor.snapshot().config.expect("a stream");
        assert_eq!(
            (config.sample_rate, config.exact_rate),
            (native_rate, false)
        );
    }
}

#[test]
fn a_device_that_refuses_another_rate_still_runs_at_its_own() {
    let mut supervisor = Supervisor::new(Flaky::new());
    supervisor.backend_mut().native_rate = 96_000;
    supervisor.backend_mut().fail_exact = true;
    supervisor.start(true, 0);
    render(&mut supervisor, 960);

    let snapshot = supervisor.snapshot();
    assert_eq!(snapshot.state, SessionState::Running);
    assert_eq!(snapshot.config.map(|c| c.sample_rate), Some(96_000));
    assert!(snapshot.input_active, "the level still shows");
    assert!(!snapshot.engine.analysing);
    assert_eq!(snapshot.last_error, Some(platform_error()));
    let opens = supervisor.backend_mut().opens;
    supervisor.tick(33 * MS);
    assert_eq!(
        supervisor.backend_mut().opens,
        opens,
        "and it is left alone"
    );
}
