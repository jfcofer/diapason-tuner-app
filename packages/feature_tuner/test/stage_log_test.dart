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
    log.frames([
      // Began before the third arrived, so it shows only the first two.
      FrameTiming(
        vsyncStart: 50000,
        buildStart: 50000,
        buildFinish: 51000,
        rasterStart: 51000,
        rasterFinish: 53000,
        rasterFinishWallTime: 0,
      ),
    ]);
    hear(80, wayUs: 1000, playing: false);
    expect(lines, [
      'stages: needle 40.0 ms; way 2.0 / 3.0 / 3.0 ms (3); screen 32.0 / 32.0 / 32.0 ms (2)',
    ]);
    hear(100, wayUs: 1000, playing: false);
    expect(lines, hasLength(1));
  });
}
