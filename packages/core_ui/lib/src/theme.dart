import 'package:core_ui/src/tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Diapason's theme: Material 3, coloured and set in the app's own tokens.
abstract final class DiapasonTheme {
  /// The light theme.
  static ThemeData light() => _build(Brightness.light);

  /// The dark theme.
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final colors = DiapasonColors.of(brightness);
    final scheme = ColorScheme.fromSeed(seedColor: colors.brass, brightness: brightness).copyWith(
      surface: colors.surface,
      onSurface: colors.ink,
      onSurfaceVariant: colors.inkMuted,
      surfaceContainerLow: colors.surfaceRaised,
      primary: colors.brass,
      onPrimary: colors.surface,
      secondaryContainer: colors.track,
      onSecondaryContainer: colors.ink,
      outlineVariant: colors.track,
    );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.surface,
      fontFamily: DiapasonFonts.text,
      package: DiapasonFonts.package,
      extensions: [colors],
    );
  }
}

/// Puts the bundled face's licence in the app's licence page, as the OFL asks. Call it once, at start.
void addFontLicense() => LicenseRegistry.addLicense(() async* {
  final text = await rootBundle.loadString('packages/core_ui/fonts/instrument_sans/OFL.txt');
  yield LicenseEntryWithLineBreaks(const ['Instrument Sans'], text);
});
