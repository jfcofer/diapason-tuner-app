//! The decisions: when to open, rebuild, give up, and what to replay.

use std::time::Duration;

use diapason_audio_io::{
    AudioBackend, AudioError, BackendReport, StreamConfig, StreamHandle, StreamTimestamp,
};
use diapason_engine::{
    Analyzer, Command, Engine, EngineError, EngineSnapshot, Processor, Reading, SUPPORTED_RATES,
    TunerSettings,
};

use crate::analysis::Feed;

/// The largest block the session asks a backend for. Larger platform callbacks are cut to it.
/// 1024 frames is ~21 ms at 48 kHz, above any low-latency burst, and costs a few kilobytes.
pub const MAX_BLOCK_FRAMES: usize = 1024;

/// The rate the engine is prepared for. Backends that pick the device's native rate (Android)
/// ignore it, and the engine follows the rate granted (`docs/PLATFORM_AUDIO.md` §2). Insisted on only
/// where the tuner cannot analyse the native one ([`Supervisor::try_open`]).
const PREFERRED_SAMPLE_RATE: u32 = 48_000;
const OUTPUT_CHANNELS: usize = 2;
const INPUT_CHANNELS: usize = 1;

/// The first wait before reopening a broken stream. Each failure doubles it, up to the cap.
const FIRST_RETRY_NS: u64 = 50_000_000;
const MAX_RETRY_NS: u64 = 2_000_000_000;
/// How long recovery keeps trying before it reports the device as unavailable.
const GIVE_UP_NS: u64 = 10_000_000_000;

/// Where the session is in its lifecycle.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum SessionState {
    /// No stream, and none wanted.
    #[default]
    Stopped,
    /// A stream is open and running.
    Running,
    /// The stream broke or would not open; the session is waiting to reopen it.
    Recovering,
    /// The session gave up. [`SessionSnapshot::fault`] says why. Starting again retries.
    Failed,
}

/// Why something failed, in the terms the UI offers a recovery for (`docs/ARCHITECTURE.md` §7).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fault {
    /// The microphone permission is missing.
    PermissionDenied,
    /// The device is gone, busy or broken. Worth retrying.
    DeviceUnavailable,
    /// The device refused the configuration. Retrying the same request will not help.
    ConfigurationUnsupported,
    /// A bug in this app, not in the device.
    Internal,
}

impl From<&AudioError> for Fault {
    fn from(error: &AudioError) -> Self {
        match error {
            AudioError::PermissionDenied => Self::PermissionDenied,
            AudioError::Disconnected | AudioError::Platform { .. } => Self::DeviceUnavailable,
            AudioError::UnsupportedConfiguration(_) => Self::ConfigurationUnsupported,
            AudioError::InvalidConfig(_)
            | AudioError::AlreadyOpen
            | AudioError::NotOpen
            | AudioError::BufferMismatch(_) => Self::Internal,
        }
    }
}

/// What the platform says about the microphone permission. The session needs it because a
/// refused microphone does not say why: `AAudio` fails with a generic code (`-896`), and iOS records
/// silence. So the session is told, and never asks the platform for a microphone it may not use.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum MicrophoneAccess {
    /// Not yet reported. The microphone is tried, and a failure is blamed on the device.
    #[default]
    Unknown,
    /// The user granted the permission.
    Granted,
    /// The user refused it, or revoked it.
    Denied,
}

/// Everything the UI and the diagnostics overlay need, at one moment.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct SessionSnapshot {
    /// Where the session is in its lifecycle.
    pub state: SessionState,
    /// The backend's name.
    pub backend: &'static str,
    /// The engine's latest snapshot. The default while no stream is open.
    pub engine: EngineSnapshot,
    /// What the device granted. `None` while no stream is open.
    pub config: Option<StreamConfig>,
    /// Whether the open stream has the microphone.
    pub input_active: bool,
    /// Callbacks completed by the current stream.
    pub callbacks: u64,
    /// The current stream's slowest callback, in nanoseconds.
    pub worst_callback_ns: u64,
    /// Blocks the microphone had not delivered in time, on the current stream.
    pub input_underruns: u64,
    /// Microphone frames the start-up drain discarded, on the current stream: latency removed.
    pub input_frames_shed: u64,
    /// Path, preset, burst and xruns, as the backend reports them.
    pub report: BackendReport,
    /// Streams rebuilt after the platform broke one: a route change or a lost device. The UI shows
    /// a brief indicator when this rises (`docs/PLATFORM_AUDIO.md` §2).
    pub rebuilds: u32,
    /// Why the session is [`SessionState::Failed`].
    pub fault: Option<Fault>,
    /// Why the stream is running without the microphone it was asked for.
    pub input_fault: Option<Fault>,
    /// The most recent error from the backend, verbatim, for support reports.
    pub last_error: Option<AudioError>,
    /// Commands the audio thread could not take because its queue was full. They are not lost:
    /// the desired state is sent again on every tick until the queue takes it.
    pub commands_dropped: u32,
}

