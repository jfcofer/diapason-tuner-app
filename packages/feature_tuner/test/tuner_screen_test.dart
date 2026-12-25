import 'dart:async';

import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:feature_tuner/src/note_readout.dart';
import 'package:feature_tuner/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The screen over [fakes]: no native library, no platform channel.
Future<void> pumpScreen(WidgetTester tester, TunerFakes fakes) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: fakes.overrides,
      child: const MaterialApp(home: TunerScreen()),
    ),
  );
  await tester.pump();
}

/// [pumpScreen] with diagnostics on, as in the dev flavour, unless [diagnostics] says otherwise.
Future<FakeAudioEngine> pumpTuner(
  WidgetTester tester, {
  required FakeMicrophonePermission permission,
  FakeAudioEngine? engine,
  FakeAppLifecycle? lifecycle,
  FakeSettingsStore? settings,
  bool diagnostics = true,
}) async {
  final fakes = TunerFakes(
    engine: engine,
    permission: permission,
    lifecycle: lifecycle,
    settings: settings,
    diagnostics: diagnostics,
  );
  await pumpScreen(tester, fakes);
  return fakes.engine;
}

Future<void> tapAndSettle(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pump();
  await tester.pump();
}

String textOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

/// A reading of [hz], or of silence.
TunerReading reading(int end, {double? hz, bool octaveKnown = true, bool locked = false}) =>
    TunerReading(
      epoch: 1,
      end: end,
      sampleRate: 48000,
      playing: hz != null,
      needleHz: hz,
      octaveKnown: octaveKnown,
      locked: locked,
    );

String micMessage(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('tuner.micMessage'))).data!;

