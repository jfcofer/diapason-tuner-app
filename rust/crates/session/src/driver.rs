//! The thread that drives a [`Supervisor`] in real time.

use std::sync::mpsc::{self, RecvTimeoutError};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use diapason_audio_io::AudioBackend;
use diapason_engine::SNAPSHOT_SECONDS;
use thiserror::Error;

use crate::analysis::AnalysisThread;
use crate::{MicrophoneAccess, SessionSnapshot, Supervisor, TunerReading, TunerSettings};

/// How often the supervisor checks the stream and the subscriber gets a snapshot: ~30 Hz, the
/// rate the UI is designed around (`docs/ARCHITECTURE.md` §4). The throttle lives here, in Rust.
const SNAPSHOT_INTERVAL: Duration = Duration::from_millis(33);

/// How often the tuner's subscriber gets a reading while the microphone is open: 60 Hz, a line of the
/// latency ledger (`docs/adr/0028`).
fn reading_interval() -> Duration {
    Duration::from_secs_f64(SNAPSHOT_SECONDS)
}

/// Receives every `T` on the session thread. Returns `false` to unsubscribe, for example when the
/// Dart stream it feeds has been cancelled.
type Subscriber<T> = Box<dyn FnMut(&T) -> bool + Send>;

/// Hand `value` to the subscriber, if there is one, and forget it once it declines.
fn deliver<T>(subscriber: &mut Option<Subscriber<T>>, value: &T) {
    if let Some(receive) = subscriber
        && !receive(value)
    {
        *subscriber = None;
    }
}

/// When each kind of work is next due, on the driver's clock. Apart from it, so that tests need none.
struct Cadence {
    snapshot_at: Duration,
    reading_at: Duration,
}

impl Cadence {
    /// Everything is due at zero.
    fn new() -> Self {
        Self {
            snapshot_at: Duration::ZERO,
            reading_at: Duration::ZERO,
        }
    }

    /// How long nothing is due, at `now`. Readings count only while `listening`.
    fn wait(&self, now: Duration, listening: bool) -> Duration {
        let next = if listening {
            self.snapshot_at.min(self.reading_at)
        } else {
            self.snapshot_at
        };
        next.saturating_sub(now)
    }

    fn snapshot_due(&mut self, now: Duration) -> bool {
        due(&mut self.snapshot_at, now, SNAPSHOT_INTERVAL)
    }

    fn reading_due(&mut self, now: Duration) -> bool {
        due(&mut self.reading_at, now, reading_interval())
    }
}

/// Whether `at` has come by `now`, moving it on by `every` if so. It keeps to its grid, or every late
/// wake would slow the rate; but a whole period missed is dropped, not caught up in a burst.
fn due(at: &mut Duration, now: Duration, every: Duration) -> bool {
    if now < *at {
        return false;
    }
    *at += every;
    if *at <= now {
        *at = now + every;
    }
    true
}

enum Control {
    Start { input: bool },
    Stop,
    SetMicrophoneAccess(MicrophoneAccess),
    StartTone { frequency_hz: f32, amplitude: f32 },
    StopTone,
    SetTuner(TunerSettings),
    Subscribe(Subscriber<SessionSnapshot>),
    SubscribeReadings(Subscriber<TunerReading>),
    Shutdown,
}

/// Why a [`Session`] could not do what it was asked.
#[derive(Debug, Error, Clone, Copy, PartialEq, Eq)]
pub enum SessionError {
    /// The operating system would not start the session's threads.
    #[error("could not start the audio session's threads")]
    Spawn,
    /// The session thread has exited, so nothing can reach the stream.
    #[error("the audio session has shut down")]
    Gone,
}

/// A running audio session: a [`Supervisor`] on its own thread (`docs/adr/0022`), and the tuner's
/// analysis on another (`docs/adr/0041`).
///
/// Every method returns at once. The session thread applies the request, ticks the supervisor about
/// every 33 ms, and publishes a snapshot to its subscriber at the same rate. While the microphone is
/// open it also publishes the tuner's readings, every 16.7 ms.
///
/// Dropping the session stops the stream and joins the thread, so the drop blocks for as long as
/// the platform takes to stop: up to half a second on Android. Drop it only where that wait is
/// acceptable; the app holds one for its whole life.
pub struct Session {
    control: mpsc::Sender<Control>,
    thread: Option<JoinHandle<()>>,
}