/// What the tuner heard, and which stream it heard it on.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TunerReading {
    /// Rises with every stream opened. The stream clock and the phase integrals start again with it, so
    /// nothing in [`Self::reading`] compares with a reading of another epoch.
    pub epoch: u32,
    /// What it heard.
    pub reading: Reading,
    /// The newest block's place on the stream clock and the host clock, to turn
    /// [`Reading::end`] into a moment. The host time is when the block is *heard*, not captured, so only
    /// the rate between two of these means anything for the microphone.
    pub clock: StreamTimestamp,
}

/// What has been asked for. Replayed into every new engine.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
struct Desired {
    input: bool,
    tone: Option<(f32, f32)>,
    tuner: TunerSettings,
}

/// The open stream's control side.
struct Live {
    engine: Engine,
    handle: StreamHandle,
    input: bool,
    /// [`Reading::end`] of the last reading handed out.
    read_until: u64,
}

#[derive(Debug, Clone, Copy, Default)]
struct Retry {
    attempt: u32,
    next_at_ns: u64,
    since_ns: u64,
    after_disconnect: bool,
}

/// The session's decisions, with no thread and no clock of its own (`docs/adr/0022`).
///
/// Call [`tick`](Self::tick) regularly with a monotonic time. Each tick checks the open stream and
/// rebuilds it if it broke or no longer matches what was asked for.
pub struct Supervisor<B> {
    backend: B,
    desired: Desired,
    microphone: MicrophoneAccess,
    live: Option<Live>,
    state: SessionState,
    retry: Retry,
    rebuilds: u32,
    fault: Option<Fault>,
    input_fault: Option<Fault>,
    last_error: Option<AudioError>,
    commands_dropped: u32,
    /// A command was dropped; send the desired state again on the next tick.
    resend: bool,
    /// Output underruns of the open stream already answered by growing its buffer.
    output_xruns_seen: u32,
    /// Streams opened so far.
    epoch: u32,
    /// The open stream's analyzer, until the driver takes it to its thread.
    feed: Option<Feed>,
}

impl<B: AudioBackend> Supervisor<B> {
    /// A stopped session over `backend`, which must be closed.
    pub fn new(backend: B) -> Self {
        Self {
            backend,
            desired: Desired::default(),
            microphone: MicrophoneAccess::Unknown,
            live: None,
            state: SessionState::Stopped,
            retry: Retry::default(),
            rebuilds: 0,
            fault: None,
            input_fault: None,
            last_error: None,
            commands_dropped: 0,
            resend: false,
            output_xruns_seen: 0,
            epoch: 0,
            feed: None,
        }
    }

    /// The backend, for a test that has to pump `OfflineBackend` by hand.
    pub fn backend_mut(&mut self) -> &mut B {
        &mut self.backend
    }

    /// Run the stream, with the microphone if `input`.
    ///
    /// Asking for the microphone again clears an earlier input fault, so this is also how the UI
    /// retries it, for example after the permission is granted. On a running session a change of
    /// `input` takes effect on the next [`tick`](Self::tick).
    pub fn start(&mut self, input: bool, now_ns: u64) {
        self.desired.input = input;
        self.input_fault = None;
        if matches!(self.state, SessionState::Stopped | SessionState::Failed) {
            self.fault = None;
            self.retry = Retry::default();
            self.open_or_retry(now_ns, false);
        }
    }

    /// Record the microphone permission. A running session follows it on the next
    /// [`tick`](Self::tick), with a brief reopen of the stream: denying it releases the
    /// microphone, and a new grant retries a microphone that failed, since under an unknown
    /// permission the likeliest cause was the permission. Repeating a grant is not a new fact, so
    /// it retries nothing.
    ///
    /// While the permission is denied and the microphone wanted, the input fault is
    /// [`Fault::PermissionDenied`]. It is derived, not stored, so no order of calls can lose it.
    pub fn set_microphone_access(&mut self, access: MicrophoneAccess) {
        let newly_granted =
            access == MicrophoneAccess::Granted && self.microphone != MicrophoneAccess::Granted;
        self.microphone = access;
        if newly_granted {
            self.input_fault = None;
        }
    }

