/// What a test needs to draw the design system as it ships.
library;

import 'package:core_ui/src/strobe_arc.dart';
import 'package:core_ui/src/strobe_motion.dart';
import 'package:core_ui/src/tokens.dart';
import 'package:flutter/services.dart';

/// Loads the bundled faces and the strobe's shader, which a test does not do by itself. Without it, text is
/// boxes and there is no string.
Future<void> loadDiapasonAssets() async {
  for (final (family, file) in const [
    (DiapasonFonts.note, 'instrument_serif/InstrumentSerif-Regular.ttf'),
    (DiapasonFonts.text, 'instrument_sans/InstrumentSans-Variable.ttf'),
  ]) {
    final loader = FontLoader('packages/${DiapasonFonts.package}/$family')
      ..addFont(rootBundle.load('packages/${DiapasonFonts.package}/fonts/$file'));
    await loader.load();
  }
  await StrobeArc.load();
}

/// A measurement that a test sets by hand.
class FakeStrobeFeed implements StrobeFeed {
  /// A note [cents] off, with a strobe that has turned [turns] and a sound of [level].
  new({this.cents = 0, this.turns = 0, this.level = 0});

  @override
  double cents;

  @override
  double turns;

  @override
  double level;

  /// How many frames asked for it.
  int frames = 0;

  @override
  void advance(double seconds) => frames++;
}
