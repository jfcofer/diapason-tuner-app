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
      await hear(at(1 + cents / 100, hz: off(cents)));
      expect(signal.heard.value.note?.intonation, expected, reason: '$cents');
    }
  });

  test('halfway between two notes, the note above takes over', () async {
    await hear(at(1, hz: 440 * _cents(49.9)));
    expect(signal.heard.value.note?.name, 'A');
    expect(signal.cents.value, closeTo(49.9, 0.01));
    await hear(at(1.1, hz: 440 * _cents(50.1)));
    expect(signal.heard.value.note?.name, 'A#');
    expect(signal.cents.value, closeTo(-49.9, 0.01));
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
