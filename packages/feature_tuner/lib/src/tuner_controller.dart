import 'dart:async';

import 'package:audio_engine/audio_engine.dart';
import 'package:core_platform/core_platform.dart';
import 'package:feature_tuner/src/listening_choice.dart';
import 'package:feature_tuner/src/listening_policy.dart';
import 'package:feature_tuner/src/platform_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'tuner_controller.g.dart';

/// What the tuner knows and what the user asked of it.
///
/// Whether the microphone is actually open is the engine's to say, in the session snapshot.
@immutable
final class TunerState {
  /// Creates a state.
  const new({
    required this.listening,
    this.permission,
    this.launching = false,
    this.toneWanted = false,
  });

  /// Whether the user wants the tuner to listen. A refusal does not change it, so a grant made in
  /// Settings starts listening on the way back.
  final ListeningChoice listening;

  /// The microphone permission as last read. `null` until it has been, and while it is refused but the
  /// user has never asked to listen: Android says "refused" of a permission nobody has asked for yet.
  final MicrophonePermissionStatus? permission;

  /// The permission is being read for the first time and nobody has been asked anything: a moment with
  /// nothing to show yet.
  final bool launching;

  /// The user started the development A4 tone.
  final bool toneWanted;

  /// A copy with the given fields replaced.
  TunerState copyWith({
    ListeningChoice? listening,
    MicrophonePermissionStatus? permission,
    bool? launching,
    bool? toneWanted,
  }) => TunerState(
    listening: listening ?? this.listening,
    permission: permission ?? this.permission,
    launching: launching ?? this.launching,
    toneWanted: toneWanted ?? this.toneWanted,
  );

  @override
  bool operator ==(Object other) =>
      other is TunerState &&
      other.listening == listening &&
      other.permission == permission &&
      other.launching == launching &&
      other.toneWanted == toneWanted;

  @override
  int get hashCode => Object.hash(listening, permission, launching, toneWanted);
}

/// The tuner's control flow: permission first, then the stream (`docs/PLATFORM_AUDIO.md` §2), and
/// the stream only while the tuner is in front of the user (§5).
///
/// It owns what the user asked for, and after every change hands [engineTarget] that, the
/// permission, the app's lifecycle and the screen's visibility, then moves the engine to the
/// target. Disposing it (leaving the tuner) stops everything it started.
@riverpod
class TunerController extends _$TunerController {
  late EngineHandle _engine;
  var _foreground = true;

  /// Every tuner page alive that has said whether it is on screen. During a transition there are two.
  final _screens = <Object, bool>{};
  EngineTarget _applied = EngineTarget.stopped;
  var _toneSent = false;

  /// The user has answered for the permission, or is being asked: fresher news than any read.
  var _asked = false;

  @override
  TunerState build() {
    // Captured now: `ref` cannot be used once disposal has begun, which is when it is needed most.
    _engine = ref.read(engineHandleProvider);
    final lifecycle = ref.read(appLifecycleProvider);
    // A rebuilt notifier starts from nothing sent, like a new one.
    _foreground = _isForeground(lifecycle.current);
    _screens.clear();
    _applied = EngineTarget.stopped;
    _toneSent = false;
    _asked = false;
    final subscription = lifecycle.changes.listen(_onLifecycle);
    ref.onDispose(() {
      unawaited(subscription.cancel());
      _release();
    });
    unawaited(_readPermission());
    return TunerState(listening: ref.read(listeningProvider), launching: true);
  }

  /// The user asked to listen. Ask for the microphone if needed, tell the engine the answer, then
  /// listen if granted. Without it, no stream is opened for the tuner's sake: the screen shows how to
  /// recover instead.
  Future<void> listen() async {
    _asked = true;
    ref.read(listeningProvider.notifier).ask();
    state = state.copyWith(listening: ref.read(listeningProvider), launching: false);
    final permission = ref.read(microphonePermissionProvider);
    var status = await permission.status();
    if (status != MicrophonePermissionStatus.granted &&
        status != MicrophonePermissionStatus.permanentlyDenied) {
      status = await permission.request();
    }
    if (!ref.mounted) return;
    _follow(status);
  }

