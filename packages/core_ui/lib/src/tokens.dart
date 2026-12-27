import 'package:material_ui/material_ui.dart';

/// The app's colours by what they are for (`docs/DESIGN_SYSTEM.md` §1, which a test holds to this file).
@immutable
class DiapasonColors extends ThemeExtension<DiapasonColors> {
  const new _({
    required this.surface,
    required this.surfaceRaised,
    required this.ink,
    required this.inkMuted,
    required this.brass,
    required this.resolved,
    required this.drift,
    required this.track,
  });

  /// The colours for [brightness].
  factory of(Brightness brightness) => brightness == Brightness.dark ? dark : light;

  /// Indoors and on stage: the inside of an instrument case.
  static const DiapasonColors dark = ._(
    surface: Color(0xFF14100D),
    surfaceRaised: Color(0xFF1E1915),
    ink: Color(0xFFF2EDE6),
    inkMuted: Color(0xFF9A9086),
    brass: Color(0xFFC9A227),
    resolved: Color(0xFF5FB49C),
    drift: Color(0xFFD0806B),
    track: Color(0xFF2B231C),
  );

  /// Outdoors: the same hues, dark enough to read on paper in the sun.
  static const DiapasonColors light = ._(
    surface: Color(0xFFF6F1E9),
    surfaceRaised: Color(0xFFFFFBF4),
    ink: Color(0xFF1E1813),
    inkMuted: Color(0xFF6A5F55),
    brass: Color(0xFF7D6000),
    resolved: Color(0xFF1C6B56),
    drift: Color(0xFFA0432C),
    track: Color(0xFFE2D8C9),
  );

  /// The ground.
  final Color surface;

  /// Sheets.
  final Color surfaceRaised;

  /// Primary text, and the note.
  final Color ink;

  /// Secondary text.
  final Color inkMuted;

  /// The string and the strobe's lit segments.
  final Color brass;

  /// In tune.
  final Color resolved;

  /// Flat or sharp, in words.
  final Color drift;

  /// The strobe's unlit band, a string nobody listens to, and hairlines.
  final Color track;

  @override
  DiapasonColors copyWith() => this;

  @override
  DiapasonColors lerp(DiapasonColors? other, double t) => other == null
      ? this
      : ._(
          surface: Color.lerp(surface, other.surface, t)!,
          surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
          ink: Color.lerp(ink, other.ink, t)!,
          inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
          brass: Color.lerp(brass, other.brass, t)!,
          resolved: Color.lerp(resolved, other.resolved, t)!,
          drift: Color.lerp(drift, other.drift, t)!,
          track: Color.lerp(track, other.track, t)!,
        );
}

/// The [DiapasonColors] of the theme around a widget.
extension DiapasonColorsOf on BuildContext {
  /// The app's colours here.
  DiapasonColors get colors => Theme.of(this).extension<DiapasonColors>()!;
}

/// How long things take, in milliseconds (`docs/DESIGN_SYSTEM.md` §3, which a test holds to this file).
abstract final class DiapasonMotion {
  /// The string bends into the sweep, to within a hundredth of the way.
  static const int coil = 280;

  /// And back.
  static const int uncoil = 700;

  /// The string comes to its place when somebody starts to listen, and leaves it when nobody does.
  static const int arrive = 600;

  /// The string swings there and back once, in its first mode. A bend runs its length and back in as long.
  static const int swing = 320;

  /// A string that hears nothing sways there and back once.
  static const int sway = 5600;

  /// A note that is over leaves the screen.
  static const int fade = 150;

  /// The strobe closes up and changes colour once the note is locked. Losing it takes no time at all.
  static const int lock = 220;

  /// The wave of light that a lock sends along the strobe, once.
  static const int wave = 900;

  /// The glint's way along the string.
  static const int glint = 2400;

  /// From the start of one glint to the next.
  static const int glintEvery = 7000;
}

/// The one bundled face. Its figures are tabular wherever a number changes.
abstract final class DiapasonFonts {
  /// The face, for everything.
  static const String text = 'InstrumentSans';

  /// How the note is cut from it: a little heavier and narrower than text, to be read from afar beside the
  /// strobe.
  static const List<FontVariation> note = [FontVariation('wght', 560), FontVariation('wdth', 88)];

  /// The package that bundles it.
  static const String package = 'core_ui';
}
