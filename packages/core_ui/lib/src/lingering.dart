import 'package:core_ui/src/tokens.dart';
import 'package:flutter/widgets.dart';

/// Shows [child] at once, and once it is `null` lets the last one fade, and then [otherwise] come in its
/// place: what is new never waits for an animation, and what is over does not vanish mid-glance.
class Lingering extends StatefulWidget {
  /// Shows [child] if there is one, and [otherwise] if not.
  const new({required this.child, this.otherwise, super.key});

  /// What to show.
  final Widget? child;

  /// What to show in the middle of the same space while there is no [child].
  final Widget? otherwise;

  @override
  State<Lingering> createState() => _LingeringState();
}

class _LingeringState extends State<Lingering> {
  static const Duration _fade = Duration(milliseconds: DiapasonMotion.fade);

  late Widget? _last = widget.child;

  @override
  void didUpdateWidget(Lingering old) {
    super.didUpdateWidget(old);
    _last = widget.child ?? _last;
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.child != null;
    final child = AnimatedOpacity(
      opacity: shown ? 1 : 0,
      duration: shown ? Duration.zero : _fade,
      child: _last,
    );
    final otherwise = widget.otherwise;
    if (otherwise == null) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        AnimatedOpacity(
          opacity: shown ? 0 : 1,
          duration: shown ? Duration.zero : _fade * 2,
          curve: const Interval(0.5, 1),
          child: Center(child: otherwise),
        ),
      ],
    );
  }
}
