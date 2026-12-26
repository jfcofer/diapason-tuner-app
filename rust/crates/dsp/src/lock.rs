//! Lock detection: the "held in tune" indicator (`docs/AUDIO_ENGINE.md` §3, `docs/adr/0049`).
//!
//! A note locks once the median of its cents over the last [`LOCK_SECONDS`] is within the tolerance, and
//! unlocks once that median is [`UNLOCK_MARGIN_CENTS`] past it. The median, because a real string's
//! pitch wanders by a few cents while it rings, with stray frames far beyond: asking for every frame
//! to be within the tolerance, as this once did, a string in tune hardly ever locked.
//! Time is the frames' positions on the audio clock, never a timer.
//!
//! It reads `frequency_raw`, as cents from the target note: [`NoteLock`] finds that note from the needle,
//! or the caller of [`Lock`] says. An `ambiguous octave` frame keeps its cents, so it counts like any other.
//!
//! Pure state, allocation-free and panic-free.

use crate::chain::Frame;
use crate::convert::{index_from_f64, index_to_f64};
use crate::note;

/// The time, in seconds, whose median decides.
pub const LOCK_SECONDS: f64 = 0.25;

/// A frame counts only above this clarity.
pub const LOCK_CLARITY: f32 = 0.8;

/// The share of the frames in [`LOCK_SECONDS`] that must count before their median says anything.
pub const LOCK_HEARD: f64 = 0.6;

/// How far past the tolerance, in cents, the median of a locked note may go before it unlocks: about as
/// far as a string's own pitch wanders in a second.
pub const UNLOCK_MARGIN_CENTS: f64 = 3.0;

/// The most frames [`LOCK_SECONDS`] can hold: 100 of the shortest hop, 2.5 ms, and room for its rounding.
const FRAMES: usize = 128;

/// The tolerance, in cents, unless the player sets another (`docs/PRODUCT_SPEC.md`).
pub const DEFAULT_TOLERANCE_CENTS: f64 = 3.0;

/// The narrowest tolerance the player may set, in cents.
pub const MIN_TOLERANCE_CENTS: f64 = 1.0;

/// The widest tolerance the player may set, in cents.
pub const MAX_TOLERANCE_CENTS: f64 = 10.0;

/// One frame of the last [`LOCK_SECONDS`].
#[derive(Debug, Clone, Copy)]
struct Heard {
    /// Where it ended, on the audio clock.
    end: u64,
    /// Its cents, if it counts.
    cents: Option<f64>,
}

/// The lock indicator's state.
///
/// ```
/// use diapason_dsp::lock::Lock;
///
/// let mut lock = Lock::new(48_000, 3.0);
/// let hop = 120; // 2.5 ms
/// let mut locked_at = None;
/// for k in 1..=200_u64 {
///     // A string 1 ¢ sharp, with a stray frame now and then.
///     let cents = if k % 20 == 0 { 40.0 } else { 1.0 };
///     if lock.observe(Some(cents), 0.95, k * hop) && locked_at.is_none() {
///         locked_at = Some(k);
///     }
/// }
/// // 250 ms (100 hops) after the first frame.
/// assert_eq!(locked_at, Some(101));
/// ```
#[derive(Debug, Clone, Copy)]
pub struct Lock {
    tolerance: f64,
    hold: u64,
    /// The last frames, in no order that matters: the next one takes the place of the oldest.
    frames: [Option<Heard>; FRAMES],
    next: usize,
    /// Where the note began: no median is of less than [`LOCK_SECONDS`].
    since: Option<u64>,
    locked: bool,
}

impl Lock {
    /// A lock for frames whose positions count samples at `sample_rate`, with the tolerance in
    /// cents clamped to [`MIN_TOLERANCE_CENTS`]–[`MAX_TOLERANCE_CENTS`].
    #[must_use]
    pub fn new(sample_rate: u32, tolerance_cents: f64) -> Self {
        let hold = index_from_f64((LOCK_SECONDS * f64::from(sample_rate)).round());
        let mut lock = Self {
            tolerance: DEFAULT_TOLERANCE_CENTS,
            hold: u64::try_from(hold).unwrap_or(u64::MAX),
            frames: [None; FRAMES],
            next: 0,
            since: None,
            locked: false,
        };
        lock.set_tolerance(tolerance_cents);
        lock
    }

