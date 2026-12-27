// The tuner's rows of the lifecycle matrix (docs/PLATFORM_AUDIO.md §5) that patrol can drive: the
// app as it ships, the real engine, and the OS pressing Home and recents. Test names carry the
// matrix IDs, which `docs-check` matches against the matrix. Run through
// `just test-integration-android`; `just mic-clients` shows what the OS itself sees.
//
// Each test starts from cleared app data (docs/adr/0026), so the microphone is undecided and the
// test answers the dialog. Every wait is bounded by snapshots or a timeout, never a measured time
// (docs/TESTING.md §4).
import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:diapason/app.dart';
import 'package:diapason/bootstrap.dart';
import 'package:diapason/router.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

/// A listening string never holds still, so the screen never settles: pump, never settle.
const _config = PatrolTesterConfig(printLogs: true, settlePolicy: SettlePolicy.noSettle);

/// Generous: a stream reopens in well under a second, and this only bounds a broken run.
const _deadline = Duration(seconds: 10);

void main() {
  patrolTest('L1 L2: Home releases the microphone, and reopening listens again', config: _config, (
    $,
  ) async {
    final engine = await _listening($);

    await $.platform.mobile.pressHome();
    await _until(engine, 'the stream stops in the background', (s) => !s.inputActive);

    await $.platform.mobile.openApp();
    await _until(engine, 'listening resumes in the foreground', (s) => s.inputActive);
  });

  patrolTest(
    'L1 L2: recents release the microphone, and reopening listens again',
    config: _config,
    ($) async {
      final engine = await _listening($);

      await $.platform.mobile.pressRecentApps();
      await _until(engine, 'the stream stops behind recents', (s) => !s.inputActive);

      await $.platform.mobile.openApp();
      await _until(engine, 'listening resumes in the foreground', (s) => s.inputActive);
    },
  );

  patrolTest(
    'L11: leaving the tuner releases the microphone, and returning listens again unless paused',
    config: _config,
    ($) async {
      final engine = await _listening($);

      await _leave($, engine);
      appRouter.go(const TunerRoute().location);
      await $.pump();
      await _until(engine, 'the tuner listens again', (s) => s.inputActive);

      await $(const Key('tuner.listenToggle')).tap();
      await _until(engine, 'the pause stops the stream', (s) => s.state == SessionState.stopped);
      appRouter.go(const MetronomeRoute().location);
      await $.pump();
      appRouter.go(const TunerRoute().location);
      await $.pump();
      await _staysSilent(engine);
      await $.platform.mobile.pressHome();
      await $.platform.mobile.openApp();
      await _staysSilent(engine);

      // A new launch: the same phone, and what the app stored on it. The engine is the first one's, as
      // a process has only one.
      await $.pumpWidget(const SizedBox());
      await $.pumpWidget(
        ProviderScope(
          overrides: await diapasonOverrides(engine: engine),
          child: const DiapasonApp(),
        ),
      );
      await _until(engine, 'a new launch listens with no tap', (s) => s.inputActive);
      expect($(const Key('tuner.micAction')), findsNothing);
    },
  );
}

/// Go to another screen, and see the microphone released.
Future<void> _leave(PatrolIntegrationTester $, AudioEngine engine) async {
  appRouter.go(const MetronomeRoute().location);
  await $.pump();
  await _until(engine, 'the stream stops off the tuner', (s) => s.state == SessionState.stopped);
}

/// Asks for about half a second of snapshots, counted rather than timed: none may open the microphone. A
/// stopped session tells of itself only when asked, here with a command that changes nothing.
Future<void> _staysSilent(AudioEngine engine) async {
  for (var i = 0; i < 15; i++) {
    final next = engine.snapshots.skip(1).first.timeout(_deadline);
    engine.stopTone();
    expect((await next).inputActive, isFalse, reason: 'a paused tuner listened');
  }
}

/// The app as it ships, listening, with the microphone allowed through the real dialog.
Future<AudioEngine> _listening(PatrolIntegrationTester $) async {
  final engine = AudioEngine(capabilities: await PlatformAudioCapabilities().read());
  await $.pumpWidget(
    ProviderScope(
      overrides: await diapasonOverrides(engine: engine),
      child: const DiapasonApp(),
    ),
  );
  await $(const Key('tuner.micAction')).tap();
  expect(
    await $.platform.mobile.isPermissionDialogVisible(timeout: _deadline),
    isTrue,
    reason: 'no microphone dialog: was the app data cleared before this test (clearPackageData)?',
  );
  await $.platform.mobile.grantPermissionWhenInUse();
  await _until(engine, 'the microphone opens once allowed', (s) => s.inputActive);
  return engine;
}

/// Waits for the first snapshot that satisfies [done], failing with [what] after [_deadline].
Future<void> _until(AudioEngine engine, String what, bool Function(SessionSnapshot) done) async {
  final reached = await engine.snapshots
      .firstWhere(done)
      .then((_) => true)
      .timeout(_deadline, onTimeout: () => false);
  expect(reached, isTrue, reason: 'timed out waiting until $what');
}