    /// Close the stream and forget about recovering it.
    pub fn stop(&mut self) {
        self.close_stream();
        self.state = SessionState::Stopped;
        self.retry = Retry::default();
        self.fault = None;
        self.input_fault = None;
    }

    /// Play a test tone, now and after every rebuild.
    pub fn start_tone(&mut self, frequency_hz: f32, amplitude: f32) {
        self.desired.tone = Some((frequency_hz, amplitude));
        self.send(Command::StartTone {
            frequency_hz,
            amplitude,
        });
    }

    /// Stop the test tone.
    pub fn stop_tone(&mut self) {
        self.desired.tone = None;
        self.send(Command::StopTone);
    }

    /// Change the tuner's settings, now and after every rebuild.
    pub fn set_tuner(&mut self, settings: TunerSettings) {
        self.desired.tuner = settings;
        if let Some(live) = &mut self.live {
            live.engine.set_tuner(settings);
        }
    }

    /// The analyzer of a stream opened with the microphone since the last call, for whoever has a
    /// thread to run it on.
    pub(crate) fn take_feed(&mut self) -> Option<Feed> {
        self.feed.take()
    }

    /// Whether the open stream has the microphone, so whether there may be readings.
    pub(crate) fn listening(&self) -> bool {
        self.live.as_ref().is_some_and(|live| live.input)
    }

    /// The tuner's newest reading, if it has moved on since the last one handed out. `None` without a
    /// stream: readings are read through it, so none can follow a [`stop`](Self::stop).
    pub fn new_reading(&mut self) -> Option<TunerReading> {
        let live = self.live.as_mut()?;
        let reading = live.engine.reading()?;
        if reading.end == live.read_until {
            return None;
        }
        live.read_until = reading.end;
        Some(TunerReading {
            epoch: self.epoch,
            reading,
            clock: live.engine.snapshot().clock,
        })
    }

    /// Check the stream, and rebuild it if it broke, if a retry is due, or if it no longer
    /// matches what was asked for. `now_ns` is monotonic; its epoch does not matter.
    pub fn tick(&mut self, now_ns: u64) {
        match self.state {
            SessionState::Running => {
                let Some(live) = &self.live else {
                    return;
                };
                if live.handle.disconnected() {
                    self.close_stream();
                    self.state = SessionState::Recovering;
                    self.retry = Retry {
                        attempt: 0,
                        next_at_ns: now_ns.saturating_add(FIRST_RETRY_NS),
                        since_ns: now_ns,
                        after_disconnect: true,
                    };
                } else if live.input != self.wants_input() {
                    self.close_stream();
                    self.open_or_retry(now_ns, false);
                } else {
                    if self.resend {
                        self.resend_desired();
                    }
                    self.grow_buffer_on_underrun();
                }
            }
            SessionState::Recovering if now_ns >= self.retry.next_at_ns => {
                let after_disconnect = self.retry.after_disconnect;
                self.open_or_retry(now_ns, after_disconnect);
            }
            SessionState::Recovering | SessionState::Stopped | SessionState::Failed => {}
        }
    }

    /// The session as it stands. Reads only counters and the engine's latest snapshot.
    pub fn snapshot(&mut self) -> SessionSnapshot {
        let (engine, handle, input_active) = match &mut self.live {
            Some(live) => (live.engine.snapshot(), Some(&live.handle), live.input),
            None => (EngineSnapshot::default(), None, false),
        };
        SessionSnapshot {
            state: self.state,
            backend: self.backend.name(),
            engine,
            config: self.backend.actual_config(),
            input_active,
            callbacks: handle.map_or(0, StreamHandle::callbacks),
            worst_callback_ns: handle.map_or(0, StreamHandle::worst_callback_ns),
            input_underruns: handle.map_or(0, StreamHandle::input_underruns),
            input_frames_shed: handle.map_or(0, StreamHandle::input_frames_shed),
            report: self.backend.report(),
            rebuilds: self.rebuilds,
            fault: self.fault,
            input_fault: self.reported_input_fault(),
            last_error: self.last_error.clone(),
            commands_dropped: self.commands_dropped,
        }
    }

