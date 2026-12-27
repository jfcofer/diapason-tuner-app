import 'dart:async';

import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:core_ui/core_ui.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:feature_tuner/src/note_block.dart';
import 'package:feature_tuner/testing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The screen over [fakes]: no native library, no platform channel.
Future<void> pumpScreen(WidgetTester tester, TunerFakes fakes) async {
  await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const _App()));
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

/// The app around the screen, in the app's theme.
class _App extends StatelessWidget {
  const new({this.child = const TunerScreen()});

  final Widget child;

  @override
  Widget build(BuildContext context) => MaterialApp(theme: DiapasonTheme.dark(), home: child);
}

/// Lets every transition end. A listening string never holds still, so `pumpAndSettle` would not return.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Opens the engine's panel, as the dev flavour has it.
Future<void> openPanel(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('tuner.diagnostics')));
  await settle(tester);
}

StrobeLook lookOn(WidgetTester tester) => tester.widget<StrobeArc>(find.byType(StrobeArc)).look;

/// The note on the screen, such as F#2. Empty while none is shown.
String noteOn(WidgetTester tester) {
  final glyph = tester.widgetList<NoteGlyph>(find.byKey(const Key('tuner.note'))).firstOrNull;
  final shown = tester
      .widgetList<AnimatedOpacity>(
        find.ancestor(of: find.byType(NoteGlyph), matching: find.byType(AnimatedOpacity)),
      )
      .firstOrNull;
  if (glyph == null || shown?.opacity == 0) return '';
  return '${glyph.letter}${glyph.sharp ? '#' : ''}${glyph.octave ?? ''}';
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
    await openPanel(tester);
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
    await openPanel(tester);
    expect(find.textContaining('Microphone: silence'), findsOneWidget);
  });

  testWidgets('a note shows in the frame that has it, with its cents and what to do', (
    tester,
  ) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    expect(lookOn(tester), StrobeLook.off);
    expect(find.byKey(const Key('tuner.status')), findsNothing, reason: 'the prompt is there');
    await tapAndSettle(tester, const Key('tuner.micAction'));

    Future<void> hear(TunerReading reading) async {
      engine.emitReading(reading);
      await tester.pump();
      await tester.pump();
    }

    await hear(reading(960));
    expect(textOf(tester, 'tuner.status'), 'Listening. Play a string.');
    expect(noteOn(tester), '');
    expect(lookOn(tester), StrobeLook.listening);

    await hear(const TunerReading(epoch: 1, end: 1920, sampleRate: 48000, playing: true));
    expect(textOf(tester, 'tuner.status'), 'Finding the note…');
    expect(lookOn(tester), StrobeLook.struck);

    await hear(reading(2880, hz: 82, octaveKnown: false));
    expect(noteOn(tester), 'E', reason: 'the octave is not known yet');
    expect(textOf(tester, 'note.cents'), '−9 cents');
    expect(textOf(tester, 'tuner.advice'), 'Flat: tune up');
    expect(lookOn(tester), StrobeLook.turning);

    await hear(reading(3840, hz: 82.4));
    expect(noteOn(tester), 'E2');
    expect(textOf(tester, 'tuner.advice'), 'In tune');

    await hear(reading(4800, hz: 82.4, locked: true));
    expect(textOf(tester, 'tuner.advice'), 'In tune, steady');
    expect(lookOn(tester), StrobeLook.locked);

    await hear(reading(5760, hz: 93.2));
    expect(noteOn(tester), 'F#2');
    expect(textOf(tester, 'tuner.advice'), 'Sharp: tune down');

    await tapAndSettle(tester, const Key('tuner.listenToggle'));
    expect(noteOn(tester), '', reason: 'no note outlives the microphone');
    expect(textOf(tester, 'tuner.status'), 'Not listening');
    expect(lookOn(tester), StrobeLook.off);
  });

  testWidgets('after a note the strobe waits for another, then the string comes back and rests', (
    tester,
  ) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    await tapAndSettle(tester, const Key('tuner.micAction'));
    Future<StrobeLook> lookAt(double seconds, {double? hz}) async {
      engine.emitReading(reading((seconds * 48000).round(), hz: hz));
      await tester.pump();
      await tester.pump();
      return lookOn(tester);
    }

    expect(await lookAt(1, hz: 110), StrobeLook.turning);
    expect(await lookAt(1.5), StrobeLook.waiting);
    expect(await lookAt(3.9), StrobeLook.waiting);
    expect(await lookAt(4.1), StrobeLook.listening);
    expect(await lookAt(61.5), StrobeLook.resting);
    // As long as a string rings on.
    for (var i = 0; i < 4; i++) {
      await settle(tester);
    }
    expect(tester.hasRunningAnimations, isFalse, reason: 'nobody plays: no frame is drawn');
    expect(await lookAt(62, hz: 110), StrobeLook.turning);
  });

  testWidgets('a paused tuner draws no frame', (tester) async {
    await pumpTuner(tester, permission: FakeMicrophonePermission());
    await tapAndSettle(tester, const Key('tuner.micAction'));
    await settle(tester);
    expect(tester.hasRunningAnimations, isTrue);
    await tapAndSettle(tester, const Key('tuner.listenToggle'));
    await settle(tester);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a screen reader hears the note once it has settled, and seldom', (tester) async {
    final semantics = tester.ensureSemantics();
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    await tapAndSettle(tester, const Key('tuner.micAction'));
    Future<String> saidAt(double seconds, {double? hz, bool locked = false}) async {
      engine.emitReading(reading((seconds * 48000).round(), hz: hz, locked: locked));
      await tester.pump();
      await tester.pump();
      final node = tester.getSemantics(find.byKey(const Key('tuner.said')));
      expect(node, isSemantics(isLiveRegion: true));
      return node.label;
    }

    expect(await saidAt(1), 'Listening. Play a string.');
    expect(await saidAt(1.1, hz: 82), '', reason: 'an attack is still moving');
    expect(await saidAt(1.6, hz: 82), 'E 2, 9 cents flat');
    expect(await saidAt(1.8, hz: 82.2), 'E 2, 9 cents flat', reason: 'not a stream of numbers');
    expect(await saidAt(3.7, hz: 82.2), 'E 2, 4 cents flat');
    expect(await saidAt(6, hz: 82.41, locked: true), 'E 2, in tune');
    expect(await saidAt(7), 'Listening. Play a string.');
    expect(await saidAt(8, hz: 93.2), '');
    expect(await saidAt(8.5, hz: 93.2), 'F sharp 2, 13 cents sharp');
    semantics.dispose();
  });

  for (final (name, size, scale) in const [
    ('a small phone', Size(320, 568), 1.0),
    ('a small phone with the largest text', Size(320, 568), 2.0),
    ('a phone', Size(393, 851), 1.0),
    ('a phone on its side', Size(851, 393), 1.0),
    ('a small phone on its side, with the largest text', Size(568, 320), 2.0),
    ('a tablet', Size(1024, 768), 1.0),
  ]) {
    testWidgets('it fits, reads and can be tapped on $name', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      final engine = await pumpTuner(
        tester,
        permission: FakeMicrophonePermission(),
        diagnostics: false,
      );
      Future<void> check() async {
        await settle(tester);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      await check();
      await tester.ensureVisible(find.byKey(const Key('tuner.micAction')));
      await tapAndSettle(tester, const Key('tuner.micAction'));
      await check();
      final button = tester.getRect(find.byKey(const Key('tuner.listenToggle')));
      expect(button.center.dx, closeTo(size.width / 2, 1));
      final state = tester.getRect(find.byKey(const Key('tuner.status')));
      expect(state.center.dy / size.height, closeTo(0.5, 0.08), reason: 'the middle of the screen');
      expect(state.overlaps(button), isFalse);
      for (final locked in [false, true]) {
        engine.emitReading(reading(locked ? 60000 : 48000, hz: 93.2, locked: locked));
        await check();
        final letter = tester.getRect(find.byKey(const Key('note.letter')));
        expect(letter.height, greaterThan(40));
        expect((Offset.zero & size).contains(letter.bottomRight), isTrue);
        expect(
          tester
              .getRect(find.byKey(const Key('tuner.advice')))
              .overlaps(tester.getRect(find.byKey(const Key('tuner.listenToggle')))),
          isFalse,
        );
      }
      semantics.dispose();
    });
  }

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
    await openPanel(tester);
    expect(
      find.text('Preset: voiceRecognition requested, voiceRecognition obtained'),
      findsOneWidget,
    );
  });

  testWidgets('with diagnostics on, the callback budget and the buffer are shown', (tester) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    await openPanel(tester);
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
    await settle(tester);
    expect(find.text('Callback: worst 3000 µs, 15.0 % of a burst'), findsOneWidget);
    expect(find.text('Buffer: 1920 of 7680 frames, 512 input frames shed'), findsOneWidget);
  });

  testWidgets('with diagnostics on, what the analysis missed is shown', (tester) async {
    final engine = await pumpTuner(tester, permission: FakeMicrophonePermission());
    await tapAndSettle(tester, const Key('tuner.micAction'));
    await openPanel(tester);
    expect(find.text('Analysis: running, 0 blocks dropped'), findsOneWidget);

    engine.emit(engine.current.copyWith(diagnostics: const StreamDiagnostics(backend: 'fake')));
    await settle(tester);
    expect(find.text('Analysis: not at this sample rate'), findsOneWidget);
  });

  testWidgets('without diagnostics, nothing of the engine shows but the note', (tester) async {
    await pumpTuner(tester, permission: FakeMicrophonePermission(), diagnostics: false);
    await tapAndSettle(tester, const Key('tuner.micAction'));
    final shown = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data);
    expect(shown, unorderedEquals(['Listening. Play a string.', 'Pause listening']));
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
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const _App()));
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
    await settle(tester);
    expect(fakes.engine.current.state, SessionState.stopped);
    expect(fakes.keepAwake.on, isFalse, reason: 'the screen may sleep under another one');

    navigator.pop();
    await settle(tester);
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

    showModalBottomSheet<void>(
      context: tester.element(find.byType(TunerScreen)),
      builder: (_) => const Text('controls'),
    );
    await settle(tester);
    expect(engine.current.inputActive, isTrue);

    Navigator.of(tester.element(find.text('controls'))).pop();
    await settle(tester);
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
        child: _App(
          child: ValueListenableBuilder<bool>(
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
    await openPanel(tester);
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

    await openPanel(tester);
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
    await openPanel(tester);
    engine.emit(
      const SessionSnapshot(
        state: SessionState.running,
        sampleRate: 48000,
        rebuilds: 2,
        inputFault: AudioFault.deviceUnavailable,
        diagnostics: StreamDiagnostics(backend: 'fake'),
      ),
    );
    await settle(tester);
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

  test('the state in words has something for each one', () {
    expect(stateText(const Heard()), 'Not listening');
    expect(stateText(const Heard(microphone: Microphone.reopening)), contains('Reconnecting'));
    expect(stateText(const Heard(microphone: Microphone.unusable)), contains('cannot use'));
  });
}

/// A system whose permission dialog went away without an answer, until [answers].
class _Unanswered extends FakeMicrophonePermission {
  bool answers = false;

  @override
  Future<MicrophonePermissionStatus> request() =>
      answers ? super.request() : Completer<MicrophonePermissionStatus>().future;
}
