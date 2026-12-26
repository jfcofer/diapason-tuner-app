import 'package:core_ui/src/tokens.dart';
import 'package:flutter/widgets.dart';

/// Shows [child] at once, and once it is `null` lets the last one fade: what is new never waits for an
/// animation, and what is over does not vanish mid-glance.
class Lingering extends StatefulWidget {
  /// Shows [child], if there is one.
  const new({required this.child, super.key});

  /// What to show.
  final Widget? child;

  @override
  State<Lingering> createState() => _LingeringState();
}

class _LingeringState extends State<Lingering> {
  late Widget? _last = widget.child;

  @override
  void didUpdateWidget(Lingering old) {
    super.didUpdateWidget(old);
    _last = widget.child ?? _last;
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.child != null;
    return AnimatedOpacity(
      opacity: shown ? 1 : 0,
      duration: shown ? Duration.zero : const Duration(milliseconds: DiapasonMotion.fade),
      child: _last,
    );
  }
}