    /// The output underran since the last tick: grow its buffer by one burst, up to its capacity.
    /// A larger buffer is latency, so it grows only when the device has shown it needs it, and
    /// starts again at two bursts with every new stream (`docs/adr/0025`).
    fn grow_buffer_on_underrun(&mut self) {
        let report = self.backend.report();
        let (Some(xruns), Some(buffer), Some(capacity), Some(burst)) = (
            report.output_xruns,
            report.buffer_frames,
            report.buffer_capacity_frames,
            report.frames_per_burst,
        ) else {
            return;
        };
        if xruns <= self.output_xruns_seen {
            // A count that went down was reset by the platform within the stream: follow it, or
            // growth would stay off until the count climbed past its old mark.
            self.output_xruns_seen = xruns;
            return;
        }
        self.output_xruns_seen = xruns;
        if buffer < capacity {
            // The size granted is in the next report; a refusal leaves the buffer as it was.
            let _ = self
                .backend
                .set_buffer_frames(buffer.saturating_add(burst).min(capacity));
        }
    }

    /// Why the microphone is not running although it is wanted. A denied permission is the reason
    /// whenever it holds, whatever failed before it; it needs no stream to be true, only a session.
    fn reported_input_fault(&self) -> Option<Fault> {
        if self.desired.input
            && self.microphone == MicrophoneAccess::Denied
            && self.state != SessionState::Stopped
        {
            Some(Fault::PermissionDenied)
        } else {
            self.input_fault
        }
    }

    /// The microphone is wanted, may be used, and has not failed since it was last asked for.
    fn wants_input(&self) -> bool {
        self.desired.input
            && self.microphone != MicrophoneAccess::Denied
            && self.input_fault.is_none()
    }

    /// Open a stream; on failure, schedule the next attempt or give up.
    fn open_or_retry(&mut self, now_ns: u64, after_disconnect: bool) {
        let error = match self.open_stream() {
            Ok(()) => {
                if after_disconnect {
                    self.rebuilds = self.rebuilds.saturating_add(1);
                }
                self.state = SessionState::Running;
                self.retry = Retry::default();
                return;
            }
            Err(error) => error,
        };
        let fault = Fault::from(&error);
        self.last_error = Some(error);
        let since_ns = if self.state == SessionState::Recovering {
            self.retry.since_ns
        } else {
            now_ns
        };
        // Only a missing or busy device is worth waiting for. A refused configuration or a bug
        // fails the same way every time.
        if fault != Fault::DeviceUnavailable || now_ns.saturating_sub(since_ns) >= GIVE_UP_NS {
            self.state = SessionState::Failed;
            self.fault = Some(fault);
            return;
        }
        let attempt = if self.state == SessionState::Recovering {
            self.retry.attempt.saturating_add(1)
        } else {
            0
        };
        let delay = FIRST_RETRY_NS
            .saturating_mul(1 << attempt.min(16))
            .min(MAX_RETRY_NS);
        self.state = SessionState::Recovering;
        self.retry = Retry {
            attempt,
            next_at_ns: now_ns.saturating_add(delay),
            since_ns,
            after_disconnect,
        };
    }

    /// Open with the microphone if it is wanted, falling back to output only if the microphone
    /// fails, so the metronome never depends on it (`docs/PLATFORM_AUDIO.md` §2).
    ///
    /// The microphone is blamed only when the output opens without it. If both fail, the device
    /// failed, so the microphone stays wanted and the next attempt asks for it again. A microphone
    /// known to be denied is not asked for at all ([`Self::wants_input`]).
    fn open_stream(&mut self) -> Result<(), AudioError> {
        if !self.wants_input() {
            return self.try_open(false);
        }
        let input_error = match self.try_open(true) {
            Ok(()) => return Ok(()),
            Err(error) => error,
        };
        self.try_open(false)?;
        self.input_fault = Some(Fault::from(&input_error));
        self.last_error = Some(input_error);
        Ok(())
    }

    /// Open at the device's own rate. If that is one the tuner cannot analyse, which is rare, open again
    /// at one it can, resampled: more latency is better than no tuner (`docs/adr/0041`). A device that
    /// refuses that keeps its own rate, with [`EngineSnapshot::analysing`] false.
    fn try_open(&mut self, input: bool) -> Result<(), AudioError> {
        self.open_at(false, input)?;
        let rate = self.backend.actual_config().map(|c| c.sample_rate);
        if !input || rate.is_none_or(|rate| SUPPORTED_RATES.contains(&rate)) {
            return Ok(());
        }
        self.close_stream();
        let Err(refused) = self.open_at(true, input) else {
            return Ok(());
        };
        self.last_error = Some(refused);
        self.open_at(false, input)
    }

