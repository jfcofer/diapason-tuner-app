import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:core_ui/src/strobe_geometry.dart';
import 'package:core_ui/src/strobe_motion.dart';
import 'package:core_ui/src/strobe_painter.dart';
import 'package:core_ui/src/tokens.dart';
import 'package:core_ui/testing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const Size _size = Size(360, 640);
final StrobeGeometry _geometry = StrobeGeometry.fit(_size);

/// Paints [motion] as the app does, and gives back how bright the pixel at any point is, from 0 to 1.
Future<double Function(Offset at)> _paint(WidgetTester tester, StrobeMotion motion) async {
  final pixels = await tester.runAsync(() async {
    final painter = StrobePainter(
      program: await ui.FragmentProgram.fromAsset('packages/core_ui/shaders/strobe.frag'),
      motion: motion,
      feed: FakeStrobeFeed(),
      colors: DiapasonColors.dark,
      foot: 0,
      repaint: ChangeNotifier(),
    );
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), _size);
    final image = await recorder.endRecording().toImage(360, 640);
    final data = await image.toByteData();
    painter.dispose();
    image.dispose();
    return data;
  });
  return (at) => _brightness(pixels!, at.dx.round(), at.dy.round());
}

double _brightness(ByteData pixels, int x, int y) {
  final at = (y * 360 + x) * 4;
  return (pixels.getUint8(at) + pixels.getUint8(at + 1) + pixels.getUint8(at + 2)) / 765;
}

void _run(StrobeMotion motion, int milliseconds) {
  for (var i = 0; i < milliseconds ~/ 10; i++) {
    motion.step(0.01);
  }
}

void main() {
  testWidgets('a glint is bright where it is, and leaves the string alone on both sides', (
    tester,
  ) async {
    final motion = StrobeMotion(StrobeLook.listening);
    _run(motion, DiapasonMotion.glint ~/ 2);
    expect(motion.glintLight, greaterThan(0.9));
    final lit = await _paint(tester, motion);
    _run(motion, DiapasonMotion.glint);
    expect(motion.glintLight, 0);
    final unlit = await _paint(tester, motion);

    // The string's brightest pixel in the row, as it may stand a little to either side.
    double row(double Function(Offset at) light, double y) =>
        [for (var x = -6.0; x <= 6; x++) light(Offset(_geometry.rest + x, y))].reduce(math.max);
    final middle = _size.height / 2;
    expect(row(lit, middle), greaterThan(row(unlit, middle) + 0.1));
    for (final away in [-200.0, 200.0]) {
      expect(row(lit, middle + away), closeTo(row(unlit, middle + away), 0.02), reason: '$away px');
    }
  });

  testWidgets('the wave of a lock lights the strobe where it is, and leaves the rest alone', (
    tester,
  ) async {
    final motion = StrobeMotion(StrobeLook.turning)..look = StrobeLook.locked;
    _run(motion, DiapasonMotion.wave ~/ 2);
    expect(motion.waveLight, greaterThan(0.9));
    final lit = await _paint(tester, motion);
    _run(motion, DiapasonMotion.wave);
    expect(motion.waveLight, 0);
    final unlit = await _paint(tester, motion);

    final crest = motion.wave / 2 * (_geometry.down + _geometry.up) - _geometry.down;
    // Along the middle of the inner band, by the distance from the crest.
    Iterable<double> added(double from, double to) sync* {
      for (var s = from; s <= to; s++) {
        final angle = (crest + s) / _geometry.radius;
        final at =
            _geometry.centre -
            Offset(math.cos(angle), math.sin(angle)) * (_geometry.radius - _geometry.band);
        yield lit(at) - unlit(at);
      }
    }

    expect(added(-20, 20).reduce(math.max), greaterThan(0.2));
    expect(added(-240, -160).reduce(math.max), lessThan(0.02), reason: 'behind it');
    expect(added(160, 240).reduce(math.max), lessThan(0.02), reason: 'ahead of it');
  });

  test('no shader raises to a power: GLSL leaves pow undefined below zero', () {
    for (final file in Directory('lib/shaders').listSync().whereType<File>()) {
      expect(file.readAsStringSync(), isNot(matches(RegExp(r'\bpow\s*\('))), reason: file.path);
    }
  });
}