impl Session {
    /// Start a session thread over `backend`, which must be closed. The stream does not open until
    /// [`start`](Self::start).
    ///
    /// # Errors
    /// [`SessionError::Spawn`] if a thread cannot be created.
    pub fn spawn<B: AudioBackend + Send + 'static>(backend: B) -> Result<Self, SessionError> {
        let (control, requests) = mpsc::channel();
        let analysis = AnalysisThread::spawn().map_err(|_| SessionError::Spawn)?;
        let thread = thread::Builder::new()
            .name("diapason-session".to_owned())
            .spawn(move || run(Supervisor::new(backend), &analysis, &requests))
            .map_err(|_| SessionError::Spawn)?;
        Ok(Self {
            control,
            thread: Some(thread),
        })
    }

    /// Run the stream, with the microphone if `input`. Asking for the microphone again retries it
    /// after an input fault.
    ///
    /// # Errors
    /// [`SessionError::Gone`] if the session thread has exited.
    pub fn start(&self, input: bool) -> Result<(), SessionError> {
        self.send(Control::Start { input })
    }

    /// Close the stream.
    ///
    /// # Errors
    /// [`SessionError::Gone`] if the session thread has exited.
    pub fn stop(&self) -> Result<(), SessionError> {
        self.send(Control::Stop)
    }

    /// Record the microphone permission; a running stream follows it on the next tick.
    ///
    /// # Errors
    /// [`SessionError::Gone`] if the session thread has exited.
    pub fn set_microphone_access(&self, access: MicrophoneAccess) -> Result<(), SessionError> {
        self.send(Control::SetMicrophoneAccess(access))
    }

    /// Play a test tone, kept across rebuilds until stopped.
    ///
    /// # Errors
    /// [`SessionError::Gone`] if the session thread has exited.
    pub fn start_tone(&self, frequency_hz: f32, amplitude: f32) -> Result<(), SessionError> {
        self.send(Control::StartTone {
            frequency_hz,
            amplitude,
        })
    }

    /// Stop the test tone.
    ///
    /// # Errors
    /// [`SessionError::Gone`] if the session thread has exited.
    pub fn stop_tone(&self) -> Result<(), SessionError> {
        self.send(Control::StopTone)
    }

    /// Change what the tuner listens for, kept across rebuilds.
    ///
    /// # Errors
    /// [`SessionError::Gone`] if the session thread has exited.
    pub fn set_tuner(&self, settings: TunerSettings) -> Result<(), SessionError> {
        self.send(Control::SetTuner(settings))
    }

    /// Deliver snapshots to `subscriber`, replacing any earlier one. It runs on the session thread,
    /// so it must return quickly.
    ///
    /// # Errors
    /// [`SessionError::Gone`] if the session thread has exited.
    pub fn subscribe(
        &self,
        subscriber: impl FnMut(&SessionSnapshot) -> bool + Send + 'static,
    ) -> Result<(), SessionError> {
        self.send(Control::Subscribe(Box::new(subscriber)))
    }

    /// Deliver the tuner's readings to `subscriber`, replacing any earlier one: while the microphone is
    /// open, every 16.7 ms unless nothing new was heard, and none once it is closed. It runs on the
    /// session thread, so it must return quickly.
    ///
    /// # Errors
    /// [`SessionError::Gone`] if the session thread has exited.
    pub fn subscribe_readings(
        &self,
        subscriber: impl FnMut(&TunerReading) -> bool + Send + 'static,
    ) -> Result<(), SessionError> {
        self.send(Control::SubscribeReadings(Box::new(subscriber)))
    }

    fn send(&self, request: Control) -> Result<(), SessionError> {
        self.control.send(request).map_err(|_| SessionError::Gone)
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        // If the thread has already gone, there is nothing to tell it.
        if self.control.send(Control::Shutdown).is_ok()
            && let Some(thread) = self.thread.take()
        {
            // A panicked thread already aborted in release (docs/adr/0021); in a debug build
            // there is nothing more to do with the panic than not propagate it from a destructor.
            let _ = thread.join();
        }
    }
}

fn run<B: AudioBackend>(
    mut supervisor: Supervisor<B>,
    analysis: &AnalysisThread,
    requests: &mpsc::Receiver<Control>,
) {
    let started = Instant::now();
    let now_ns = || u64::try_from(started.elapsed().as_nanos()).unwrap_or(u64::MAX);
    let mut snapshots: Option<Subscriber<SessionSnapshot>> = None;
    let mut readings: Option<Subscriber<TunerReading>> = None;
    let mut cadence = Cadence::new();

    loop {
        let wait = cadence.wait(started.elapsed(), supervisor.listening());
        match requests.recv_timeout(wait) {
            Ok(Control::Shutdown) | Err(RecvTimeoutError::Disconnected) => break,
            Ok(Control::Start { input }) => supervisor.start(input, now_ns()),
            Ok(Control::Stop) => supervisor.stop(),
            Ok(Control::SetMicrophoneAccess(access)) => supervisor.set_microphone_access(access),
            Ok(Control::StartTone {
                frequency_hz,
                amplitude,
            }) => supervisor.start_tone(frequency_hz, amplitude),
            Ok(Control::StopTone) => supervisor.stop_tone(),
            Ok(Control::SetTuner(settings)) => supervisor.set_tuner(settings),
            Ok(Control::Subscribe(new)) => snapshots = Some(new),
            Ok(Control::SubscribeReadings(new)) => readings = Some(new),
            Err(RecvTimeoutError::Timeout) => {}
        }

        if cadence.snapshot_due(started.elapsed()) {
            supervisor.tick(now_ns());
            if snapshots.is_some() {
                deliver(&mut snapshots, &supervisor.snapshot());
            }
        }
        // A request or a tick may have opened a stream, and its ring is already filling.
        if let Some(analyzer) = supervisor.take_analyzer() {
            analysis.listen(analyzer);
        }
        if supervisor.listening()
            && cadence.reading_due(started.elapsed())
            && readings.is_some()
            && let Some(reading) = supervisor.new_reading()
        {
            deliver(&mut readings, &reading);
        }
    }
    supervisor.stop();
}

