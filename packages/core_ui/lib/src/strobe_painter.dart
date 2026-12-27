import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:core_ui/src/strobe_geometry.dart';
import 'package:core_ui/src/strobe_motion.dart';
import 'package:core_ui/src/tokens.dart';
import 'package:flutter/widgets.dart';

/// Paints the string or the strobe it coils into, in one pass of `shaders/strobe.frag`. It allocates
/// nothing in a frame: the uniforms' slots, the paint and the shader are made once.
class StrobePainter extends CustomPainter {
  /// Paints [motion] and what [feed] measured with [program], again whenever [repaint] says so.
  new({
    required ui.FragmentProgram program,
    required this.motion,
    required this.feed,
    required this.colors,
    required this.foot,
    required super.repaint,
  }) : _shader = program.fragmentShader() {
    _paint.shader = _shader;
  }

  /// What the string is doing.
  final StrobeMotion motion;

  /// What it measures.
  final StrobeFeed feed;

  /// The theme's colours.
  final DiapasonColors colors;

  /// The height at the bottom that the straight string leaves clear.
  final double foot;

  final ui.FragmentShader _shader;
  final Paint _paint = Paint();
  StrobeGeometry? _geometry;

  late final ui.UniformFloatSlot _standsAt = _shader.getUniformFloat('uAnchor', 0);
  late final ui.UniformFloatSlot _curve = _shader.getUniformFloat('uCurve');
  late final ui.UniformFloatSlot _cutDown = _shader.getUniformFloat('uCut', 0);
  late final ui.UniformFloatSlot _cutUp = _shader.getUniformFloat('uCut', 1);
  late final ui.UniformFloatSlot _open = _shader.getUniformFloat('uOpen');
  late final ui.UniformFloatSlot _gap = _shader.getUniformFloat('uBand', 2);
  late final ui.UniformFloatSlot _inner = _shader.getUniformFloat('uPhase', 0);
  late final ui.UniformFloatSlot _outer = _shader.getUniformFloat('uPhase', 1);
  late final List<ui.UniformFloatSlot> _swing = _slots('uSwing', StrobeMotion.modes);
  late final List<ui.UniformFloatSlot> _reach = _slots('uReach', StrobeMotion.modes);
  late final ui.UniformFloatSlot _loops = _shader.getUniformFloat('uLoops');
  late final ui.UniformFloatSlot _lit = _shader.getUniformFloat('uLit');
  late final ui.UniformFloatSlot _glintAt = _shader.getUniformFloat('uGlint', 0);
  late final ui.UniformFloatSlot _glintLight = _shader.getUniformFloat('uGlint', 1);
  late final ui.UniformFloatSlot _error = _shader.getUniformFloat('uError', 0);
  late final ui.UniformFloatSlot _still = _shader.getUniformFloat('uError', 1);
  late final ui.UniformFloatSlot _glow = _shader.getUniformFloat('uGlow');
  late final List<ui.UniformFloatSlot> _track = _slots('uTrack', 4);
  late final List<ui.UniformFloatSlot> _light = _slots('uLight', 4);

  List<ui.UniformFloatSlot> _slots(String name, int count) => [
    for (var i = 0; i < count; i++) _shader.getUniformFloat(name, i),
  ];

  /// How long the string's ends take to fade, as in the shader.
  static const double _fade = 72;

  /// What does not change until the size does.
  StrobeGeometry _fit(Size size) {
    final geometry = StrobeGeometry.fit(size);
    for (final (name, values) in [
      ('uAnchor', [geometry.anchor.dx, geometry.anchor.dy]),
      ('uEnds', [size.height - foot - geometry.anchor.dy, geometry.anchor.dy]),
      ('uBand', [geometry.string, geometry.band, geometry.gap, geometry.band * 0.3]),
      ('uPeriod', [geometry.period]),
    ]) {
      for (final (i, value) in values.indexed) {
        _shader.getUniformFloat(name, i).set(value);
      }
    }
    return geometry;
  }

