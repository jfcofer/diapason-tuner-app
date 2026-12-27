import 'dart:io';
import 'dart:math' as math;

import 'package:core_ui/core_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance() + 0.05, b.computeLuminance() + 0.05);
  return math.max(x, y) / math.min(x, y);
}

Map<String, Color> _named(DiapasonColors c) => {
  'surface': c.surface,
  'surfaceRaised': c.surfaceRaised,
  'ink': c.ink,
  'inkMuted': c.inkMuted,
  'brass': c.brass,
  'resolved': c.resolved,
  'drift': c.drift,
  'track': c.track,
};

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// The cells of every row of the design system's tables that gives a code name a colour or a time.
Iterable<List<String>> _rows() =>
    File('../../docs/DESIGN_SYSTEM.md')
        .readAsLinesSync()
        .where((line) => line.startsWith('| `'))
        .map((line) => line.split('|').map((cell) => cell.replaceAll('`', '').trim()).toList())
        .where((row) => row[2].startsWith('#') || row[2].endsWith(' ms'));

void main() {
  test('both themes are Material 3 and carry their own colours', () {
    for (final (theme, colors) in [
      (DiapasonTheme.light(), DiapasonColors.light),
      (DiapasonTheme.dark(), DiapasonColors.dark),
    ]) {
      expect(theme.useMaterial3, isTrue);
      expect(theme.extension<DiapasonColors>(), colors);
      expect(theme.colorScheme.surface, colors.surface);
      expect(DiapasonColors.of(theme.brightness), colors);
    }
  });

  test('everything that is read stands out from its ground by 4.5 to 1', () {
    for (final c in [DiapasonColors.dark, DiapasonColors.light]) {
      for (final ground in [c.surface, c.surfaceRaised]) {
        for (final MapEntry(key: name, value: color) in _named(c).entries) {
          if (const {'surface', 'surfaceRaised', 'track'}.contains(name)) continue;
          expect(_contrast(color, ground), greaterThanOrEqualTo(4.5), reason: name);
        }
      }
      expect(_contrast(c.surface, c.brass), greaterThanOrEqualTo(4.5), reason: 'on a button');
      expect(_contrast(c.ink, c.track), greaterThanOrEqualTo(4.5), reason: 'on a quiet button');
    }
  });

  test('DESIGN_SYSTEM.md has the colours and the times of the code, and no others', () {
    final written = {for (final row in _rows()) row[1]: row};
    final (dark, light) = (_named(DiapasonColors.dark), _named(DiapasonColors.light));
    for (final name in dark.keys) {
      expect(written.remove(name)?.sublist(2, 4), [_hex(dark[name]!), _hex(light[name]!)]);
    }
    const times = {
      'coil': DiapasonMotion.coil,
      'uncoil': DiapasonMotion.uncoil,
      'arrive': DiapasonMotion.arrive,
      'swing': DiapasonMotion.swing,
      'sway': DiapasonMotion.sway,
      'fade': DiapasonMotion.fade,
      'lock': DiapasonMotion.lock,
      'wave': DiapasonMotion.wave,
      'glint': DiapasonMotion.glint,
      'glintEvery': DiapasonMotion.glintEvery,
    };
    for (final MapEntry(key: name, value: time) in times.entries) {
      expect(written.remove(name)?[2], '$time ms');
    }
    expect(written.keys, isEmpty, reason: 'rows that name nothing in the code');
  });

  testWidgets('the face has its licence in the app', (tester) async {
    addFontLicense();
    final licences = await tester.runAsync(() => LicenseRegistry.licenses.toList());
    final entry = licences!.firstWhere((l) => l.packages.contains('Instrument Sans'));
    expect(entry.paragraphs.map((p) => p.text).join(), contains('SIL Open Font License'));
  });
}