  /// Stop listening and release the microphone, until the user asks again or the app starts anew.
  void pause() {
    ref.read(listeningProvider.notifier).pause();
    state = state.copyWith(listening: ref.read(listeningProvider));
    _apply();
  }

  /// Start again what the engine reported it could not run: a device that was busy or briefly gone may
  /// be back.
  void retry() {
    if (_applied != EngineTarget.stopped) {
      _engine.start(input: _applied == EngineTarget.duplex);
    }
  }

  /// Open the system settings, the only way back from a permanent refusal.
  Future<void> openSettings() => ref.read(microphonePermissionProvider).openSettings();

  /// Development aid until the tuner UI lands (M3): a 440 Hz tone proves the output path, and it
  /// works with the microphone refused, as the metronome must.
  void toggleTestTone() {
    state = state.copyWith(toneWanted: !state.toneWanted);
    _apply();
  }

  /// Whether [screen], one of the tuner's pages, is on screen, as its `TunerVisibility` sees it. With
  /// none of them there nothing listens; with one back, the tuner listens again unless the user paused
  /// it (`docs/PLATFORM_AUDIO.md` §5, L11).
  void setVisible({required Object screen, required bool visible}) {
    _screens[screen] = visible;
    if (!_visible && state.toneWanted) state = state.copyWith(toneWanted: false);
    _apply();
  }

  /// Until a page has reported, the one that built this controller is taken to be in front.
  bool get _visible => _screens.isEmpty || _screens.values.any((visible) => visible);

  /// The permission when the tuner opens, read without prompting: a tuner the user has agreed to
  /// starts listening here.
  Future<void> _readPermission() async {
    final status = await ref.read(microphonePermissionProvider).status();
    if (!ref.mounted || _asked) return;
    _follow(status);
  }

  /// Tell the engine what the permission is, which it cannot find out by itself (`docs/adr/0024`), and
  /// act on it.
  void _follow(MicrophonePermissionStatus status) {
    _engine.setMicrophoneAccess(granted: status == MicrophonePermissionStatus.granted);
    final settled =
        status == MicrophonePermissionStatus.granted ||
        status == MicrophonePermissionStatus.permanentlyDenied;
    // Refused, with nobody ever asked, only means that it still has to be explained.
    state = state.copyWith(
      permission: settled || state.listening.consented ? status : null,
      launching: false,
    );
    _apply();
  }

  void _onLifecycle(AppLifecycleState lifecycle) {
    final foreground = _isForeground(lifecycle);
    // From inactive to resumed is the permission dialog or the notification shade closing.
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground) {
      unawaited(_returnToForeground());
    } else {
      _apply();
    }
  }

  /// Back in front: the permission may have changed in Settings meanwhile, so read it before
  /// resuming (`docs/PLATFORM_AUDIO.md` §5).
  Future<void> _returnToForeground() async {
    final status = await ref.read(microphonePermissionProvider).status();
    if (!ref.mounted || !_foreground) return;
    _follow(status);
  }

  /// Move the engine to the policy's target, sending only what changed.
  void _apply() {
    if (state.toneWanted != _toneSent) {
      _toneSent = state.toneWanted;
      if (_toneSent) {
        _engine.startTone(frequencyHz: 440, amplitude: 0.2);
      } else {
        _engine.stopTone();
      }
    }
    final target = engineTarget(
      listenWanted: state.listening.wanted,
      toneWanted: state.toneWanted,
      granted: state.permission == MicrophonePermissionStatus.granted,
      foreground: _foreground,
      visible: _visible,
    );
    if (target == _applied) return;
    _applied = target;
    switch (target) {
      case EngineTarget.stopped:
        _engine.stop();
      case EngineTarget.outputOnly:
        _engine.start(input: false);
      case EngineTarget.duplex:
        _engine.start(input: true);
    }
  }

  /// Leaving the tuner. The session keeps a tone across a stop and replays it on the next start
  /// (`docs/adr/0022`), so the tone is stopped first: the metronome must not open with an A4.
  void _release() {
    if (_toneSent) _engine.stopTone();
    if (_applied != EngineTarget.stopped) _engine.stop();
  }
}

bool _isForeground(AppLifecycleState state) => switch (state) {
  AppLifecycleState.resumed || AppLifecycleState.inactive => true,
  AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached => false,
};
