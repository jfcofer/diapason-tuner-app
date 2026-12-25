/// Platform capabilities behind interfaces, so nothing above this layer imports a plugin.
///
/// Every implementation has a fake (`AGENTS.md` §5). `core_ui` widgets never call `dart:io` or a
/// plugin directly - they receive one of these instead, which is what keeps widget tests hermetic.
library;

export 'src/app_lifecycle.dart';
export 'src/audio_capabilities.dart';
export 'src/keep_awake.dart';
export 'src/microphone_permission.dart';
export 'src/platform_audio_capabilities.dart' show PlatformAudioCapabilities;
export 'src/platform_keep_awake.dart' show PlatformKeepAwake;
export 'src/platform_microphone_permission.dart' show PlatformMicrophonePermission;
export 'src/platform_settings_store.dart' show PlatformSettingsStore;
export 'src/settings_store.dart';
