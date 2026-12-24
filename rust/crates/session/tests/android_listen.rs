//! The whole session on a real Android device: the platform's microphone, the callback, the analysis
//! thread and the readings (`docs/adr/0041`). Run over adb by `just test-android-device`, as
//! `audio_io`'s conformance suite is; on any other target this file compiles to nothing.
//!
//! In debug builds the allocation trap is the global allocator, so a callback that allocates while the
//! tuner listens aborts the binary.

#![cfg(target_os = "android")]

use std::fs;
use std::sync::mpsc;
use std::time::{Duration, Instant};

use diapason_session::{
    DeviceCapabilities, MicrophoneAccess, Session, SessionSnapshot, TunerReading,
    spawn_platform_session,
};

#[cfg(debug_assertions)]
#[global_allocator]
static ALLOCATOR: assert_no_alloc::AllocDisabler = assert_no_alloc::AllocDisabler;

/// Long enough for any stream to start; a deadline, not a measurement.
const DEADLINE: Duration = Duration::from_secs(10);

/// How long the tuner must keep up without losing a block (`T-029`).
const LISTEN: Duration = Duration::from_secs(60);

/// A session with the microphone open, once it has given its first reading.
fn listening() -> (
    Session,
    mpsc::Receiver<SessionSnapshot>,
    mpsc::Receiver<TunerReading>,
) {
    let session = spawn_platform_session(DeviceCapabilities::default()).expect("spawn");
    let (snapshot, snapshots) = mpsc::channel();
    let (reading, readings) = mpsc::channel();
    session
        .subscribe(move |s| snapshot.send(s.clone()).is_ok())
        .expect("subscribe");
    session
        .subscribe_readings(move |r| reading.send(*r).is_ok())
        .expect("subscribe to readings");
    session
        .set_microphone_access(MicrophoneAccess::Granted)
        .expect("set access");
    session.start(true).expect("start");
    readings.recv_timeout(DEADLINE).expect("a first reading");
    (session, snapshots, readings)
}

/// The CPU time each thread of this process has used, by name, in seconds.
fn cpu_by_thread() -> Vec<(String, f64)> {
    let tasks = fs::read_dir("/proc/self/task").expect("this process's threads");
    tasks
        .filter_map(|task| {
            let path = task.ok()?.path();
            let name = fs::read_to_string(path.join("comm")).ok()?;
            let stat = fs::read_to_string(path.join("schedstat")).ok()?;
            let ns = stat.split(' ').next()?.parse().ok()?;
            Some((
                name.trim().to_owned(),
                Duration::from_nanos(ns).as_secs_f64(),
            ))
        })
        .collect()
}

fn print_cpu_since(before: &[(String, f64)], started: Instant) {
    let seconds = started.elapsed().as_secs_f64();
    for (name, used) in cpu_by_thread() {
        let earlier = before.iter().find(|(n, _)| *n == name);
        let share = (used - earlier.map_or(0.0, |(_, s)| *s)) / seconds * 100.0;
        if share > 0.01 {
            println!("thread {name:<16} {share:>5.2} % of a core");
        }
    }
}

#[test]
fn a_minute_of_listening_drops_no_block() {
    let (session, snapshots, readings) = listening();
    let (before, started) = (cpu_by_thread(), Instant::now());
    let (mut count, mut last) = (0_u32, None::<TunerReading>);
    while started.elapsed() < LISTEN {
        let new = readings.recv_timeout(DEADLINE).expect("readings went on");
        if let Some(last) = last {
            assert_eq!(new.epoch, last.epoch, "the stream was rebuilt");
            assert!(new.reading.end > last.reading.end, "nothing new was sent");
        }
        last = Some(new);
        count += 1;
    }
    let rate = f64::from(count) / started.elapsed().as_secs_f64();
    println!("{rate:.1} readings a second, in whatever the room sounds like");
    print_cpu_since(&before, started);
    let snapshot = snapshots.try_iter().last().expect("snapshots");
    println!(
        "input underruns {}, worst callback {} us, {:?}",
        snapshot.input_underruns,
        snapshot.worst_callback_ns / 1_000,
        snapshot.config,
    );
    assert!(snapshot.engine.analysing);
    assert_eq!(snapshot.engine.blocks_dropped, 0);
    drop(session);
}

/// Not a check: whether the microphone hears the speaker's A4 depends on the room, the volume and
/// what the phone lies on. Prints what it heard, for the journal.
#[test]
fn report_how_the_phone_hears_its_own_tone() {
    let (session, _snapshots, readings) = listening();
    for round in 0..5 {
        session.start_tone(440.0, 0.5).expect("start the tone");
        let started = Instant::now();
        let mut heard = None;
        while heard.is_none() && started.elapsed() < Duration::from_secs(4) {
            heard = readings
                .recv_timeout(DEADLINE)
                .ok()
                .filter(|r| r.reading.locked);
        }
        println!(
            "round {round}: after {} ms, {:?}",
            started.elapsed().as_millis(),
            heard.map(|r| (r.reading.display, r.reading.estimate, r.reading.octave)),
        );
        if round == 4 {
            // The dearest the tuner gets with a clear note, one the phone's speaker can play.
            let (before, started) = (cpu_by_thread(), Instant::now());
            let (mut count, mut locked) = (0, 0);
            while started.elapsed() < Duration::from_secs(10) {
                let heard = readings.recv_timeout(DEADLINE).expect("readings went on");
                count += 1;
                locked += u32::from(heard.reading.locked);
            }
            println!("held for 10 s: locked in {locked} of {count} readings");
            print_cpu_since(&before, started);
        }
        session.stop_tone().expect("stop the tone");
        let quiet = Instant::now();
        while quiet.elapsed() < Duration::from_secs(1) {
            let _ = readings.recv_timeout(DEADLINE);
        }
    }
}
