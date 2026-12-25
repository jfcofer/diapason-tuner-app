import 'package:core_platform/core_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// A store that has gone wrong: every read and write throws.
base class _Broken extends InMemorySharedPreferencesAsync {
  new() : super.empty();

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions options) =>
      throw const FormatException();

  @override
  Future<bool> setBool(String key, bool value, SharedPreferencesOptions options) =>
      throw const FormatException();
}

void main() {
  tearDown(() => SharedPreferencesAsyncPlatform.instance = null);

  test('there is no consent until one is saved, and the next launch finds it', () async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    expect(await PlatformSettingsStore().listeningConsent(), isFalse);

    await PlatformSettingsStore().saveListeningConsent();
    expect(await PlatformSettingsStore().listeningConsent(), isTrue);
  });

  test('a store that fails holds no consent, and stops nobody', () async {
    SharedPreferencesAsyncPlatform.instance = _Broken();
    final store = PlatformSettingsStore();
    await store.saveListeningConsent();
    expect(await store.listeningConsent(), isFalse);
  });

  test('the fake remembers', () async {
    final store = FakeSettingsStore();
    expect(await store.listeningConsent(), isFalse);
    await store.saveListeningConsent();
    expect(await store.listeningConsent(), isTrue);
  });
}