    /// Set the tolerance in cents, clamped to [`MIN_TOLERANCE_CENTS`]–[`MAX_TOLERANCE_CENTS`]. A
    /// value that is not a number keeps the current one.
    pub fn set_tolerance(&mut self, cents: f64) {
        if !cents.is_nan() {
            self.tolerance = cents.clamp(MIN_TOLERANCE_CENTS, MAX_TOLERANCE_CENTS);
        }
    }

    /// The tolerance in use, in cents.
    #[must_use]
    pub fn tolerance(&self) -> f64 {
        self.tolerance
    }

    /// Whether the note is locked.
    #[must_use]
    pub fn is_locked(&self) -> bool {
        self.locked
    }

    /// Forget the note: the gate closed, or the target changed.
    pub fn reset(&mut self) {
        self.frames = [None; FRAMES];
        self.since = None;
        self.locked = false;
    }

    /// Take one frame: its cents from the target (`None` without an estimate), its clarity, and its
    /// end on the audio clock. Returns whether the note is locked after it.
    pub fn observe(&mut self, cents: Option<f64>, clarity: f32, end: u64) -> bool {
        let counts = cents.filter(|c| c.is_finite() && clarity > LOCK_CLARITY);
        if self.since.is_none() && counts.is_none() {
            return false;
        }
        let since = *self.since.get_or_insert(end);
        if let Some(oldest) = self.frames.get_mut(self.next) {
            *oldest = Some(Heard { end, cents: counts });
        }
        self.next = (self.next + 1) % FRAMES;
        if end.saturating_sub(since) < self.hold {
            return false;
        }
        let limit = if self.locked {
            self.tolerance + UNLOCK_MARGIN_CENTS
        } else {
            self.tolerance
        };
        self.locked = self.median_is_within(limit, end);
        self.locked
    }

    /// Whether the median of the frames that count is within ±`limit` as of `end`, and enough of them count.
    /// A median is within a band when fewer than half lie on either side of it, so nothing needs sorting.
    fn median_is_within(&self, limit: f64, end: u64) -> bool {
        let (mut all, mut heard, mut above, mut below) = (0_usize, 0_usize, 0_usize, 0_usize);
        for frame in self.frames.iter().flatten() {
            if end.saturating_sub(frame.end) >= self.hold {
                continue;
            }
            all += 1;
            if let Some(cents) = frame.cents {
                heard += 1;
                above += usize::from(cents > limit);
                below += usize::from(cents < -limit);
            }
        }
        index_to_f64(heard) >= LOCK_HEARD * index_to_f64(all)
            && 2 * above < heard
            && 2 * below < heard
    }
}

/// The [`Lock`] on whatever note the needle shows, frame by frame.
///
/// The needle says which note it is, because it does not follow a stray frame; the estimate says how far
/// that note is from its target, because it does not lag.
#[derive(Debug, Clone, Copy)]
pub struct NoteLock {
    lock: Lock,
    /// The pitch class the lock is about. The octave is not part of it: the guard may still be settling
    /// that while the cents stand (`docs/adr/0032`).
    class: Option<i32>,
}

impl NoteLock {
    /// As [`Lock::new`].
    #[must_use]
    pub fn new(sample_rate: u32, tolerance_cents: f64) -> Self {
        Self {
            lock: Lock::new(sample_rate, tolerance_cents),
            class: None,
        }
    }

    /// As [`Lock::set_tolerance`]. What was heard under the old one is forgotten.
    pub fn set_tolerance(&mut self, cents: f64) {
        self.lock.set_tolerance(cents);
        self.reset();
    }

