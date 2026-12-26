import 'dart:math' as math;

import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:flutter_test/flutter_test.dart';

const _rate = 48000;

/// A reading [seconds] into stream [epoch], with the needle at [hz].
TunerReading at(
  double seconds, {
  double? hz,
  bool? playing,
  bool locked = false,
  bool octaveKnown = true,
  int epoch = 1,
}) => TunerReading(
  epoch: epoch,
  end: (seconds * _rate).round(),
  sampleRate: _rate,
  playing: playing ?? hz != null,
  needleHz: hz,
  locked: locked,
  octaveKnown: octaveKnown,
);

void main() {
  late FakeAudioEngine engine;
  late FakeKeepAwake screen;
  late TunerSignal signal;

  setUp(() async {
    engine = FakeAudioEngine()..start(input: true);
    screen = FakeKeepAwake();
    signal = TunerSignal(engine, screen);
    await pumpEventQueue();
  });

  Future<void> hear(TunerReading reading) async {
    engine.emitReading(reading);
    await pumpEventQueue();
  }

  test('a note is split into its name and its cents', () async {
    await hear(at(1, hz: 82.41));
    expect(
      signal.heard.value.note,
      const HeardNote(name: 'E', octave: 2, intonation: Intonation.inTune, locked: false),
    );
    expect(signal.cents.value, closeTo(0, 0.1));
  });

  test('only a change in the note notifies, while the cents move with every reading', () async {
    var notes = 0;
    var cents = 0;
    signal.heard.addListener(() => notes++);
    signal.cents.addListener(() => cents++);
    for (var i = 0; i < 20; i++) {
      await hear(at(1 + i / 100, hz: 110 + i / 1000));
    }
    expect((notes, cents), (1, 20));
    await hear(at(2, hz: 110, locked: true));
    expect(notes, 2);
  });

  test('flat, in tune and sharp part at three cents', () async {
    double off(double cents) => 440 * _cents(cents);
    for (final (cents, expected) in [
      (-3.1, Intonation.flat),
      (-2.9, Intonation.inTune),
      (2.9, Intonation.inTune),
      (3.1, Intonation.sharp),
    ]) {
      await hear(at(1)); // each from silence, as a note that was in tune stays so a little longer
      await hear(at(1 + cents / 100, hz: off(cents)));
      expect(signal.heard.value.note?.intonation, expected, reason: '$cents');
    }
  });

  test('a string left between two notes does not show both in turn', () async {
    var changes = 0;
    await hear(at(1, hz: 440 * _cents(49)));
    signal.heard.addListener(() => changes++);
    for (var i = 1; i < 20; i++) {
      await hear(at(1 + i / 100, hz: 440 * _cents(i.isOdd ? 51 : 49)));
    }
    expect((signal.heard.value.note?.name, changes), ('A', 0));
    await hear(at(1.2, hz: 440 * _cents(60)));
    expect(signal.heard.value.note?.name, 'A#');
    expect(signal.cents.value, closeTo(-40, 0.01));
  });

  test('a string at the edge of in tune does not flicker, and a locked one is in tune', () async {
    var changes = 0;
    await hear(at(1, hz: 440 * _cents(2.9)));
    signal.heard.addListener(() => changes++);
    for (var i = 1; i < 20; i++) {
      await hear(at(1 + i / 100, hz: 440 * _cents(i.isOdd ? 5.5 : 2.9)));
    }
    expect((signal.heard.value.note?.intonation, changes), (Intonation.inTune, 0));
    await hear(at(1.2, hz: 440 * _cents(6.5)));
    expect(signal.heard.value.note?.intonation, Intonation.sharp);
    // The lock follows the pitch itself, which the needle may still be on its way to (adr/0032).
    await hear(at(1.3, hz: 440 * _cents(4), locked: true));
    expect(signal.heard.value.note?.intonation, Intonation.inTune);
  });

  test('a ringing note that blanks for a moment is not cut, and one that is over is', () async {
    await hear(at(1, hz: 110, locked: true));
    final note = signal.heard.value.note;
    var changes = 0;
    signal.heard.addListener(() => changes++);
    // As a real string does: blank for some hundredths of a second, all through the note.
    for (var i = 1; i < 30; i++) {
      await hear(at(1 + i * 0.1, playing: true));
      await hear(at(1.05 + i * 0.1, hz: 110, locked: true));
    }
    expect((signal.heard.value.note, changes), (note, 0));
    expect(signal.cents.value, isNotNull);

    await hear(at(3.95 + blankSeconds + 0.01, playing: true));
    expect(signal.heard.value.note, isNull);
    await hear(at(5, hz: 110));
    await hear(at(5.05, hz: 196));
    expect(signal.heard.value.note?.name, 'G', reason: 'another note is shown at once');
    await hear(at(5.06));
    expect(signal.heard.value.note, isNull, reason: 'the gate has closed: nothing is played');
  });

  test('an octave that is not known is not named', () async {
    await hear(at(1, hz: 82.41, octaveKnown: false));
    expect(signal.heard.value.note?.octave, isNull);
    expect(signal.heard.value.note?.name, 'E');
  });

  test('what the microphone is doing comes from the session', () async {
    expect(signal.heard.value.microphone, Microphone.open, reason: 'before any reading');
    Future<Microphone> after(SessionSnapshot snapshot) async {
      engine.emit(snapshot);
      await pumpEventQueue();
      return signal.heard.value.microphone;
    }

    final open = engine.current;
    const unusable = StreamDiagnostics(backend: 'fake', framesPlayed: 960);
    expect(await after(open.copyWith(diagnostics: unusable)), Microphone.unusable);
    expect(await after(open), Microphone.open);
    expect(await after(open.copyWith(state: SessionState.recovering)), Microphone.reopening);
    engine.stop();
    await pumpEventQueue();
    expect(signal.heard.value.microphone, Microphone.closed);
  });

  test('a microphone that goes quiet without closing keeps no note and no lit screen', () async {
    await hear(at(1, hz: 110));
    for (var i = 0; i < stalledSnapshots; i++) {
      engine.emit(engine.current);
    }
    await pumpEventQueue();
    expect(signal.heard.value.note, isNotNull, reason: 'a second is allowed');
    engine.emit(engine.current);
    await pumpEventQueue();
    expect(signal.heard.value, const Heard(microphone: Microphone.open));
    expect(screen.on, isFalse);
    await hear(at(2, hz: 110));
    expect(signal.heard.value.note, isNotNull);
  });

  test('no note outlives the microphone', () async {
    await hear(at(1, hz: 110));
    engine.stop();
    await pumpEventQueue();
    expect(signal.heard.value, const Heard());
    expect(signal.cents.value, isNull);
  });

  group('the screen', () {
    test('stays on from the first reading, and may sleep after a minute without a note', () async {
      expect(screen.on, isFalse, reason: 'nothing has been heard yet');
      await hear(at(5));
      expect(screen.on, isTrue);
      await hear(at(64.9));
      expect(screen.on, isTrue);
      await hear(at(65));
      expect(screen.on, isFalse);
      await hear(at(70, hz: 110));
      expect(screen.on, isTrue, reason: 'a note brings it back');
      await hear(at(129));
      expect(screen.on, isTrue, reason: 'counted from the note');
    });

    test('is not kept on by noise, which is no note', () async {
      await hear(at(1, hz: 110));
      await hear(at(60, playing: true));
      expect(screen.on, isTrue);
      await hear(at(61, playing: true));
      expect(screen.on, isFalse);
    });

    test('counts afresh in a new stream, whose clock starts again', () async {
      await hear(at(200));
      await hear(at(1, epoch: 2));
      expect(screen.on, isTrue);
      await hear(at(62, epoch: 2));
      expect(screen.on, isFalse);
    });

    test('is let go when the microphone closes, and when the tuner does', () async {
      await hear(at(1, hz: 110));
      engine.stop();
      await pumpEventQueue();
      expect(screen.on, isFalse);

      engine.start(input: true);
      await hear(at(1, hz: 110, epoch: 2));
      expect(screen.on, isTrue);
      signal.dispose();
      expect(screen.on, isFalse);
    });
  });
}

/// The ratio [cents] make.
double _cents(double cents) => math.pow(2, cents / 1200).toDouble();
