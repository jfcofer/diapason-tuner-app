import 'package:core_platform/core_platform.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'platform_providers.g.dart';

// What the tuner needs of the platform. `bootstrap.dart` overrides each with the real thing, tests with
// its fake. They throw if not overridden, for the same reason `engineHandleProvider` does.

Never _missing(String provider) =>
    throw UnimplementedError('override $provider in bootstrap.dart or your test');

/// The microphone permission. Only the tuner needs it, so it is provided here.
@Riverpod(keepAlive: true)
MicrophonePermission microphonePermission(Ref ref) => _missing('microphonePermissionProvider');

/// The app's lifecycle.
@Riverpod(keepAlive: true)
AppLifecycle appLifecycle(Ref ref) => _missing('appLifecycleProvider');

/// What the app remembers between runs.
@Riverpod(keepAlive: true)
SettingsStore settingsStore(Ref ref) => _missing('settingsStoreProvider');

/// [SettingsStore.listeningConsent] as the app started. Read once, before the first frame, so that no
/// launch begins by explaining what was agreed to long ago.
@Riverpod(keepAlive: true)
bool listeningConsentAtLaunch(Ref ref) => _missing('listeningConsentAtLaunchProvider');

/// Keeps the screen on.
@Riverpod(keepAlive: true)
KeepAwake keepAwake(Ref ref) => _missing('keepAwakeProvider');

/// Whether development diagnostics show: the engine's builds, the live session and the A4 test tone.
/// Off unless overridden, so a build that forgets the override ships without them; `bootstrap.dart`
/// overrides it from the flavour (`docs/CI_RELEASE.md` §6).
@Riverpod(keepAlive: true)
bool showEngineDiagnostics(Ref ref) => false;
