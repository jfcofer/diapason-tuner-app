import 'dart:async';

import 'package:audio_engine/audio_engine.dart';
import 'package:core_platform/core_platform.dart';
import 'package:diapason/app.dart';
import 'package:diapason/flavor.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Starts the app with the engine initialised and the platform providers overridden.
///
/// Every flavour entrypoint funnels through here so that initialisation order is defined in exactly
/// one place. The engine is initialised *before* `runApp` because `engineStatusProvider` reads it
/// synchronously during the first build. It needs the device's audio capabilities first, from
/// which it chooses the microphone's input preset (`docs/adr/0024`). Initialising it starts the
/// session thread; opening a stream and asking for the permission are the tuner's (`docs/adr/0036`).
Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    if (kReleaseMode) {
      // No telemetry (docs/adr/0010). In release the error is presented and nothing leaves the
      // device; opt-in crash reporting, if it ever ships, hooks in here and nowhere else.
    }
  };

  runApp(await diapasonRoot());
}

/// The app with every platform provider overridden: what [bootstrap] runs, and what the device
/// tests pump, so the two cannot drift apart. They pass their own [engine] to watch its sessions;
/// otherwise one is made for this device's audio capabilities. The settings are read here, once,
/// before the first frame.
Future<Widget> diapasonRoot({EngineHandle? engine}) async {
  final handle = engine ?? AudioEngine(capabilities: await PlatformAudioCapabilities().read());
  await handle.initialize();
  final settings = PlatformSettingsStore();
  final consented = await settings.listeningConsent();
  return ProviderScope(
    overrides: [
      engineHandleProvider.overrideWithValue(handle),
      microphonePermissionProvider.overrideWithValue(const PlatformMicrophonePermission()),
      appLifecycleProvider.overrideWithValue(FlutterAppLifecycle()),
      settingsStoreProvider.overrideWithValue(settings),
      listeningConsentAtLaunchProvider.overrideWithValue(consented),
      keepAwakeProvider.overrideWithValue(PlatformKeepAwake()),
      showEngineDiagnosticsProvider.overrideWithValue(Flavor.showEngineDiagnostics),
      if (Flavor.current == Flavor.dev) readingProbeProvider.overrideWithValue(StageLog().hear),
    ],
    child: const DiapasonApp(),
  );
}
