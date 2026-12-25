import 'dart:ui';

import 'package:core_domain/core_domain.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('each note prints its three stages once it ends', () {
    var now = 0;
    final lines = <String>[];
    final log = StageLog(now: () => now, print: lines.add);
    void hear(int ms, {required int wayUs, bool playing = true, double? hz}) {
      now = ms * 1000 + wayUs;
      log.hear(
        TunerReading(
          epoch: 1,
          end: ms * 48,
          sampleRate: 48000,
          playing: playing,
          needleHz: hz,
          calledNs: ms * 1000000,
        ),
      );
    }

    hear(0, wayUs: 500, playing: false);
    expect(lines, isEmpty, reason: 'silence is no note');
    hear(20, wayUs: 1000);
    hear(40, wayUs: 3000);
    hear(60, wayUs: 2000, hz: 110);
    hear(80, wayUs: 1000, playing: false);
    expect(lines, isEmpty, reason: 'the last frame has not been timed');

    FrameTiming frame(int builtMs) => FrameTiming(
      vsyncStart: builtMs * 1000,
      buildStart: builtMs * 1000,
      buildFinish: builtMs * 1000 + 1000,
      rasterStart: builtMs * 1000 + 1000,
      rasterFinish: builtMs * 1000 + 3000,
      rasterFinishWallTime: 0,
    );
    // The first began before the needle came, so it shows nothing of it.
    log.frames([frame(50)]);
    expect(lines, isEmpty);
    log.frames([frame(66)]);
    expect(lines, [
      'stages: needle 40.0 ms; way 2.0 / 3.0 / 3.0 ms (3); screen 7.0 / 7.0 / 7.0 ms (1)',
    ]);

    hear(100, wayUs: 1000, playing: false);
    log.frames([frame(120)]);
    expect(lines, hasLength(1), reason: 'silence is no note');
  });
}
