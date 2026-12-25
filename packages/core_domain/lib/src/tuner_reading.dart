import 'package:meta/meta.dart';

/// A frequency added up over the samples that had one: how far a strobe has turned.
///
/// The engine adds it up over every frame it analyses, about 400 a second, because a consumer sees
/// only some of them. Only the difference between two readings of one [TunerReading.epoch] means
/// anything: for a target `f`, the phase error is `Δcycles − f · Δsamples / sampleRate`.
@immutable
class TurnedPhase {
  /// Creates a phase; the default has not turned.
  const new({this.cycles = 0, this.samples = 0});

  /// Cycles turned.
  final double cycles;

  /// The input samples they were turned over: fewer than the stream's, where some had no pitch.
  final int samples;

  @override
  bool operator ==(Object other) =>
      other is TurnedPhase && other.cycles == cycles && other.samples == samples;

  @override
  int get hashCode => Object.hash(cycles, samples);

  @override
  String toString() => 'TurnedPhase($cycles cycles, $samples samples)';
}

/// What the tuner heard, as of one moment on the audio clock (`docs/AUDIO_ENGINE.md` §3).
///
/// It arrives up to 120 times a second, so it never goes through Riverpod: feed it to a
/// `ValueListenable` and a painter, and keep in state only what changes seldom, such as the note
/// (`docs/ARCHITECTURE.md` §5).
@immutable
class TunerReading {
  /// Creates a reading; the defaults are silence.
  const new({
    required this.epoch,
    required this.end,
    required this.sampleRate,
    this.playing = false,
    this.frequencyHz,
    this.clarity = 0,
    this.needleHz,
    this.octaveKnown = true,
    this.held = false,
    this.locked = false,
    this.phase = const TurnedPhase(),
    this.needlePhase = const TurnedPhase(),
    this.clockFrame = 0,
    this.clockHostTimeNs = 0,
    this.calledNs = 0,
  });

  /// Rises with every stream opened. [end], both phases and the clock start again with it, so never
  /// compare them across epochs.
  final int epoch;

  /// The stream frame just after the newest sample this depends on. It rises within an [epoch].
  final int end;

  /// The rate the stream runs at, in hertz: frames of [end] in a second.
  final int sampleRate;

  /// Whether anything is being played: the signal is above the gate, or was a moment ago.
  final bool playing;

  /// The latest frame's pitch in hertz, unsmoothed. `null` when nothing clear was heard.
  final double? frequencyHz;

  /// How sure [frequencyHz] is, up to 1. Zero without one.
  final double clarity;

  /// What the needle shows, in hertz: smoothed, and held while two strings ring at once. `null` when
  /// there is nothing to show.
  final double? needleHz;

  /// Whether the octave is known, or only the letter and the cents: `ambiguous octave`
  /// (`docs/PRODUCT_SPEC.md` §2).
  final bool octaveKnown;

  /// Two strings ring at once, and [needleHz] holds the note before them.
  final bool held;

  /// The note has stayed in tune long enough to say so.
  final bool locked;

  /// [frequencyHz], added up.
  final TurnedPhase phase;

  /// [needleHz], added up.
  final TurnedPhase needlePhase;

  /// The first frame of the newest audio callback: with [clockHostTimeNs], a point on both clocks.
  final int clockFrame;

  /// When [clockFrame] is heard, in nanoseconds on the host's monotonic clock. That is when the
  /// speaker plays it, not when the microphone caught it, so for the microphone only the rate between
  /// two of these pairs means anything.
  final int clockHostTimeNs;

  /// When the platform made that callback, on the same clock. Its input had all been captured by then,
  /// so this is where a reading's way to the screen starts.
  final int calledNs;

  @override
  bool operator ==(Object other) =>
      other is TunerReading &&
      other.epoch == epoch &&
      other.end == end &&
      other.sampleRate == sampleRate &&
      other.playing == playing &&
      other.frequencyHz == frequencyHz &&
      other.clarity == clarity &&
      other.needleHz == needleHz &&
      other.octaveKnown == octaveKnown &&
      other.held == held &&
      other.locked == locked &&
      other.phase == phase &&
      other.needlePhase == needlePhase &&
      other.clockFrame == clockFrame &&
      other.clockHostTimeNs == clockHostTimeNs &&
      other.calledNs == calledNs;

  @override
  int get hashCode => Object.hash(
    epoch,
    end,
    sampleRate,
    playing,
    frequencyHz,
    clarity,
    needleHz,
    octaveKnown,
    held,
    locked,
    phase,
    needlePhase,
    clockFrame,
    clockHostTimeNs,
    calledNs,
  );

  @override
  String toString() =>
      'TunerReading($epoch:$end at ${sampleRate}Hz, playing: $playing, raw: $frequencyHz '
      '($clarity), needle: $needleHz, octave known: $octaveKnown, held: $held, locked: $locked)';
}
