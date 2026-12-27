import 'package:core_ui/src/tokens.dart';
import 'package:flutter/widgets.dart';

/// The note, as large as its space allows: the letter, and small beside it the accidental over the octave.
///
/// It is as large as text gets, so it does not grow with the system's text size, and it is out of the
/// semantics tree: whoever shows it says the note in words.
class NoteGlyph extends StatelessWidget {
  /// Shows [letter] in [color].
  const new({
    required this.letter,
    required this.color,
    this.sharp = false,
    this.octave,
    super.key,
  });

  /// The note's letter.
  final String letter;

  /// Whether it is sharp.
  final bool sharp;

  /// Its octave, or `null` while only the letter is known.
  final int? octave;

  /// The colour of all of it.
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LayoutBuilder(
      builder: (context, constraints) {
        // The space for the accidental and the octave is always there, so the letter never moves.
        final size = (constraints.maxWidth / 0.92).clamp(0.0, constraints.maxHeight / 0.8);
        final style = TextStyle(
          fontFamily: DiapasonFonts.text,
          package: DiapasonFonts.package,
          fontVariations: DiapasonFonts.note,
          fontSize: size,
          height: 0.8,
          color: color,
          leadingDistribution: TextLeadingDistribution.even,
        );
        final octave = this.octave;
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              letter,
              key: const Key('note.letter'),
              style: style,
              textScaler: TextScaler.noScaling,
            ),
            SizedBox(width: size * 0.04),
            SizedBox(
              width: size * 0.22,
              height: size * 0.72,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CustomPaint(
                    size: Size(size * 0.17, size * 0.3),
                    painter: sharp ? _Sharp(color) : null,
                  ),
                  Text(
                    octave == null ? '' : '$octave',
                    key: const Key('note.octave'),
                    style: style.copyWith(fontSize: size * 0.3),
                    textScaler: TextScaler.noScaling,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// A sharp sign, drawn because the bundled face has none.
class _Sharp extends CustomPainter {
  const new(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final (w, h) = (size.width, size.height);
    final thin = Paint()
      ..color = color
      ..strokeWidth = w * 0.13;
    final thick = Paint()
      ..color = color
      ..strokeWidth = w * 0.17;
    canvas
      ..drawLine(Offset(w * 0.32, h * 0.08), Offset(w * 0.32, h), thin)
      ..drawLine(Offset(w * 0.68, 0), Offset(w * 0.68, h * 0.92), thin)
      ..drawLine(Offset(0, h * 0.40), Offset(w, h * 0.27), thick)
      ..drawLine(Offset(0, h * 0.73), Offset(w, h * 0.60), thick);
  }

  @override
  bool shouldRepaint(_Sharp old) => old.color != color;
}
