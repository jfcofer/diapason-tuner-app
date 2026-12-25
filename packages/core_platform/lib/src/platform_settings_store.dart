import 'package:core_platform/src/settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The settings on the device, in its preferences store.
class PlatformSettingsStore implements SettingsStore {
  /// Creates the store. Nothing is read until it is asked.
  new();

  static const _listeningConsent = 'listening_consent';

  late final _preferences = SharedPreferencesAsync();

  @override
  Future<bool> listeningConsent() async {
    try {
      return await _preferences.getBool(_listeningConsent) ?? false;
      // Errors too: the plugin throws them when its native side is missing, and the app waits for this
      // before its first frame.
    } on Object {
      return false;
    }
  }

  @override
  Future<void> saveListeningConsent() async {
    try {
      await _preferences.setBool(_listeningConsent, true);
    } on Object {
      // Asked again next time, as the interface says.
    }
  }
}
