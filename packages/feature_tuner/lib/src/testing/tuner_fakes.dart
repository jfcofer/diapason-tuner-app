import 'package:audio_engine/audio_engine.dart';
import 'package:core_platform/core_platform.dart';
import 'package:feature_tuner/src/platform_providers.dart';
import 'package:flutter_riverpod/misc.dart';

/// Everything the tuner needs overridden, as fakes: one launch of the app. Hand the same [settings] to
/// a second one to play a relaunch.
class TunerFakes {
  /// Creates the fakes. The default is a first launch, with a permission nobody has asked for.
  new({
    FakeAudioEngine? engine,
    FakeMicrophonePermission? permission,
    FakeAppLifecycle? lifecycle,
    FakeSettingsStore? settings,
    this.diagnostics = false,
  }) : engine = engine ?? FakeAudioEngine(),
       permission = permission ?? FakeMicrophonePermission(),
       lifecycle = lifecycle ?? FakeAppLifecycle(),
       settings = settings ?? FakeSettingsStore();

  /// The engine.
  final FakeAudioEngine engine;

  /// The microphone permission.
  final FakeMicrophonePermission permission;

  /// The app's lifecycle.
  final FakeAppLifecycle lifecycle;

  /// What the app remembers.
  final FakeSettingsStore settings;

  /// The screen.
  final FakeKeepAwake keepAwake = FakeKeepAwake();

  /// Whether the build shows development diagnostics.
  final bool diagnostics;

  /// The overrides of this launch.
  late final List<Override> overrides = [
    engineHandleProvider.overrideWithValue(engine),
    microphonePermissionProvider.overrideWithValue(permission),
    appLifecycleProvider.overrideWithValue(lifecycle),
    settingsStoreProvider.overrideWithValue(settings),
    listeningConsentAtLaunchProvider.overrideWithValue(settings.consent),
    keepAwakeProvider.overrideWithValue(keepAwake),
    showEngineDiagnosticsProvider.overrideWithValue(diagnostics),
  ];
}