void main() {
  testWidgets('renders what the engine reports, with no native library loaded', (tester) async {
    await pumpTuner(
      tester,
      permission: FakeMicrophonePermission(),
      engine: FakeAudioEngine(
        status: const EngineStatus(
          dspBuild: 'diapason_dsp 9.9.9',
          engineBuild: 'diapason_engine 9.9.9',
        ),
      ),
    );
    expect(find.byKey(const Key('tuner.dspBuild')), findsOneWidget);
    expect(find.text('diapason_dsp 9.9.9'), findsOneWidget);
  });

  testWidgets('explains the microphone before asking for it', (tester) async {
    final permission = FakeMicrophonePermission();
    await pumpTuner(tester, permission: permission);

    expect(micMessage(tester), contains('nothing is recorded or sent'));
    expect(permission.requestCount, 0, reason: 'no prompt until the user chooses to listen');
  });

  testWidgets('once granted, the stream opens with the microphone', (tester) async {
    final permission = FakeMicrophonePermission();
    final engine = await pumpTuner(tester, permission: permission);

    await tapAndSettle(tester, const Key('tuner.micAction'));

    expect(permission.requestCount, 1);
    expect(engine.current.state, SessionState.running);
    expect(engine.current.inputActive, isTrue);
    expect(find.byKey(const Key('tuner.micMessage')), findsNothing);
    expect(find.textContaining('Microphone: silence'), findsOneWidget);
  });

  testWidgets('a note shows with its cents and what they mean', (tester) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    expect(textOf(tester, 'tuner.status'), 'Not listening');
    await tapAndSettle(tester, const Key('tuner.micAction'));

    Future<void> hear(TunerReading reading) async {
      engine.emitReading(reading);
      await tester.pump();
      await tester.pump();
    }

    await hear(reading(960));
    expect(textOf(tester, 'tuner.status'), 'Listening. Play a string.');
    expect(textOf(tester, 'tuner.cents'), '');

    await hear(reading(1920, hz: 82, octaveKnown: false));
    expect(textOf(tester, 'tuner.note'), 'E', reason: 'the octave is not known yet');
    expect(textOf(tester, 'tuner.cents'), '−8.6 cents');
    expect(textOf(tester, 'tuner.status'), 'Flat');

    await hear(reading(2880, hz: 82.4));
    expect(textOf(tester, 'tuner.note'), 'E2');
    expect(textOf(tester, 'tuner.status'), 'In tune');

    await hear(reading(3840, hz: 82.4, locked: true));
    expect(textOf(tester, 'tuner.status'), 'In tune, steady');

    await tapAndSettle(tester, const Key('tuner.listenToggle'));
    expect(textOf(tester, 'tuner.note'), '–', reason: 'no note outlives the microphone');
  });

  testWidgets('a refusal opens no stream and offers to ask again', (tester) async {
    final permission = FakeMicrophonePermission(onRequest: MicrophonePermissionStatus.denied);
    final engine = await pumpTuner(tester, permission: permission);

    await tapAndSettle(tester, const Key('tuner.micAction'));

    expect(engine.current.state, SessionState.stopped);
    expect(micMessage(tester), contains('needs the microphone'));
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a refusal is told to the engine, which then never opens the microphone', (
    tester,
  ) async {
    final permission = FakeMicrophonePermission(onRequest: MicrophonePermissionStatus.denied);
    final engine = await pumpTuner(tester, permission: permission);
    await tapAndSettle(tester, const Key('tuner.micAction'));

    engine.start(input: true);
    expect(engine.current.inputActive, isFalse);
    expect(engine.current.inputFault, AudioFault.permissionDenied);
  });

  testWidgets('with diagnostics on, the preset requested and obtained are shown', (tester) async {
    await pumpTuner(tester, permission: FakeMicrophonePermission());
    await tapAndSettle(tester, const Key('tuner.micAction'));
    expect(
      find.text('Preset: voiceRecognition requested, voiceRecognition obtained'),
      findsOneWidget,
    );
  });

  testWidgets('with diagnostics on, the callback budget and the buffer are shown', (tester) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    engine.emit(
      const SessionSnapshot(
        state: SessionState.running,
        sampleRate: 48000,
        diagnostics: StreamDiagnostics(
          backend: 'fake',
          framesPerBurst: 960,
          worstCallback: Duration(milliseconds: 3),
          bufferFrames: 1920,
          bufferCapacityFrames: 7680,
          inputFramesShed: 512,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Callback: worst 3000 µs, 15.0 % of a burst'), findsOneWidget);
    expect(find.text('Buffer: 1920 of 7680 frames, 512 input frames shed'), findsOneWidget);
  });

  testWidgets('with diagnostics on, what the analysis missed is shown', (tester) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    await tapAndSettle(tester, const Key('tuner.micAction'));
    expect(find.text('Analysis: running, 0 blocks dropped'), findsOneWidget);

    engine.emit(engine.current.copyWith(diagnostics: const StreamDiagnostics(backend: 'fake')));
    await tester.pumpAndSettle();
    expect(find.text('Analysis: not at this sample rate'), findsOneWidget);
  });

  testWidgets('without diagnostics, nothing of the engine shows but the note', (tester) async {
    await pumpTuner(tester, permission: FakeMicrophonePermission(), diagnostics: false);
    await tapAndSettle(tester, const Key('tuner.micAction'));
    final shown = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data);
    expect(
      shown,
      unorderedEquals(['Diapason', '–', '', 'Listening. Play a string.', 'Pause listening']),
    );
  });

  testWidgets('a permanent refusal sends the user to Settings at once, without prompting', (
    tester,
  ) async {
    // A relaunch after the microphone was turned off in Settings (L7): recovery, not a crash.
    final permission = FakeMicrophonePermission(
      initial: MicrophonePermissionStatus.permanentlyDenied,
      onRequest: MicrophonePermissionStatus.permanentlyDenied,
    );
    await pumpTuner(tester, permission: permission);
    expect(micMessage(tester), contains('Turn it on in Settings'));

    await tapAndSettle(tester, const Key('tuner.micAction'));
    expect(permission.settingsOpened, 1);
    expect(permission.requestCount, 0, reason: 'the OS would not show the prompt anyway');
  });

  testWidgets('a refusal nobody was asked for still explains first', (tester) async {
    final permission = FakeMicrophonePermission(initial: MicrophonePermissionStatus.denied);
    await pumpTuner(tester, permission: permission);
    expect(micMessage(tester), contains('nothing is recorded or sent'));
  });

  testWidgets('a relaunch after a refusal says so, and prompts only when asked', (tester) async {
    final permission = FakeMicrophonePermission(initial: MicrophonePermissionStatus.denied);
    final engine = await pumpTuner(
      tester,
      permission: permission,
      settings: FakeSettingsStore(consent: true),
    );
    expect(micMessage(tester), contains('needs the microphone'));
    expect(permission.requestCount, 0);

    await tapAndSettle(tester, const Key('tuner.micAction'));
    expect(permission.requestCount, 1);
    expect(engine.current.inputActive, isTrue);
  });

  testWidgets('a relaunch listens by itself, explains nothing, and can be paused', (tester) async {
    final permission = FakeMicrophonePermission(initial: MicrophonePermissionStatus.granted);
    final fakes = TunerFakes(permission: permission, settings: FakeSettingsStore(consent: true));
    // The very first frame, before the permission has been read.
    await tester.pumpWidget(
      ProviderScope(
        overrides: fakes.overrides,
        child: const MaterialApp(home: TunerScreen()),
      ),
    );
    expect(find.byKey(const Key('tuner.micMessage')), findsNothing);
    await tester.pump();
    expect(fakes.engine.current.inputActive, isTrue);

    await tapAndSettle(tester, const Key('tuner.listenToggle'));
    expect(fakes.engine.current.state, SessionState.stopped);
    expect(find.text('Listen'), findsOneWidget);

    await tapAndSettle(tester, const Key('tuner.listenToggle'));
    expect(fakes.engine.current.inputActive, isTrue);
    expect(permission.requestCount, 0);
  });

  testWidgets('a screen pushed over the tuner silences it, and popping it brings it back (L11)', (
    tester,
  ) async {
    final fakes = TunerFakes();
    await pumpScreen(tester, fakes);
    await tapAndSettle(tester, const Key('tuner.micAction'));
    fakes.engine.emitReading(reading(960, hz: 110));
    await tester.pump();
    expect(fakes.keepAwake.on, isTrue);

    final navigator = tester.state<NavigatorState>(find.byType(Navigator))
      ..push(MaterialPageRoute<void>(builder: (_) => const Text('elsewhere')));
    await tester.pumpAndSettle();
    expect(fakes.engine.current.state, SessionState.stopped);
    expect(fakes.keepAwake.on, isFalse, reason: 'the screen may sleep under another one');

    navigator.pop();
    await tester.pumpAndSettle();
    expect(fakes.engine.current.inputActive, isTrue);
  });

  testWidgets('coming back on the very frame that hid the tuner listens too', (tester) async {
    final fakes = TunerFakes();
    await pumpScreen(tester, fakes);
    await tapAndSettle(tester, const Key('tuner.micAction'));

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    // As the router's `go` does: a page replaces the last, which stays until the new one is in.
    void go(Widget page) =>
        navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => page));
    go(const Text('elsewhere'));
    for (var i = 0; i < 200 && fakes.engine.current.inputActive; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(fakes.engine.current.state, SessionState.stopped);

    // The old page is hidden but may not be disposed, and its controller with it.
    go(const TunerScreen());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(fakes.engine.current.inputActive, isTrue);
  });

  testWidgets('a bottom sheet over the tuner keeps it listening', (tester) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    await tapAndSettle(tester, const Key('tuner.micAction'));

    unawaited(
      showModalBottomSheet<void>(
        context: tester.element(find.byType(TunerScreen)),
        builder: (_) => const Text('controls'),
      ),
    );
    await tester.pumpAndSettle();
    expect(engine.current.inputActive, isTrue);

    Navigator.of(tester.element(find.text('controls'))).pop();
    await tester.pumpAndSettle();
    expect(engine.current.inputActive, isTrue);
  });

  testWidgets('an offstage tuner, as in a hidden shell branch, releases the microphone', (
    tester,
  ) async {
    final fakes = TunerFakes();
    final engine = fakes.engine;
    final ticking = ValueNotifier(true);
    addTearDown(ticking.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: fakes.overrides,
        child: MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: ticking,
            builder: (_, enabled, child) => TickerMode(enabled: enabled, child: child!),
            child: const TunerScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tapAndSettle(tester, const Key('tuner.micAction'));
    expect(engine.current.inputActive, isTrue);

    ticking.value = false;
    await tester.pump();
    await tester.pump();
    expect(engine.current.state, SessionState.stopped);

    ticking.value = true;
    await tester.pump();
    await tester.pump();
    expect(engine.current.inputActive, isTrue, reason: 'back in front');
  });

  testWidgets('leaving the tuner stops the stream and the tone', (tester) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    await tapAndSettle(tester, const Key('tuner.micAction'));
    await tapAndSettle(tester, const Key('tuner.testTone'));
    expect(engine.current.toneHz, 440);

    await tester.pumpWidget(const SizedBox());
    expect(engine.current.state, SessionState.stopped);

    engine.start(input: false); // the metronome, later
    expect(engine.current.toneHz, isNull, reason: 'the A4 must not be replayed');
  });

  testWidgets('the background releases the microphone; the foreground brings it back', (
    tester,
  ) async {
    final lifecycle = FakeAppLifecycle();
    final engine = await pumpTuner(
      tester,
      permission: FakeMicrophonePermission(),
      lifecycle: lifecycle,
    );
    await tapAndSettle(tester, const Key('tuner.micAction'));

    lifecycle
      ..set(AppLifecycleState.inactive)
      ..set(AppLifecycleState.hidden);
    await tester.pump();
    expect(engine.current.state, SessionState.stopped);

    lifecycle
      ..set(AppLifecycleState.inactive)
      ..set(AppLifecycleState.resumed);
    await tester.pump();
    expect(engine.current.inputActive, isTrue);
  });

  testWidgets('the test tone plays with the microphone refused, as the metronome must', (
    tester,
  ) async {
    final permission = FakeMicrophonePermission(onRequest: MicrophonePermissionStatus.denied);
    final engine = await pumpTuner(tester, permission: permission);
    await tapAndSettle(tester, const Key('tuner.micAction'));

    await tapAndSettle(tester, const Key('tuner.testTone'));
    expect(engine.current.state, SessionState.running);
    expect(engine.current.inputActive, isFalse);
    expect(engine.current.toneHz, 440);
    expect(find.text('Stop test tone'), findsOneWidget);

    await tapAndSettle(tester, const Key('tuner.testTone'));
    expect(engine.current.toneHz, isNull);
  });

  testWidgets('faults and route changes are shown, not swallowed', (tester) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    engine.emit(
      const SessionSnapshot(
        state: SessionState.running,
        sampleRate: 48000,
        rebuilds: 2,
        inputFault: AudioFault.deviceUnavailable,
        diagnostics: StreamDiagnostics(backend: 'fake'),
      ),
    );
    await tester.pump();
    expect(find.text('Microphone unavailable: deviceUnavailable'), findsOneWidget);
    expect(find.text('Audio route changed 2×'), findsOneWidget);
  });

  testWidgets('a permission request that is never answered leaves a way to ask again', (
    tester,
  ) async {
    final permission = _Unanswered();
    await pumpTuner(tester, permission: permission);
    await tapAndSettle(tester, const Key('tuner.micAction'));
    expect(find.byKey(const Key('tuner.micAction')), findsOneWidget);

    permission.answers = true;
    await tapAndSettle(tester, const Key('tuner.micAction'));
    expect(find.byKey(const Key('tuner.listenToggle')), findsOneWidget);
  });

  testWidgets('in production a failed stream says so, and starts again when asked', (tester) async {
    final engine = await pumpTuner(
      tester,
      permission: FakeMicrophonePermission(initial: MicrophonePermissionStatus.granted),
      settings: FakeSettingsStore(consent: true),
      diagnostics: false,
    );
    for (final (fault, says) in [
      (AudioFault.deviceUnavailable, 'did not come back'),
      (AudioFault.configurationUnsupported, 'refused the audio settings'),
      (AudioFault.internal, 'went wrong'),
    ]) {
      engine.emit(
        SessionSnapshot(
          state: SessionState.failed,
          sampleRate: 0,
          fault: fault,
          diagnostics: const StreamDiagnostics(backend: 'fake'),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(textOf(tester, 'tuner.fault'), contains(says));
      await tapAndSettle(tester, const Key('tuner.retryMic'));
      expect(engine.current.inputActive, isTrue);
      expect(find.byKey(const Key('tuner.fault')), findsNothing);
    }
  });

  testWidgets('a microphone fault with the permission granted offers a retry', (tester) async {
    final engine = await pumpTuner(
      tester,
      permission: FakeMicrophonePermission(),
      engine: FakeAudioEngine(microphoneWorks: false),
    );
    await tapAndSettle(tester, const Key('tuner.micAction'));
    expect(engine.current.inputFault, AudioFault.deviceUnavailable);

    engine.microphoneWorks = true;
    await tapAndSettle(tester, const Key('tuner.retryMic'));
    expect(engine.current.inputActive, isTrue);
    expect(find.byKey(const Key('tuner.retryMic')), findsNothing);
  });

  test('cents carry their sign, and zero has none', () {
    expect(centsText(null), '');
    expect(centsText(4.25), '+4.3 cents');
    expect(centsText(-4.25), '−4.3 cents');
    expect(centsText(-0.04), '0.0 cents');
    expect(centsText(49.96), '+50.0 cents');
  });
}

/// A system whose permission dialog went away without an answer, until [answers].
class _Unanswered extends FakeMicrophonePermission {
  bool answers = false;

  @override
  Future<MicrophonePermissionStatus> request() =>
      answers ? super.request() : Completer<MicrophonePermissionStatus>().future;
}