    /// As [`Lock::reset`].
    pub fn reset(&mut self) {
        self.lock.reset();
        self.class = None;
    }

    /// Take one frame, its notes named under a reference `a4_hz`. Returns whether the note is locked
    /// after it.
    pub fn observe(&mut self, frame: &Frame, a4_hz: f64) -> bool {
        let shown = frame
            .display
            .and_then(|hz| Some((hz, note::nearest(hz, a4_hz, 0)?)));
        let Some((needle_hz, nearest)) = shown else {
            return self.lock.observe(None, 0.0, frame.end);
        };
        let class = Some(nearest.note.rem_euclid(12));
        if self.class != class {
            self.lock.reset();
            self.class = class;
        }
        let cents = frame.estimate.map(|estimate| {
            let from_needle = 1_200.0 * (estimate.frequency_hz / needle_hz).log2();
            // An octave away it is the same note, and as much in tune.
            nearest.cents + from_needle - 1_200.0 * (from_needle / 1_200.0).round()
        });
        let clarity = frame.estimate.map_or(0.0, |e| e.clarity);
        self.lock.observe(cents, clarity, frame.end)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::octave::Octave;
    use crate::pitch::PitchEstimate;
    use crate::range::Range;

    const RATE: u32 = 48_000;
    /// Mid's hop at 48 kHz: 2.5 ms.
    const HOP: u64 = 120;
    /// Frames in [`LOCK_SECONDS`] at [`HOP`].
    const HOLD_FRAMES: u64 = 100;

    /// Feed `cents` at one frame per hop from `from`; the frames after which the note is locked.
    fn run(lock: &mut Lock, cents: impl IntoIterator<Item = f64>, from: u64) -> Vec<bool> {
        cents
            .into_iter()
            .zip(from..)
            .map(|(c, k)| lock.observe(Some(c), 0.95, k * HOP))
            .collect()
    }

    #[test]
    fn a_note_within_the_tolerance_locks_after_250_ms() {
        let mut lock = Lock::new(RATE, DEFAULT_TOLERANCE_CENTS);
        let locked = run(&mut lock, std::iter::repeat_n(-2.9, 150), 1);
        let first = locked.iter().position(|&l| l).unwrap();
        assert_eq!(u64::try_from(first).unwrap(), HOLD_FRAMES);
        assert!(locked[first..].iter().all(|&l| l));
    }

    #[test]
    fn no_lock_outside_the_tolerance_or_unclear() {
        let mut lock = Lock::new(RATE, DEFAULT_TOLERANCE_CENTS);
        assert!(!run(&mut lock, std::iter::repeat_n(3.1, 400), 1).contains(&true));
        // Clarity must exceed 0.8.
        let mut lock = Lock::new(RATE, DEFAULT_TOLERANCE_CENTS);
        assert!((1..400).all(|k| !lock.observe(Some(0.0), LOCK_CLARITY, k * HOP)));
        // Half the frames clear is not enough, however well they are in tune.
        let mut lock = Lock::new(RATE, DEFAULT_TOLERANCE_CENTS);
        assert!((1..400_u64).all(|k| !lock.observe((k % 2 == 0).then_some(0.0), 0.95, k * HOP)));
    }

    #[test]
    fn stray_frames_neither_stop_a_lock_nor_end_one() {
        let mut lock = Lock::new(RATE, DEFAULT_TOLERANCE_CENTS);
        let strays = |k: u64| match k % 5 {
            0 => Some(60.0),
            1 => None,
            _ => Some(1.0),
        };
        let locked: Vec<bool> = (1..=400_u64)
            .map(|k| lock.observe(strays(k), 0.95, k * HOP))
            .collect();
        let first = locked.iter().position(|&l| l).unwrap();
        // Counted from the first frame that says anything, the second.
        assert!(u64::try_from(first).unwrap() <= HOLD_FRAMES + 1, "{first}");
        assert!(locked[first..].iter().all(|&l| l));
    }

    #[test]
    fn a_note_at_the_edge_does_not_chatter() {
        let mut lock = Lock::new(RATE, DEFAULT_TOLERANCE_CENTS);
        run(&mut lock, std::iter::repeat_n(0.0, 101), 1);
        assert!(lock.is_locked());
        // Beyond the tolerance, inside the wider band: stays locked on every frame.
        let held = run(&mut lock, std::iter::repeat_n(5.9, 400), 102);
        assert!(held.iter().all(|&l| l));
        // Past that too, it unlocks once most of the last 250 ms are.
        let lost = run(&mut lock, std::iter::repeat_n(-6.1, 100), 502);
        let at = lost.iter().position(|&l| !l).unwrap();
        assert!((45..=55).contains(&at), "after {at} frames");
        assert!(!lost[at..].contains(&true));
        // And then only the tolerance itself brings it back.
        assert!(!run(&mut lock, std::iter::repeat_n(5.9, 200), 602).contains(&true));
        assert!(run(&mut lock, std::iter::repeat_n(2.9, 100), 802).contains(&true));
    }

    #[test]
    fn time_is_the_audio_clock_whatever_the_hop() {
        // Frames 5 ms apart (Low), then 2.5 ms (Mid): 250 ms of positions, not 100 frames.
        let mut lock = Lock::new(RATE, DEFAULT_TOLERANCE_CENTS);
        let ends = (0..30)
            .map(|k| 240 * k)
            .chain((1..=100).map(|k| 240 * 29 + 120 * k));
        let locked_at = ends
            .map(|end| (end, lock.observe(Some(0.0), 0.95, end)))
            .find(|&(_, locked)| locked)
            .map(|(end, _)| end);
        assert_eq!(locked_at, Some(12_000));
    }

    #[test]
    fn the_tolerance_is_clamped_and_resets_forget_the_note() {
        let mut lock = Lock::new(RATE, 0.2);
        assert!((lock.tolerance() - MIN_TOLERANCE_CENTS).abs() < f64::EPSILON);
        lock.set_tolerance(25.0);
        assert!((lock.tolerance() - MAX_TOLERANCE_CENTS).abs() < f64::EPSILON);
        lock.set_tolerance(f64::NAN);
        assert!((lock.tolerance() - MAX_TOLERANCE_CENTS).abs() < f64::EPSILON);
        run(&mut lock, std::iter::repeat_n(9.0, 101), 1);
        assert!(lock.is_locked());
        lock.reset();
        assert!(!lock.is_locked());
        assert!(!lock.observe(Some(f64::NAN), 0.95, 200 * HOP));
    }

    /// A frame whose estimate is `raw` cents and whose needle is `needle` cents from an A2.
    fn frame(raw: f64, needle: Option<f64>, end: u64) -> Frame {
        let hz = |cents: f64| 110.0 * (cents / 1_200.0).exp2();
        Frame {
            range: Range::Mid,
            end,
            estimate: Some(PitchEstimate {
                frequency_hz: hz(raw),
                clarity: 0.95,
                period_samples: 0.0,
            }),
            octave: Octave::Known,
            display: needle.map(hz),
            held: false,
        }
    }

    #[test]
    fn the_note_is_the_needles_and_a_stray_estimate_of_another_does_not_change_it() {
        let mut lock = NoteLock::new(RATE, DEFAULT_TOLERANCE_CENTS);
        let locked: Vec<bool> = (1..=200_u64)
            .map(|k| {
                // Now and then a frame a fourth away, and one an octave up.
                let raw = match k % 20 {
                    0 => 500.0,
                    10 => 1_201.0,
                    _ => 1.0,
                };
                lock.observe(&frame(raw, Some(1.0), k * HOP), 440.0)
            })
            .collect();
        assert_eq!(locked.iter().position(|&l| l), Some(100));
        assert!(locked[100..].iter().all(|&l| l));
        // Another note on the needle starts it again.
        assert!(!lock.observe(&frame(200.0, Some(200.0), 201 * HOP), 440.0));
        assert!(!lock.lock.is_locked());
    }
}
