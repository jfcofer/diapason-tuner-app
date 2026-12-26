/// The design system: tokens, theme, the string that becomes a strobe, and the note.
///
/// **No Riverpod and no plugins** (`AGENTS.md` §5). Widgets here take their data as arguments, so
/// they are trivially golden-testable and reusable from any feature. What it looks like and why:
/// `docs/DESIGN_SYSTEM.md`.
library;

export 'src/cents_readout.dart';
export 'src/lingering.dart';
export 'src/note_glyph.dart';
export 'src/strobe_arc.dart';
export 'src/strobe_motion.dart' show StrobeFeed, StrobeLook;
export 'src/theme.dart' show DiapasonTheme, addFontLicenses;
export 'src/tokens.dart';
