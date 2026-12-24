//! The thread that runs the tuner's [`Analyzer`] (`docs/adr/0041`).

use std::io;
use std::sync::mpsc::{self, RecvTimeoutError};
use std::thread::{self, JoinHandle};
use std::time::Duration;

use diapason_engine::{Analyzer, WAKE_SECONDS};

/// How long the thread waits between two looks at the ring: a line of the latency ledger
/// (`docs/AUDIO_ENGINE.md` §1).
///
/// It has to look, because the callback may wake nothing (`AGENTS.md` §6), and it looks all the time,
/// because nothing says when the next block is due: the Redmi cuts each burst in two, at a point that
/// moves (`docs/adr/0041`).
fn look() -> Duration {
    Duration::from_secs_f64(WAKE_SECONDS)
}

/// The analysis thread, for the session's whole life. It sleeps while no stream has a microphone.
/// Dropping it ends the thread and waits for it, which takes at most one look.
pub(crate) struct AnalysisThread {
    /// `None` only while dropping: closing the channel is what ends the thread.
    analyzers: Option<mpsc::Sender<Analyzer>>,
    thread: Option<JoinHandle<()>>,
}

impl AnalysisThread {
    /// # Errors
    /// If the operating system would not start a thread.
    pub(crate) fn spawn() -> io::Result<Self> {
        let (analyzers, incoming) = mpsc::channel();
        let thread = thread::Builder::new()
            .name("dia-analysis".to_owned())
            .spawn(move || run(&incoming))?;
        Ok(Self {
            analyzers: Some(analyzers),
            thread: Some(thread),
        })
    }

    /// Run `analyzer` from now on, in place of whatever came before it.
    pub(crate) fn listen(&self, analyzer: Analyzer) {
        if let Some(analyzers) = &self.analyzers {
            // It fails only if the thread is gone, and then there is nobody to analyse anything.
            let _ = analyzers.send(analyzer);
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

fn run(analyzers: &mpsc::Receiver<Analyzer>) {
    while let Ok(first) = analyzers.recv() {
        let mut analyzer = first;
        // Until its stream closes. Then wait for the next one without looking.
        while analyzer.pump() > 0 || !analyzer.is_abandoned() {
            match analyzers.recv_timeout(look()) {
                Ok(new) => analyzer = new,
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::f32::consts::TAU;
    use std::time::Instant;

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

    #[test]
    fn it_reads_one_stream_after_another() {
        let thread = AnalysisThread::spawn().expect("spawn");
        for hz in [110.0_f32, 196.0] {
            let (mut engine, mut backend, analyzer) = stream();
            thread.listen(analyzer);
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