  @override
  void paint(Canvas canvas, Size size) {
    var geometry = _geometry;
    if (geometry == null || geometry.size != size) geometry = _geometry = _fit(size);

    final coil = motion.coil;
    // The line opens into two bands once it is well into its bend.
    final opening = ((coil - 0.2) / 0.8).clamp(0.0, 1.0);
    final open = opening * opening * (3 - 2 * opening);
    // A pluck pulls the string's middle to the left, into the sweep.
    final at =
        geometry.anchor.dx + (geometry.rest - geometry.anchor.dx) * motion.place * (1 - coil);
    _standsAt.set(at);
    _curve.set(coil / geometry.radius);
    final below = size.height - foot - geometry.anchor.dy;
    _cutDown.set(_cut(geometry.down, foot > 0 ? below : below + _fade, coil));
    _cutUp.set(_cut(geometry.up, geometry.anchor.dy + _fade, coil));
    _open.set(open);
    // Locked, the bands touch, and overlap by a hair so that no line shows between them.
    _gap.set(geometry.gap * (1 - motion.lock) - 0.4 * motion.lock);
    _inner.set(_fraction(-feed.turns));
    _outer.set(_fraction(-2 * feed.turns));

    final most = geometry.swing * (1 - coil);
    final together = motion.together;
    for (var mode = 0; mode < StrobeMotion.modes; mode++) {
      _swing[mode].set(most * motion.displacement(mode));
      _reach[mode].set(most * motion.extent(mode) * together);
    }
    // Half-way, the string stands in the loops that become the segments.
    _loops.set(motion.reduced ? 0 : 5 * math.sin(math.pi * coil));

    _lit.set(motion.lit * open);
    if (motion.waveLight > 0) {
      _glintAt.set(motion.wave * (geometry.down + geometry.up) - geometry.down);
      _glintLight.set(motion.waveLight);
    } else {
      _glintAt.set((motion.glint * 1.2 - 0.1) * size.height - (size.height - geometry.anchor.dy));
      _glintLight.set(motion.glintLight);
    }
    _error.set((feed.cents / 50).clamp(-1.0, 1.0) * geometry.down * 0.75);
    _still.set(motion.reduced ? 1 : 0);
    _glow.set(0.26 * open);
    _colour(open);
    // Straight, it is a thin thing in a large space, and only its own strip is worth drawing.
    final strip = geometry.swing * 1.25 + 4;
    canvas.drawRect(
      coil < 1e-3 ? Rect.fromLTRB(at - strip, 0, at + strip, size.height) : Offset.zero & size,
      _paint,
    );
  }

  /// Where the string has faded out: at the end of the [straight] one, or of the [sweep] once it is coiled.
  static double _cut(double sweep, double straight, double coil) =>
      straight + (sweep - straight) * coil;

  /// The line is brass while somebody listens, and the band it opens into is unlit.
  void _colour(double open) {
    final (track, brass, resolved) = (colors.track, colors.brass, colors.resolved);
    final string = motion.alive * (1 - open) * (0.62 + 0.38 * motion.swing);
    final lock = motion.lock;
    _track[0].set(track.r + (brass.r - track.r) * string);
    _track[1].set(track.g + (brass.g - track.g) * string);
    _track[2].set(track.b + (brass.b - track.b) * string);
    _track[3].set(motion.shown);
    _light[0].set(brass.r + (resolved.r - brass.r) * lock);
    _light[1].set(brass.g + (resolved.g - brass.g) * lock);
    _light[2].set(brass.b + (resolved.b - brass.b) * lock);
    _light[3].set(motion.shown);
  }

  /// Small numbers keep a float's precision, however long the strobe has turned.
  static double _fraction(double turns) => turns - turns.floorToDouble();

  /// Frees the shader.
  void dispose() => _shader.dispose();

  @override
  bool shouldRepaint(StrobePainter old) => old != this;
}
