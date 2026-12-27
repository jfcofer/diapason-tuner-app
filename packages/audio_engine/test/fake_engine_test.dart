import 'dart:async';

import 'package:audio_engine/audio_engine.dart';
import 'package:audio_engine/testing.dart';
import 'package:core_domain/core_domain.dart';
import 'package:flutter_test/flutter_test.dart';

/// An engine that never hears about the permission, so it blames the device for a refused
/// microphone: what the real engine did before `T-002b` part 2b.
class _IgnoresPermission extends FakeAudioEngine {
  new() : super(microphoneWorks: false);

  @override
  void setMicrophoneAccess({required bool granted}) => emit(current);
}

/// An engine whose readings do not care whether the microphone is open.
class _HearsWithoutMicrophone extends FakeAudioEngine {
  final StreamController<TunerReading> _always = StreamController.broadcast();

  @override
  Stream<TunerReading> get readings => _always.stream;

  @override
  void emitReading(TunerReading reading) => _always.add(reading);
}

/// Plays four bursts of silence into [engine] on each call, on one clock that goes on.
void Function() _play(FakeAudioEngine engine, {int framesPerReading = 960}) {
  var end = 0;
  return () {
    for (var i = 0; i < 4; i++) {
      end += framesPerReading;
      engine.emitReading(TunerReading(epoch: 1, end: end, sampleRate: 48000));
    }
  };
}

Matcher _violation(String message) =>
    throwsA(isA<EngineContractViolation>().having((v) => v.message, 'message', contains(message)));

void main() {
  test('the fake honours the engine contract with the microphone granted', () async {
    final engine = FakeAudioEngine();
    await verifyEngineContract(engine, reportsInputPreset: true, play: _play(engine));
  });

  test('the fake honours the engine contract with the microphone refused', () async {
    final engine = FakeAudioEngine();
    await verifyEngineContract(engine, microphoneGranted: false, play: _play(engine));
  });

  test('the contract catches readings without the microphone', () async {
    final engine = _HearsWithoutMicrophone();
    await expectLater(
      verifyEngineContract(engine, play: _play(engine)),
      _violation('without the microphone'),
    );
  });

  test('the contract catches readings after a stop', () async {
    final engine = _HearsWithoutMicrophone();
    // Silent until the microphone opens, as it should be, but not once it closes.
    final play = _play(engine);
    var opened = false;
    await expectLater(
      verifyEngineContract(
        engine,
        play: () {
          opened = opened || engine.current.inputActive;
          if (opened) play();
        },
      ),
      _violation('after a stop'),
    );
  });

  test('the contract catches an engine that hears nothing', () async {
    await expectLater(
      verifyEngineContract(FakeAudioEngine(), deadline: const Duration(milliseconds: 100)),
      _violation('three readings'),
    );
  });

  test('the contract catches a clock that stands still', () async {
    final engine = FakeAudioEngine();
    await expectLater(
      verifyEngineContract(engine, play: _play(engine, framesPerReading: 0)),
      _violation('did not rise'),
    );
  });

  test('a new listener gets the current state at once', () async {
    final engine = FakeAudioEngine()..start(input: true);
    final first = await engine.snapshots.first;
    expect(first.state, SessionState.running);
    expect(first.inputActive, isTrue);
  });

  test('nothing said while a listener joins is lost on it', () async {
    final engine = FakeAudioEngine();
    final heard = <SessionState>[];
    final listening = engine.snapshots.listen((s) => heard.add(s.state));
    engine
      ..start(input: false)
      ..stop();
    await pumpEventQueue();
    expect(heard, [SessionState.stopped, SessionState.running, SessionState.stopped]);
    await listening.cancel();
  });

  test('a stopped engine answers every command, and says nothing else', () async {
    final engine = FakeAudioEngine();
    var said = 0;
    final listening = engine.snapshots.listen((_) => said++);
    await pumpEventQueue();
    expect(said, 1);
    engine
      ..setMicrophoneAccess(granted: true)
      ..stopTone()
      ..stop();
    await pumpEventQueue();
    expect(said, 4);
    await listening.cancel();
  });

  test('a permitted microphone the device refuses is blamed on the device', () {
    final engine = FakeAudioEngine(microphoneWorks: false)
      ..setMicrophoneAccess(granted: true)
      ..start(input: true);
    expect(engine.current.inputActive, isFalse);
    expect(engine.current.inputFault, AudioFault.deviceUnavailable);
  });

  test('granting the microphone to a running stream brings it back', () {
    final engine = FakeAudioEngine()
      ..setMicrophoneAccess(granted: false)
      ..start(input: true);
    expect(engine.current.inputFault, AudioFault.permissionDenied);

    engine.setMicrophoneAccess(granted: true);
    expect(engine.current.inputActive, isTrue);
    expect(engine.current.inputFault, isNull);
  });

  test('repeating a grant retries nothing, as in the real session', () {
    final engine = FakeAudioEngine(microphoneWorks: false)
      ..setMicrophoneAccess(granted: true)
      ..start(input: true);
    expect(engine.current.inputFault, AudioFault.deviceUnavailable);

    engine
      ..microphoneWorks = true
      ..setMicrophoneAccess(granted: true);
    expect(engine.current.inputActive, isFalse, reason: 'no new fact, no retry');
  });

  test('the contract catches an engine that drops the microphone silently', () async {
    final broken = FakeAudioEngine(microphoneWorks: false);
    await expectLater(
      verifyEngineContract(broken, deadline: const Duration(milliseconds: 100)),
      throwsA(isA<EngineContractViolation>()),
    );
  });

  test('the contract catches a refused microphone reported as a broken device', () async {
    await expectLater(
      verifyEngineContract(
        _IgnoresPermission(),
        microphoneGranted: false,
        deadline: const Duration(milliseconds: 100),
      ),
      throwsA(isA<EngineContractViolation>()),
    );
  });
}
