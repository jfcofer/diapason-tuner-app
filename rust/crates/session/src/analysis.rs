//! The thread that runs the tuner's [`Analyzer`] (`docs/adr/0041`).

use std::io;
use std::sync::mpsc::{self, RecvTimeoutError};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use diapason_engine::{Analyzer, WAKE_SECONDS};

/// How often the thread looks for input once a burst is due.
fn look() -> Duration {
    Duration::from_secs_f64(WAKE_SECONDS)
}

/// One stream's analyzer, on its way to the thread.
pub(crate) struct Feed {
    pub(crate) analyzer: Analyzer,
    /// How long the device takes to play one burst, so how often input arrives. Zero if unknown.
    pub(crate) burst: Duration,
}

impl Feed {
    /// How long after one look to look again. The callback may wake nothing (`AGENTS.md` §6), so the
    /// thread has to look. Right after a burst there is nothing to find for most of the next one, and
    /// then it looks often enough that a block waits at most [`look`]: a line of the latency ledger
    /// (`docs/AUDIO_ENGINE.md` §1).
    fn rest(&self, took: bool) -> Duration {
        if took {
            (self.burst * 3 / 4).max(look())
        } else {
            look()
        }
    }
}

/// The analysis thread, for the session's whole life. It sleeps while no stream has a microphone.
/// Dropping it ends the thread and waits for it, which takes at most one look.
pub(crate) struct AnalysisThread {
    /// `None` only while dropping: closing the channel is what ends the thread.
    feeds: Option<mpsc::Sender<Feed>>,
    thread: Option<JoinHandle<()>>,
}

impl AnalysisThread {
    /// # Errors
    /// If the operating system would not start a thread.
    pub(crate) fn spawn() -> io::Result<Self> {
        let (feeds, incoming) = mpsc::channel();
        let thread = thread::Builder::new()
            .name("dia-analysis".to_owned())
            .spawn(move || run(&incoming))?;
        Ok(Self {
            feeds: Some(feeds),
            thread: Some(thread),
        })
    }

    /// Analyse `feed` from now on, in place of whatever came before it.
    pub(crate) fn listen(&self, feed: Feed) {
        if let Some(feeds) = &self.feeds {
            // It fails only if the thread is gone, and then there is nobody to analyse anything.
            let _ = feeds.send(feed);
        }
    }
}

impl Drop for AnalysisThread {
    fn drop(&mut self) {
        self.feeds = None;
        if let Some(thread) = self.thread.take() {
            // As in `Session::drop`: nothing useful can be done with a debug build's panic here.
            let _ = thread.join();
        }
    }
}

fn run(feeds: &mpsc::Receiver<Feed>) {
    while let Ok(first) = feeds.recv() {
        let mut feed = first;
        loop {
            let looked = Instant::now();
            let took = feed.analyzer.pump() > 0;
            if !took && feed.analyzer.is_abandoned() {
                // Its stream closed. Wait for the next one without looking.
                break;
            }
            // From the look, not from the end of the work, or a long analysis would miss the next burst.
            let next = looked + feed.rest(took);
            match feeds.recv_timeout(next.saturating_duration_since(Instant::now())) {
                Ok(new) => feed = new,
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

    fn feed(burst: Duration) -> (Engine, OfflineBackend, Feed) {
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
        (engine, backend, Feed { analyzer, burst })
    }

    #[test]
    fn it_rests_after_a_burst_and_then_looks_every_millisecond() {
        let ms = Duration::from_millis;
        for (burst, rest) in [(ms(20), ms(15)), (ms(4), ms(3)), (ms(1), ms(1))] {
            let (_engine, _backend, feed) = feed(burst);
            assert_eq!((feed.rest(true), feed.rest(false)), (rest, ms(1)));
        }
        let (_engine, _backend, unknown) = feed(Duration::ZERO);
        assert_eq!(unknown.rest(true), ms(1), "never a busy loop");
    }

    #[test]
    fn it_reads_one_stream_after_another() {
        let thread = AnalysisThread::spawn().expect("spawn");
        for hz in [110.0_f32, 196.0] {
            let (mut engine, mut backend, feed) = feed(Duration::ZERO);
            thread.listen(feed);
            let mut frame = 0_u16;
            let started = Instant::now();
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
                while engine.reading().map_or(0, |r| r.end) + 240 < burst * 960 && burst > 8 {
                    assert!(started.elapsed() < DEADLINE, "nobody read burst {burst}");
                    thread::yield_now();
                }
            }
            let shown = engine.reading().and_then(|r| r.display).expect("a needle");
            assert!((shown / f64::from(hz) - 1.0).abs() < 1e-3, "{shown} Hz");
            assert_eq!(engine.snapshot().blocks_dropped, 0);
        }
        // Dropping it joins the thread; a hang here is the failure.
        drop(thread);
    }
}
