import 'dart:async';

import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:fake_async/fake_async.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:feature_tuner/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The controller over fakes, kept alive by a listener as the screen keeps it alive.
class Harness {
  new({
    MicrophonePermissionStatus initial = MicrophonePermissionStatus.notDetermined,
    MicrophonePermissionStatus onRequest = MicrophonePermissionStatus.granted,
    FakeSettingsStore? settings,
  }) : fakes = TunerFakes(
         permission: FakeMicrophonePermission(initial: initial, onRequest: onRequest),
         settings: settings,
       );

  final TunerFakes fakes;

  late final ProviderContainer container = ProviderContainer(overrides: fakes.overrides);
  late ProviderSubscription<TunerState> _screen;

  /// Open the tuner's screen, as the router does.
  void open() => _screen = container.listen(tunerControllerProvider, (_, _) {});

  /// Leave it for another route, which disposes the controller.
  void leave(FakeAsync async) {
    _screen.close();
    async
      ..flushMicrotasks()
      ..elapse(Duration.zero);
  }

  FakeAudioEngine get engine => fakes.engine;
  FakeMicrophonePermission get permission => fakes.permission;
  FakeAppLifecycle get lifecycle => fakes.lifecycle;
  TunerController get controller => container.read(tunerControllerProvider.notifier);
  TunerState get state => container.read(tunerControllerProvider);
  SessionSnapshot get session => engine.current;

  void background(FakeAsync async) {
    lifecycle
      ..set(AppLifecycleState.inactive)
      ..set(AppLifecycleState.hidden)
      ..set(AppLifecycleState.paused);
    async.flushMicrotasks();
  }

  void foreground(FakeAsync async) {
    lifecycle
      ..set(AppLifecycleState.hidden)
      ..set(AppLifecycleState.inactive)
      ..set(AppLifecycleState.resumed);
    async.flushMicrotasks();
  }
}

/// Runs [body] on virtual time with a fresh [Harness], disposing it afterwards.
void withTuner(
  void Function(Harness tuner, FakeAsync async) body, {
  MicrophonePermissionStatus initial = MicrophonePermissionStatus.notDetermined,
  MicrophonePermissionStatus onRequest = MicrophonePermissionStatus.granted,
  bool consented = false,
}) => fakeAsync((async) {
  final tuner = Harness(
    initial: initial,
    onRequest: onRequest,
    settings: FakeSettingsStore(consent: consented),
  )..open();
  async.flushMicrotasks();
  body(tuner, async);
  tuner.container.dispose();
  async.flushMicrotasks();
});

