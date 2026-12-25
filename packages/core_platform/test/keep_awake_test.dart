import 'package:core_platform/core_platform.dart';
import 'package:core_platform/src/keep_awake_api.g.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The generated API with its channel replaced by a record, or a failure.
class _Api extends KeepAwakeApi {
  new({this.failure});

  final Exception? failure;
  final List<String> calls = [];

  Future<void> _record(String call) async {
    calls.add(call);
    if (failure case final failure?) throw failure;
  }

  @override
  Future<void> keepOn() => _record('keepOn');

  @override
  Future<void> release() => _record('release');
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('on Android the window is told both ways', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final api = _Api();
    final awake = PlatformKeepAwake(api: api);
    await awake.set(on: true);
    await awake.set(on: false);
    expect(api.calls, ['keepOn', 'release']);
  });

  test('a channel that fails or is missing lets the screen sleep, and throws nothing', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    for (final failure in [PlatformException(code: 'x'), MissingPluginException()]) {
      await PlatformKeepAwake(api: _Api(failure: failure)).set(on: true);
    }
  });

  test('elsewhere nothing is asked', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final api = _Api();
    await PlatformKeepAwake(api: api).set(on: true);
    expect(api.calls, isEmpty);
  });
}
