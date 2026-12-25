//! The thread that runs the tuner's [`Analyzer`] (`docs/adr/0041`) and posts what it hears
//! (`docs/adr/0043`).

use std::io;
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use diapason_engine::{Analyzer, READING_SECONDS, Reading, WAKE_SECONDS};

use crate::driver::{Subscriber, deliver};

/// How long the thread waits between two looks at the ring: a line of the latency ledger
/// (`docs/AUDIO_ENGINE.md` §1).
///
/// It has to look, because the callback may wake nothing (`AGENTS.md` §6), and it looks all the time,
/// because nothing says when the next block is due: the Redmi cuts each burst in two, at a point that
/// moves (`docs/adr/0041`).
fn look() -> Duration {
    Duration::from_secs_f64(WAKE_SECONDS)
}

/// The least time between two readings posted: another line of the ledger.
fn reading_interval() -> Duration {
    Duration::from_secs_f64(READING_SECONDS)
}

/// What the tuner heard, and which stream it heard it on.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TunerReading {
    /// Rises with every stream opened. The stream clock and the phase integrals start again with it, so
    /// nothing in [`Self::reading`] compares with a reading of another epoch.
    pub epoch: u32,
    /// What it heard.
    pub reading: Reading,
}

/// Which readings go out, and to whom. The session thread says which stream is open; the analysis
/// thread posts, and only what that stream heard gets through.
///
/// Both hold the lock while they do, so once [`Outlet::follow`] returns nothing of another stream is
/// on its way. The audio thread never comes near it.
#[derive(Clone, Default)]
struct Outlet(Arc<Mutex<Open>>);

#[derive(Default)]
struct Open {
    subscriber: Option<Subscriber<TunerReading>>,
    /// The open stream's epoch, while it has the microphone.
    epoch: Option<u32>,
}

impl Outlet {
    /// A subscriber that panicked aborted a release build (`docs/adr/0021`), and left nothing here
    /// half done in any other.
    fn open(&self) -> MutexGuard<'_, Open> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn follow(&self, epoch: Option<u32>) {
        self.open().epoch = epoch;
    }

    fn post(&self, epoch: u32, reading: Reading) {
        let mut open = self.open();
        if open.epoch == Some(epoch) {
            deliver(&mut open.subscriber, &TunerReading { epoch, reading });
        }
    }
}

/// When one stream's readings go out: at once, unless one has just gone, and then the newest there is
/// by the time [`reading_interval`] has passed. Apart from the clock, so that tests need none.
#[derive(Default)]
struct Pace {
    next: Duration,
    waiting: Option<Reading>,
    /// [`Reading::end`] of the last one that went: only what is newer follows it.
    posted_until: u64,
}

impl Pace {
    fn offer(&mut self, reading: Reading) {
        if reading.end > self.posted_until {
            self.waiting = Some(reading);
        }
    }

    /// The reading to post at `now`, if one may go.
    fn take(&mut self, now: Duration) -> Option<Reading> {
        if now < self.next {
            return None;
        }
        let reading = self.waiting.take()?;
        self.next = now + reading_interval();
        self.posted_until = reading.end;
        Some(reading)
    }

    /// How long to sleep at `now`: a look, or less if a reading may go before that.
    fn sleep(&self, now: Duration) -> Duration {
        if self.waiting.is_some() {
            look().min(self.next.saturating_sub(now))
        } else {
            look()
        }
    }
}

/// The analysis thread, for the session's whole life. It sleeps while no stream has a microphone.
/// Dropping it ends the thread and waits for it, which takes at most one look.
pub(crate) struct AnalysisThread {
    /// `None` only while dropping: closing the channel is what ends the thread.
    analyzers: Option<mpsc::Sender<(u32, Analyzer)>>,
    outlet: Outlet,
    thread: Option<JoinHandle<()>>,
}

impl AnalysisThread {
    /// # Errors
    /// If the operating system would not start a thread.
    pub(crate) fn spawn() -> io::Result<Self> {
        let (analyzers, incoming) = mpsc::channel();
        let outlet = Outlet::default();
        let posts = outlet.clone();
        let thread = thread::Builder::new()
            .name("dia-analysis".to_owned())
            .spawn(move || run(&incoming, &posts))?;
        Ok(Self {
            analyzers: Some(analyzers),
            outlet,
            thread: Some(thread),
        })
    }

    /// Post to `subscriber` from now on, in place of any earlier one.
    pub(crate) fn subscribe(&self, subscriber: Subscriber<TunerReading>) {
        self.outlet.open().subscriber = Some(subscriber);
    }

    /// Post only what the stream of `epoch` hears, or nothing. Once this returns, nothing else is on its
    /// way.
    pub(crate) fn follow(&self, epoch: Option<u32>) {
        self.outlet.follow(epoch);
    }

    /// Run `analyzer`, of the stream of `epoch`, from now on, in place of whatever came before it.
    pub(crate) fn listen(&self, epoch: u32, analyzer: Analyzer) {
        if let Some(analyzers) = &self.analyzers {
            // It fails only if the thread is gone, and then there is nobody to analyse anything.
            let _ = analyzers.send((epoch, analyzer));
        }
    }
}

impl Drop for AnalysisThread {
    fn drop(&mut self) {
        self.analyzers = None;
        if let Some(thread) = self.thread.take() {
            // As in `Session::drop`: nothing useful can be done with a debug build's panic here.
            let _ = thread.join();
        }
    }
}