#[cfg(test)]
mod tests {
    use std::f32::consts::TAU;
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool, Ordering};

    use diapason_audio_io::{
        AudioCallback, AudioError, BlockPattern, OfflineBackend, StreamConfig, StreamHandle,
        StreamTimestamp,
    };

    use super::*;
    use crate::SessionState;

    /// Long enough for any machine to schedule the thread; a deadline, not a measurement.
    const DEADLINE: Duration = Duration::from_secs(10);

    #[test]
    fn a_session_publishes_its_state_and_stops_cleanly_when_dropped() {
        let session = Session::spawn(OfflineBackend::new(BlockPattern::Fixed(256))).expect("spawn");
        let (sender, snapshots) = mpsc::channel();
        session
            .subscribe(move |snapshot| sender.send(snapshot.clone()).is_ok())
            .expect("subscribe");
        session.start(true).expect("start");

        let running = loop {
            let snapshot = snapshots.recv_timeout(DEADLINE).expect("a snapshot");
            if snapshot.state == SessionState::Running {
                break snapshot;
            }
        };
        assert!(running.input_active);
        assert_eq!(running.backend, "offline");
        // Dropping stops the stream and joins the thread; a hang here is the failure.
        drop(session);
    }

    /// The denied half of `verifyEngineContract` (`audio_engine`), in its exact order, on the
    /// real driver thread: the order that the device run would otherwise be first to try.
    #[test]
    fn the_engine_contracts_denied_order_reports_the_permission() {
        let session = Session::spawn(OfflineBackend::new(BlockPattern::Fixed(256))).expect("spawn");
        let (sender, snapshots) = mpsc::channel();
        session
            .subscribe(move |snapshot| sender.send(snapshot.clone()).is_ok())
            .expect("subscribe");
        // Snapshots keep coming, so the deadline bounds the whole wait, not each receive.
        let until = |holds: &dyn Fn(&SessionSnapshot) -> bool| {
            let started = Instant::now();
            loop {
                assert!(
                    started.elapsed() < DEADLINE,
                    "the snapshot awaited never came"
                );
                let snapshot = snapshots.recv_timeout(DEADLINE).expect("a snapshot");
                if holds(&snapshot) {
                    break snapshot;
                }
            }
        };

        session.start(false).expect("start");
        until(&|s| s.state == SessionState::Running);
        session
            .set_microphone_access(MicrophoneAccess::Denied)
            .expect("set access");
        session.start(true).expect("start with the microphone");
        let refused = until(&|s| s.input_fault.is_some());

        assert_eq!(refused.state, SessionState::Running);
        assert!(!refused.input_active);
        assert_eq!(refused.input_fault, Some(crate::Fault::PermissionDenied));
    }

    #[test]
    fn a_subscriber_that_returns_false_is_dropped() {
        let session = Session::spawn(OfflineBackend::new(BlockPattern::Fixed(256))).expect("spawn");
        let (sender, snapshots) = mpsc::channel();
        session
            .subscribe(move |_| {
                let _ = sender.send(());
                false
            })
            .expect("subscribe");
        snapshots.recv_timeout(DEADLINE).expect("one snapshot");
        assert_eq!(
            snapshots.recv_timeout(DEADLINE),
            Err(mpsc::RecvTimeoutError::Disconnected),
            "the subscriber was dropped after declining"
        );
    }

    #[test]
    fn readings_come_at_sixty_hertz_without_moving_the_snapshots() {
        let mut cadence = Cadence::new();
        let (mut snapshots, mut readings) = (Vec::new(), Vec::new());
        // Three seconds, each wake 300 µs after it was asked for, as a real one is.
        let mut now = Duration::ZERO;
        while now < Duration::from_secs(3) {
            if cadence.snapshot_due(now) {
                snapshots.push(now);
            }
            if cadence.reading_due(now) {
                readings.push(now);
            }
            now += cadence.wait(now, true) + Duration::from_micros(300);
        }
        assert_eq!(snapshots.len(), 91, "every 33 ms, as without readings");
        assert_eq!(readings.len(), 180);
    }

    #[test]
    fn a_missed_period_is_dropped_and_readings_wait_for_a_microphone() {
        let ms = Duration::from_millis;
        let mut cadence = Cadence::new();
        assert!(cadence.snapshot_due(ms(0)) && cadence.reading_due(ms(0)));
        assert_eq!(cadence.wait(ms(1), false), ms(32));
        assert_eq!(
            cadence.wait(ms(1), true),
            reading_interval().saturating_sub(ms(1))
        );
        // Half a second late, as a stop on Android can be: one of each, not fifteen.
        assert!(cadence.snapshot_due(ms(500)) && cadence.reading_due(ms(500)));
        assert!(!cadence.snapshot_due(ms(501)) && !cadence.reading_due(ms(501)));
        assert_eq!(cadence.wait(ms(500), false), ms(33));
    }

    /// `OfflineBackend` with a player: a thread that renders an A2 for as long as the stream is open.
    struct Playing(Option<(Arc<AtomicBool>, JoinHandle<()>)>);

    impl AudioBackend for Playing {
        fn name(&self) -> &'static str {
            "playing"
        }

        fn open(
            &mut self,
            config: StreamConfig,
            callback: Box<dyn AudioCallback>,
        ) -> diapason_audio_io::Result<StreamHandle> {
            let mut offline = OfflineBackend::new(BlockPattern::Fixed(480));
            let handle = offline.open(config, callback)?;
            let open = Arc::new(AtomicBool::new(true));
            let playing = Arc::clone(&open);
            let player = thread::spawn(move || {
                let mut frame = 0_u16;
                while playing.load(Ordering::Relaxed) {
                    let mut input = vec![0.0; 480 * config.input_channels];
                    for sample in &mut input {
                        // 110 Hz turns a whole number of times in 4800 frames.
                        frame = (frame + 1) % 4_800;
                        *sample = 0.3 * (TAU * 110.0 * f32::from(frame) / 48_000.0).sin();
                    }
                    let mut output = vec![0.0; 480 * config.output_channels];
                    offline.render(&input, &mut output).expect("render");
                    thread::sleep(Duration::from_millis(2));
                }
            });
            self.0 = Some((open, player));
            Ok(handle)
        }

        fn actual_config(&self) -> Option<StreamConfig> {
            None
        }

        fn timestamp(&self) -> Option<StreamTimestamp> {
            None
        }

        fn close(&mut self) -> Result<(), AudioError> {
            if let Some((open, player)) = self.0.take() {
                open.store(false, Ordering::Relaxed);
                player.join().expect("the player");
            }
            Ok(())
        }
    }

    enum Event {
        Snapshot(SessionState),
        Reading(TunerReading),
    }

    #[test]
    fn a_note_reaches_the_subscriber_and_nothing_follows_a_stop() {
        let session = Session::spawn(Playing(None)).expect("spawn");
        let (sender, events) = mpsc::channel();
        let snapshots = sender.clone();
        session
            .subscribe(move |s| snapshots.send(Event::Snapshot(s.state)).is_ok())
            .expect("subscribe");
        session
            .subscribe_readings(move |r| sender.send(Event::Reading(*r)).is_ok())
            .expect("subscribe to readings");

        let mut epochs = Vec::new();
        for _ in 0..2 {
            session.start(true).expect("start");
            let started = Instant::now();
            let mut last: Option<TunerReading> = None;
            loop {
                assert!(started.elapsed() < DEADLINE, "the note never locked");
                let Event::Reading(new) = events.recv_timeout(DEADLINE).expect("an event") else {
                    continue;
                };
                if let Some(last) = last {
                    assert_eq!(new.epoch, last.epoch);
                    assert!(new.reading.end > last.reading.end, "nothing new was sent");
                }
                last = Some(new);
                if new.reading.locked {
                    let shown = new.reading.display.expect("a needle");
                    assert!((shown / 110.0 - 1.0).abs() < 1e-3, "{shown} Hz");
                    epochs.push(new.epoch);
                    break;
                }
            }

            session.stop().expect("stop");
            // Both kinds come from one thread, in order: past the first stopped snapshot, only those.
            let mut stopped = 0;
            while stopped < 5 {
                match events.recv_timeout(DEADLINE).expect("an event") {
                    Event::Snapshot(SessionState::Stopped) => stopped += 1,
                    Event::Snapshot(_) => assert_eq!(stopped, 0),
                    Event::Reading(late) => assert_eq!(stopped, 0, "{late:?} after the stop"),
                }
            }
        }
        assert_eq!(epochs, [1, 2]);
    }
}
