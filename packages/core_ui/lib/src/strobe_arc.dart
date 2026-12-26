import 'dart:async';
import 'dart:ui' as ui;

import 'package:core_ui/src/strobe_geometry.dart';
import 'package:core_ui/src/strobe_motion.dart';
import 'package:core_ui/src/strobe_painter.dart';
import 'package:core_ui/src/tokens.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// One string: at rest while nothing is played, and coiled into a strobe while a note is
/// (`docs/DESIGN_SYSTEM.md` §3). [child] sits in the open space inside the sweep.
///
/// It draws a frame only while something moves, and none at all behind another screen. With the
/// platform's animations off, or motion reduced, nothing sweeps: a still arc grows with the error.
/// It is only a picture: say what it shows in the semantics of [child].
class StrobeArc extends StatefulWidget {
  /// Creates the string, doing what [look] says and showing what [feed] measures.
  const new({
    required this.look,
    required this.feed,
    this.child,
    this.below = 0,
    this.foot = 0,
    super.key,
  });

  /// What the string is doing.
  final StrobeLook look;

  /// Where the measurement comes from.
  final StrobeFeed feed;

  /// What sits inside the sweep.
  final Widget? child;

  /// The room [child] needs under its note.
  final double below;

  /// The height at the bottom that the straight string leaves clear, for a control in the middle of it. At 0 it
  /// runs off the edge.
  final double foot;

  /// Loads the shader, once for the whole app. Await it before the first frame, or the string joins a few
  /// frames late.
  static Future<void> load() async =>
      _program ??= await ui.FragmentProgram.fromAsset('packages/core_ui/shaders/strobe.frag');

  /// What a string that fills [size] takes of it, for what goes beside it: where it stands out of the way
  /// and where it stands listening, from the left, and the sweep's outer bounds.
  static ({double aside, double listening, Rect sweep}) spaceIn(Size size) {
    final geometry = StrobeGeometry.fit(size);
    return (aside: geometry.anchor.dx, listening: geometry.rest, sweep: geometry.outside);
  }

  static ui.FragmentProgram? _program;

  @override
  State<StrobeArc> createState() => _StrobeArcState();
}

class _StrobeArcState extends State<StrobeArc> with SingleTickerProviderStateMixin {
  late final StrobeMotion _motion = StrobeMotion(widget.look);
  late final Ticker _ticker = createTicker(_tick);
  final _Frames _frames = _Frames();
  Duration _last = Duration.zero;
  StrobePainter? _painter;

  @override
  void initState() {
    super.initState();
    if (StrobeArc._program == null) unawaited(_load());
  }

  Future<void> _load() async {
    await StrobeArc.load();
    if (mounted) setState(_repaint);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion.reduced = MediaQuery.disableAnimationsOf(context) || MediaQuery.reduceMotionOf(context);
    _repaint();
  }

  @override
  void didUpdateWidget(StrobeArc old) {
    super.didUpdateWidget(old);
    _motion.look = widget.look;
    if (old.feed != widget.feed || old.foot != widget.foot) _repaint();
    _wake();
  }

  /// Makes the painter for the theme and the feed as they are now.
  void _repaint() {
    final program = StrobeArc._program;
    if (program == null) return;
    _painter?.dispose();
    _painter = StrobePainter(
      program: program,
      motion: _motion,
      feed: widget.feed,
      colors: context.colors,
      foot: widget.foot,
      repaint: _frames,
    );
    _wake();
  }

  void _wake() {
    if (_ticker.isActive || _motion.still) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    widget.feed.advance(seconds);
    _motion.step(seconds, level: widget.feed.level);
    _frames.next();
    if (_motion.still) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _painter?.dispose();
    _frames.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final child = widget.child;
      return Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: CustomPaint(painter: _painter)),
          if (child != null)
            Positioned.fromRect(
              rect: StrobeGeometry.fit(constraints.biggest).inside(below: widget.below),
              child: child,
            ),
        ],
      );
    },
  );
}

/// Says that there is something new to paint.
class _Frames extends ChangeNotifier {
  void next() => notifyListeners();
}
