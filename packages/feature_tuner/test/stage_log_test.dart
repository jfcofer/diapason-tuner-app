import 'dart:ui';

import 'package:core_domain/core_domain.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:flutter_test/flutter_test.dart';

/// A frame that began to build at [builtMs] and was shown 3 ms later.
FrameTiming frame(int builtMs) => FrameTiming(
  vsyncStart: builtMs * 1000,
  buildStart: builtMs * 1000,
  buildFinish: builtMs * 1000 + 1000,
  rasterStart: builtMs * 1000 + 1000,
  rasterFinish: builtMs * 1000 + 3000,
  rasterFinishWallTime: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int now;
  late List<String> lines;
  late StageLog log;

  setUp(() {
    now = 0;
    lines = [];
    log = StageLog(now: () => now, print: lines.add);
  });

  void hear(int ms, {double? hz, bool playing = true, int wayMs = 1}) {
    now = (ms + wayMs) * 1000;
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

  test('a note prints its cents and its three stages, once its last frame is timed', () {
    hear(0, playing: false);
    hear(20);
    hear(60, hz: 110, wayMs: 2);
    hear(400, hz: 110, wayMs: 4);
    hear(420, playing: false);
    // It began before the last reading came, so that one is still to be shown.
    log.frames([frame(66)]);
    expect(lines, isEmpty);
    log.frames([frame(410)]);
    expect(lines, [
      'stages: A2 0.0 cents, 0.3 s; needle 40.0 ms; way 4.0 / 4.0 / 4.0 ms (2); screen 9.0 / 9.0 / 9.0 ms (2)',
    ]);
  });

  test('a string over a hum that never closes the gate prints too', () {
    for (var ms = 0; ms < 3000; ms += 20) {
      hear(ms, hz: ms < 1000 || ms >= 2000 ? 63.8 : 82.41);
    }
    hear(3000);
    log.frames([frame(3100)]);
    expect(lines.map((line) => line.split(' ')[1]), ['C2', 'E2', 'C2']);
    expect(lines[1], contains('needle unknown'));
  });

  test('a flash of another note prints nothing', () {
    hear(0, hz: 110);
    hear(20, hz: 220);
    hear(40);
    log.frames([frame(100)]);
    expect(lines, isEmpty);
  });

  test('frames are counted by what each thread took, notes or not', () {
    log.frames([for (var i = 0; i < StageLog.framesPerLine; i++) frame(i * 16)]);
    expect(lines, ['frames: build 1.0 / 1.0 / 1.0 ms (600); raster 2.0 / 2.0 / 2.0 ms (600)']);
    log.frames([frame(0)]);
    expect(lines, hasLength(1));
  });
}
