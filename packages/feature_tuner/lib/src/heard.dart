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

  /// Where [cents] is, within [tolerance].
  factory of(double cents, {double tolerance = defaultToleranceCents}) => switch (cents) {
    _ when cents < -tolerance => flat,
    _ when cents > tolerance => sharp,
    _ => inTune,
  };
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

  /// The note [reading]'s needle is nearest, or `null` when there is nothing to show.
  static HeardNote? from(TunerReading reading, NearestNote? nearest) => nearest == null
      ? null
      : HeardNote(
          name: nearest.englishName,
          octave: reading.octaveKnown ? nearest.octave : null,
          intonation: Intonation.of(nearest.cents),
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

/// What the tuner hears, as far as it changes seldom enough for Riverpod (`docs/ARCHITECTURE.md` §5).
@immutable
final class Heard {
  /// Creates a state; the default is a microphone that is closed.
  const new({this.microphone = Microphone.closed, this.playing = false, this.note});

  /// What the microphone is doing.
  final Microphone microphone;

  /// Something is being played.
  final bool playing;

  /// The note shown. `null` while nothing clear is heard.
  final HeardNote? note;

  @override
  bool operator ==(Object other) =>
      other is Heard &&
      other.microphone == microphone &&
      other.playing == playing &&
      other.note == note;

  @override
  int get hashCode => Object.hash(microphone, playing, note);

  @override
  String toString() => 'Heard(${microphone.name}, playing: $playing, $note)';
}