fn run(analyzers: &mpsc::Receiver<(u32, Analyzer)>, outlet: &Outlet) {
    let started = Instant::now();
    while let Ok((mut epoch, mut analyzer)) = analyzers.recv() {
        let mut pace = Pace::default();
        // Until its stream closes. Then wait for the next one without looking.
        loop {
            let new = analyzer.pump();
            let idle = new.is_none();
            if let Some(reading) = new {
                pace.offer(reading);
            }
            if let Some(reading) = pace.take(started.elapsed()) {
                outlet.post(epoch, reading);
            }
            if idle && analyzer.is_abandoned() {
                break;
            }
            match analyzers.recv_timeout(pace.sleep(started.elapsed())) {
                Ok(next) => {
                    (epoch, analyzer) = next;
                    pace = Pace::default();
                }
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::f32::consts::TAU;

    use diapason_audio_io::{AudioBackend, BlockPattern, OfflineBackend, StreamConfig};
    use diapason_engine::{Engine, TunerSettings};

    use super::*;

    /// Long enough for any machine to schedule the thread; a deadline, not a measurement.
    const DEADLINE: Duration = Duration::from_secs(10);
    const BURST: usize = 960;

    fn stream() -> (Engine, OfflineBackend, Analyzer) {
        let (engine, processor, analyzer) =
            Engine::prepare_tuner(BURST, 48_000, TunerSettings::default()).expect("prepare");
        let mut backend = OfflineBackend::new(BlockPattern::Fixed(BURST));
        let config = StreamConfig {
            sample_rate: 48_000,
            exact_rate: false,
            max_block_frames: BURST,
            input_channels: 1,
            output_channels: 1,
        };
        backend.open(config, Box::new(processor)).expect("open");
        (engine, backend, analyzer)
    }

    /// A reading of silence that ends at `end`.
    fn reading(end: usize) -> Reading {
        let (_engine, mut backend, mut analyzer) = stream();
        for _ in 0..end / BURST {
            let mut output = [0.0; BURST];
            backend.render(&[0.0; BURST], &mut output).expect("render");
        }
        analyzer.pump().expect("a reading")
    }

    fn subscribed(outlet: &Outlet) -> mpsc::Receiver<TunerReading> {
        let (sender, readings) = mpsc::channel();
        outlet.open().subscriber = Some(Box::new(move |r| sender.send(*r).is_ok()));
        readings
    }

    #[test]
    fn a_reading_goes_at_once_unless_one_has_just_gone_and_then_the_newest_does() {
        let us = Duration::from_micros;
        let (first, second, third) = (reading(960), reading(1_920), reading(2_880));
        let mut pace = Pace::default();
        assert_eq!(pace.sleep(us(0)), look());
        assert_eq!(pace.take(us(0)), None, "nothing was heard yet");

        pace.offer(first);
        assert_eq!(pace.take(us(5_000)), Some(first), "no wait");
        pace.offer(second);
        assert_eq!(pace.take(us(5_001)), None);
        pace.offer(third);
        assert_eq!(
            pace.sleep(us(13_000)),
            (us(5_000) + reading_interval()).saturating_sub(us(13_000))
        );
        assert_eq!(pace.take(us(5_000) + reading_interval()), Some(third));

        pace.offer(third);
        assert_eq!(pace.take(us(900_000)), None, "the clock has not moved");
    }

    #[test]
    fn no_more_than_a_hundred_and_twenty_a_second_go_however_often_blocks_come() {
        let newest = reading(960);
        let mut pace = Pace::default();
        let (mut now, mut gone) = (Duration::ZERO, 0);
        while now < Duration::from_secs(1) {
            pace.offer(Reading {
                end: u64::try_from(now.as_micros()).expect("small") + 1,
                ..newest
            });
            gone += u32::from(pace.take(now).is_some());
            now += Duration::from_micros(500);
        }
        assert!((110..=120).contains(&gone), "{gone}");
    }

    #[test]
    fn only_the_open_streams_readings_get_through() {
        let outlet = Outlet::default();
        let readings = subscribed(&outlet);
        let reading = reading(960);
        outlet.post(1, reading);
        outlet.follow(Some(2));
        outlet.post(1, reading);
        assert_eq!(readings.try_recv(), Err(mpsc::TryRecvError::Empty));
        outlet.post(2, reading);
        assert_eq!(readings.try_recv(), Ok(TunerReading { epoch: 2, reading }));
        outlet.follow(None);
        outlet.post(2, reading);
        assert_eq!(readings.try_recv(), Err(mpsc::TryRecvError::Empty));
    }

    #[test]
    fn it_reads_one_stream_after_another() {
        let thread = AnalysisThread::spawn().expect("spawn");
        let readings = subscribed(&thread.outlet);
        for (epoch, hz) in [(1, 110.0_f32), (2, 196.0)] {
            let (mut engine, mut backend, analyzer) = stream();
            thread.follow(Some(epoch));
            thread.listen(epoch, analyzer);
            let mut frame = 0_u16;
            let mut newest = None;
            // Half a second of sound, each burst waiting until the last was read: no wall clock in it.
            for burst in 1..=25_u64 {
                let input: Vec<f32> = (0..BURST)
                    .map(|_| {
                        frame += 1;
                        0.3 * (TAU * hz * f32::from(frame) / 48_000.0).sin()
                    })
                    .collect();
                backend.render(&input, &mut [0.0; BURST]).expect("render");
                // The newest reading ends within a Low hop, 240 samples, of the newest sample.
                while burst > 8 && newest.map_or(0, |r: Reading| r.end) + 240 < burst * 960 {
                    let new = readings.recv_timeout(DEADLINE).expect("a reading");
                    assert_eq!(new.epoch, epoch);
                    newest = Some(new.reading);
                }
            }
            let shown = newest.and_then(|r| r.display).expect("a needle");
            assert!((shown / f64::from(hz) - 1.0).abs() < 1e-3, "{shown} Hz");
            assert_eq!(engine.snapshot().blocks_dropped, 0);
        }
        // Dropping it joins the thread; a hang here is the failure.
        drop(thread);
    }
}
