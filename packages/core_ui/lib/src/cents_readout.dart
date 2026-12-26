import 'package:core_ui/src/tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The cents, whole, repainted with every change of [cents] and nothing else with it. Its figures all have one
/// width, so it does not shiver. Out of the semantics tree: a screen reader has no use for a number that
/// changes faster than it can be said.
class CentsReadout extends StatefulWidget {
  /// Shows [cents] in [color].
  const new({required this.cents, required this.color, super.key});

  /// How far the note is from its target. Once it is `null` the last one stays, for whoever fades it.
  final ValueListenable<double?> cents;

  /// The colour.
  final Color color;

  @override
  State<CentsReadout> createState() => _CentsReadoutState();
}

class _CentsReadoutState extends State<CentsReadout> {
  /// How far the cents must be from the whole number shown before another takes its place: past the middle,
  /// so that a string's own wandering does not show two in turn.
  static const double _margin = 0.7;

  int? _shown;

  int? _whole(double? cents) {
    final shown = _shown;
    if (cents == null || (shown != null && (cents - shown).abs() < _margin)) return shown;
    return _shown = cents.round();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: ValueListenableBuilder(
        valueListenable: widget.cents,
        builder: (context, cents, _) => Text(
          centsText(_whole(cents)),
          key: const Key('note.cents'),
          maxLines: 1,
          style: TextStyle(
            fontFamily: DiapasonFonts.text,
            package: DiapasonFonts.package,
            fontSize: 20,
            fontWeight: FontWeight.w500,
            color: widget.color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ),
  );
}

/// [cents] with its sign. Whole, because a string's pitch wanders by more than that. Empty without a note.
String centsText(int? cents) => switch (cents) {
  null => '',
  0 => '0 cents',
  < 0 => '−${centsCount(-cents)}',
  _ => '+${centsCount(cents)}',
};

/// How many cents [count] is, in words.
String centsCount(int count) => count == 1 ? '1 cent' : '$count cents';
