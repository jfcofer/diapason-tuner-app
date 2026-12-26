import 'package:core_ui/src/tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The cents, repainted with every change of [cents] and nothing else with it. Its figures all have one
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
  double? _last;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: ValueListenableBuilder(
        valueListenable: widget.cents,
        builder: (context, cents, _) => Text(
          centsText(_last = cents ?? _last),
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

/// [cents] with its sign, to a tenth. Empty without a note, and never a negative zero.
String centsText(double? cents) {
  if (cents == null) return '';
  final digits = cents.abs().toStringAsFixed(1);
  final sign = switch (cents) {
    _ when digits == '0.0' => '',
    < 0 => '−',
    _ => '+',
  };
  return '$sign$digits cents';
}