    /// Build a fresh engine, replay desired state into it, and hand its processor to the backend.
    fn open_at(&mut self, exact_rate: bool, input: bool) -> Result<(), AudioError> {
        let (mut engine, processor, analyzer) =
            prepare_engine(input.then_some(self.desired.tuner))?;
        for command in desired_commands(self.desired) {
            engine.send(command).map_err(engine_error)?;
        }
        let config = StreamConfig {
            sample_rate: PREFERRED_SAMPLE_RATE,
            exact_rate,
            max_block_frames: MAX_BLOCK_FRAMES,
            input_channels: if input { INPUT_CHANNELS } else { 0 },
            output_channels: OUTPUT_CHANNELS,
        };
        let handle = self.backend.open(config, Box::new(processor))?;
        self.live = Some(Live {
            engine,
            handle,
            input,
            read_until: 0,
        });
        self.epoch = self.epoch.saturating_add(1);
        self.feed = analyzer.map(|analyzer| Feed {
            analyzer,
            burst: self.burst(),
        });
        // The new engine was given the whole desired state, so nothing is owed to it. The new
        // stream counts underruns from zero.
        self.resend = false;
        self.output_xruns_seen = 0;
        Ok(())
    }

    /// How long the open stream takes to play one burst; zero if the backend does not say.
    fn burst(&self) -> Duration {
        let rate = self.backend.actual_config().map(|c| c.sample_rate);
        match (self.backend.report().frames_per_burst, rate) {
            (Some(frames), Some(rate)) if rate > 0 => Duration::from_secs(u64::from(frames)) / rate,
            _ => Duration::ZERO,
        }
    }

    fn close_stream(&mut self) {
        self.live = None;
        self.feed = None;
        // Closing is idempotent, and the stream is closed whatever it returns.
        if let Err(error) = self.backend.close() {
            self.last_error = Some(error);
        }
    }

    fn send(&mut self, command: Command) {
        if let Some(live) = &mut self.live
            && live.engine.send(command).is_err()
        {
            self.commands_dropped = self.commands_dropped.saturating_add(1);
            self.resend = true;
        }
    }

    /// A command was dropped on a full queue. Every command sets state rather than changing it, so
    /// sending the whole desired state again restores whatever was lost; until the queue has room,
    /// keep trying on every tick.
    fn resend_desired(&mut self) {
        let Some(live) = &mut self.live else {
            return;
        };
        self.resend = desired_commands(self.desired)
            .into_iter()
            .any(|command| live.engine.send(command).is_err());
    }
}

/// An engine for one stream: with `tuner`, one that listens, and the analyzer that goes with it.
fn prepare_engine(
    tuner: Option<TunerSettings>,
) -> Result<(Engine, Processor, Option<Analyzer>), AudioError> {
    match tuner {
        Some(settings) => Engine::prepare_tuner(MAX_BLOCK_FRAMES, PREFERRED_SAMPLE_RATE, settings)
            .map(|(engine, processor, analyzer)| (engine, processor, Some(analyzer))),
        None => Engine::prepare(MAX_BLOCK_FRAMES, PREFERRED_SAMPLE_RATE)
            .map(|(engine, processor)| (engine, processor, None)),
    }
    .map_err(engine_error)
}

/// The commands that put a fresh engine into the desired state. Every new kind of desired state
/// adds its command here, or reaches [`prepare_engine`] as the tuner's settings do, and a replay
/// test (`docs/adr/0022`).
fn desired_commands(desired: Desired) -> [Command; 1] {
    [match desired.tone {
        Some((frequency_hz, amplitude)) => Command::StartTone {
            frequency_hz,
            amplitude,
        },
        None => Command::StopTone,
    }]
}

/// An engine that refuses the session's own constants is a bug here, not a device problem.
fn engine_error(error: EngineError) -> AudioError {
    match error {
        EngineError::InvalidConfig(field) => AudioError::InvalidConfig(field),
        EngineError::QueueFull => AudioError::InvalidConfig("a fresh command queue was full"),
    }
}

#[cfg(test)]
mod tests;
