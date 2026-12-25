import 'package:core_platform/src/keep_awake.dart';
import 'package:core_platform/src/keep_awake_api.g.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the device's screen on, through this package's Pigeon channel (`docs/adr/0024`). Android
/// only: elsewhere it does nothing.
class PlatformKeepAwake implements KeepAwake {
  /// Creates the platform implementation. [api] is for tests.
  new({@visibleForTesting KeepAwakeApi? api}) : _api = api ?? KeepAwakeApi();

  final KeepAwakeApi _api;

  @override
  Future<void> set({required bool on}) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await (on ? _api.keepOn() : _api.release());
    } on PlatformException {
      // The screen sleeps as it always has.
    } on MissingPluginException {
      // The same.
    }
  }
}