void main() {
  test('the background releases the microphone, and the foreground restores it (L1, L2)', () {
    withTuner((tuner, async) {
      unawaited(tuner.controller.listen());
      async.flushMicrotasks();
      expect(tuner.session.inputActive, isTrue);

      tuner.background(async);
      expect(tuner.session.state, SessionState.stopped);
      expect(tuner.state.listening.wanted, isTrue, reason: 'the wish outlives the background');

      tuner.foreground(async);
      expect(tuner.session.inputActive, isTrue);
    });
  });

  group('listening by itself (docs/adr/0036)', () {
    test('the first run waits for the user, whatever the permission says', () {
      for (final initial in MicrophonePermissionStatus.values) {
        withTuner((tuner, async) {
          expect(tuner.session.state, SessionState.stopped, reason: '$initial');
          expect(tuner.permission.requestCount, 0);
          expect(tuner.fakes.settings.consent, isFalse);
        }, initial: initial);
      }
    });

    test('asking to listen is the consent, and it is stored even if the system refuses', () {
      withTuner((tuner, async) {
        unawaited(tuner.controller.listen());
        async.flushMicrotasks();
        expect(tuner.fakes.settings.consent, isTrue);
        expect(tuner.session.state, SessionState.stopped);
      }, onRequest: MicrophonePermissionStatus.denied);
    });

    test('a later launch listens with no tap', () {
      withTuner(
        (tuner, async) {
          expect(tuner.session.inputActive, isTrue);
          expect(tuner.permission.requestCount, 0);
        },
        initial: MicrophonePermissionStatus.granted,
        consented: true,
      );
    });

    test('a later launch in the background waits for the foreground', () {
      fakeAsync((async) {
        final tuner = Harness(
          initial: MicrophonePermissionStatus.granted,
          settings: FakeSettingsStore(consent: true),
        );
        tuner.lifecycle.set(AppLifecycleState.paused);
        tuner.open();
        async.flushMicrotasks();
        expect(tuner.session.state, SessionState.stopped);
        tuner.foreground(async);
        expect(tuner.session.inputActive, isTrue);
        tuner.container.dispose();
      });
    });

    test('a refusal never prompts again by itself, and shows how to recover', () {
      for (final refusal in [
        MicrophonePermissionStatus.denied,
        MicrophonePermissionStatus.permanentlyDenied,
      ]) {
        withTuner(
          (tuner, async) {
            tuner
              ..background(async)
              ..foreground(async);
            expect(tuner.permission.requestCount, 0);
            expect(tuner.state.permission, refusal);
            expect(tuner.session.state, SessionState.stopped);
          },
          initial: refusal,
          consented: true,
        );
      }
    });

    test('a pause holds across the background, and across leaving the screen', () {
      withTuner(
        (tuner, async) {
          tuner.controller.pause();
          expect(tuner.session.state, SessionState.stopped);

          tuner
            ..background(async)
            ..foreground(async);
          expect(tuner.session.state, SessionState.stopped);

          tuner.controller
            ..setVisible(screen: #page, visible: false)
            ..setVisible(screen: #page, visible: true);
          expect(tuner.session.state, SessionState.stopped);

          tuner
            ..leave(async)
            ..open();
          async.flushMicrotasks();
          expect(tuner.state.listening.paused, isTrue);
          expect(tuner.session.state, SessionState.stopped);

          unawaited(tuner.controller.listen());
          async.flushMicrotasks();
          expect(tuner.session.inputActive, isTrue);
        },
        initial: MicrophonePermissionStatus.granted,
        consented: true,
      );
    });

    test('a pause ends with the run: the next launch listens', () {
      final settings = FakeSettingsStore(consent: true);
      fakeAsync((async) {
        for (var launch = 0; launch < 2; launch++) {
          final tuner = Harness(initial: MicrophonePermissionStatus.granted, settings: settings)
            ..open();
          async.flushMicrotasks();
          expect(tuner.session.inputActive, isTrue, reason: 'launch $launch');
          tuner.controller.pause();
          tuner.container.dispose();
          async.flushMicrotasks();
        }
      });
    });

    test('leaving the screen and coming back listens again', () {
      withTuner(
        (tuner, async) {
          tuner.leave(async);
          expect(tuner.session.state, SessionState.stopped);
          tuner.open();
          async.flushMicrotasks();
          expect(tuner.session.inputActive, isTrue);
        },
        initial: MicrophonePermissionStatus.granted,
        consented: true,
      );
    });
  });

  test('the foreground does not start a tuner nobody asked to listen', () {
    withTuner((tuner, async) {
      tuner
        ..background(async)
        ..foreground(async);
      expect(tuner.session.state, SessionState.stopped);
    }, initial: MicrophonePermissionStatus.granted);
  });

  test('an inactive app keeps listening: the permission dialog and the shade do that', () {
    withTuner((tuner, async) {
      unawaited(tuner.controller.listen());
      async.flushMicrotasks();

      tuner.lifecycle.set(AppLifecycleState.inactive);
      async.flushMicrotasks();
      expect(tuner.session.inputActive, isTrue);

      tuner.lifecycle.set(AppLifecycleState.resumed);
      async.flushMicrotasks();
      expect(tuner.session.inputActive, isTrue);
    });
  });

  test('a permission revoked while away is read on return: no microphone, recovery shown', () {
    withTuner((tuner, async) {
      unawaited(tuner.controller.listen());
      async.flushMicrotasks();

      tuner.background(async);
      tuner.permission.current = MicrophonePermissionStatus.permanentlyDenied;
      tuner.foreground(async);

      expect(tuner.session.state, SessionState.stopped);
      expect(tuner.state.permission, MicrophonePermissionStatus.permanentlyDenied);
    });
  });

  test('a grant made in Settings after a refusal starts listening on return', () {
    withTuner((tuner, async) {
      unawaited(tuner.controller.listen());
      async.flushMicrotasks();
      expect(tuner.session.state, SessionState.stopped);

      unawaited(tuner.controller.openSettings());
      tuner.background(async);
      tuner.permission.current = MicrophonePermissionStatus.granted;
      tuner.foreground(async);

      expect(tuner.state.permission, MicrophonePermissionStatus.granted);
      expect(tuner.session.inputActive, isTrue);
    }, initial: MicrophonePermissionStatus.permanentlyDenied);
  });

  test('off screen nothing runs; back on it the tuner listens and the tone does not play', () {
    withTuner((tuner, async) {
      unawaited(tuner.controller.listen());
      tuner.controller.toggleTestTone();
      async.flushMicrotasks();

      tuner.controller.setVisible(screen: #page, visible: false);
      expect(tuner.session.state, SessionState.stopped);
      expect(tuner.state.toneWanted, isFalse);

      tuner.controller.setVisible(screen: #page, visible: true);
      expect(tuner.session.inputActive, isTrue);
      expect(tuner.session.toneHz, isNull);
    });
  });

  test('the tuner listens while any of its pages is on screen, whichever reports last', () {
    withTuner(
      (tuner, async) {
        // Back at once: the page leaving is hidden only after the new one has come.
        tuner.controller
          ..setVisible(screen: #leaving, visible: true)
          ..setVisible(screen: #arriving, visible: true)
          ..setVisible(screen: #leaving, visible: false);
        expect(tuner.session.inputActive, isTrue);
        tuner.controller.setVisible(screen: #arriving, visible: false);
        expect(tuner.session.state, SessionState.stopped);
        // A new page, over a controller that every other page has left.
        tuner.controller.setVisible(screen: #next, visible: true);
        expect(tuner.session.inputActive, isTrue);
      },
      initial: MicrophonePermissionStatus.granted,
      consented: true,
    );
  });

  test('an answer that arrives off screen opens nothing until the tuner is back', () {
    withTuner((tuner, async) {
      unawaited(tuner.controller.listen()); // the dialog is up
      tuner.controller.setVisible(screen: #page, visible: false);
      async.flushMicrotasks(); // then answered
      expect(tuner.session.state, SessionState.stopped);

      tuner.controller.setVisible(screen: #page, visible: true);
      expect(tuner.session.inputActive, isTrue);
    });
  });

  test('a return to the foreground that is already over does not reopen the microphone', () {
    withTuner((tuner, async) {
      unawaited(tuner.controller.listen());
      async.flushMicrotasks();

      tuner.lifecycle
        ..set(AppLifecycleState.hidden)
        ..set(AppLifecycleState.resumed) // the permission is being read again…
        ..set(AppLifecycleState.hidden); // …when the app leaves once more
      async.flushMicrotasks();

      expect(tuner.session.state, SessionState.stopped);
    });
  });

  test('the tone plays without the microphone and survives the background', () {
    withTuner((tuner, async) {
      tuner.controller.toggleTestTone();
      expect(tuner.session.state, SessionState.running);
      expect(tuner.session.inputActive, isFalse);
      expect(tuner.session.toneHz, 440);

      tuner.background(async);
      expect(tuner.session.state, SessionState.stopped);

      tuner.foreground(async);
      expect(tuner.session.toneHz, 440);
      expect(tuner.session.inputActive, isFalse);
    });
  });

  test('stopping listening with the tone on keeps the output and drops the microphone', () {
    withTuner((tuner, async) {
      unawaited(tuner.controller.listen());
      tuner.controller.toggleTestTone();
      async.flushMicrotasks();
      expect(tuner.session.inputActive, isTrue);

      tuner.controller.pause();
      expect(tuner.session.state, SessionState.running);
      expect(tuner.session.inputActive, isFalse);
      expect(tuner.session.toneHz, 440);
    });
  });

  test('disposal stops the stream and the tone, so nothing replays it later', () {
    fakeAsync((async) {
      final tuner = Harness()..open();
      unawaited(tuner.controller.listen());
      tuner.controller.toggleTestTone();
      async.flushMicrotasks();

      tuner.container.dispose();
      async.flushMicrotasks();
      expect(tuner.session.state, SessionState.stopped);

      tuner.engine.start(input: false);
      expect(tuner.session.toneHz, isNull);
    });
  });

  test('a refused microphone is told to the engine on every read', () {
    withTuner((tuner, async) {
      tuner.engine.start(input: true);
      expect(tuner.session.inputFault, AudioFault.permissionDenied);
    }, initial: MicrophonePermissionStatus.denied);
  });
}
