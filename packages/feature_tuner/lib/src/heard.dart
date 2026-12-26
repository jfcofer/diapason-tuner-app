import 'package:core_domain/core_domain.dart';
import 'package:flutter/foundation.dart';

/// Where a note is against its target.
enum Intonation {
  /// Below it.
  flat,

  /// Within the tolerance.
  inTune,

  /// Above it.
  sharp;

  /// Where [cents] is, within [tolerance]. A note that [wasInTune] stays so a little past it, as far as the
  /// engine's lock lets it go (`docs/adr/0032`): without that, a string at the edge would say both in turn.
  factory of(double cents, {double tolerance = defaultToleranceCents, bool wasInTune = false}) {
    final edge = wasInTune ? tolerance + 1.5 : tolerance;
    return switch (cents) {
      _ when cents < -edge => flat,
      _ when cents > edge => sharp,
      _ => inTune,
    };
  }
}

/// The note the tuner shows, without the cents: those change with every reading.
@immutable
final class HeardNote {
  /// Creates a note.
  const new({
    required this.name,
    required this.octave,
    required this.intonation,
    required this.locked,
  });

  /// The [nearest] note to [reading]'s needle, shown after [last]. A locked note is in tune, whatever the
  /// needle says: the lock follows the pitch itself, and the needle may still be on its way there.
  factory from(TunerReading reading, NearestNote nearest, {HeardNote? last}) => HeardNote(
    name: nearest.englishName,
    octave: reading.octaveKnown ? nearest.octave : null,
    intonation: reading.locked
        ? Intonation.inTune
        : Intonation.of(
            nearest.cents,
            wasInTune: last?.name == nearest.englishName && last?.intonation == Intonation.inTune,
          ),
    locked: reading.locked,
  );

  /// The letter and accidental.
  final String name;

  /// The scientific pitch octave, or `null` while only the letter is known: `ambiguous octave`
  /// (`docs/PRODUCT_SPEC.md` §2).
  final int? octave;

  /// Flat, in tune or sharp.
  final Intonation intonation;

  /// It has stayed in tune long enough to say so.
  final bool locked;

  @override
  bool operator ==(Object other) =>
      other is HeardNote &&
      other.name == name &&
      other.octave == octave &&
      other.intonation == intonation &&
      other.locked == locked;

  @override
  int get hashCode => Object.hash(name, octave, intonation, locked);

  @override
  String toString() => 'HeardNote($name${octave ?? '?'}, ${intonation.name}, locked: $locked)';
}

/// What the tuner's microphone is doing.
enum Microphone {
  /// Closed.
  closed,

  /// The stream broke, and the engine is opening it again.
  reopening,

  /// Open, and listened to.
  open,

  /// Open, at a rate the tuner cannot analyse on a device that refused another (`docs/adr/0041`).
  unusable,
}

/// How long the tuner has been without a note.
enum Silence {
  /// A note has just ended, and the same string is likely to be played again.
  brief,

  /// Neither of the others.
  usual,

  /// So long that nobody is expected to play.
  long,
}

/// A note as a screen reader says it: seldom, and only once it has settled.
@immutable
final class SaidNote {
  /// Creates what is said of [note], [cents] from its target.
  const new(this.note, this.cents);

  /// The note.
  final HeardNote note;

  /// Its cents, whole.
  final int cents;

  @override
  bool operator ==(Object other) => other is SaidNote && other.note == note && other.cents == cents;

  @override
  int get hashCode => Object.hash(note, cents);

  @override
  String toString() => 'SaidNote($note, $cents)';
}

/// What the tuner hears, as far as it changes seldom enough for Riverpod (`docs/ARCHITECTURE.md` §5).
@immutable
final class Heard {
  /// Creates a state; the default is a microphone that is closed.
  const new({
    this.microphone = Microphone.closed,
    this.playing = false,
    this.note,
    this.silence = Silence.usual,
  });

  /// What the microphone is doing.
  final Microphone microphone;

  /// Something is being played.
  final bool playing;

  /// The note shown. `null` while nothing clear is heard.
  final HeardNote? note;

  /// How long it has been without a note.
  final Silence silence;

  @override
  bool operator ==(Object other) =>
      other is Heard &&
      other.microphone == microphone &&
      other.playing == playing &&
      other.note == note &&
      other.silence == silence;

  @override
  int get hashCode => Object.hash(microphone, playing, note, silence);

  @override
  String toString() =>
      'Heard(${microphone.name}, playing: $playing, $note, silence: ${silence.name})';
}
