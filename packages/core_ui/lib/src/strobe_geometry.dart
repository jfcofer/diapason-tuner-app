import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Where the string stands in a space of a given size, and the sweep it coils into: in from the upper
/// right, over the top, around the left, and out before the lower right, which stays open for the note.
@immutable
class StrobeGeometry {
  /// Fits the sweep into [size].
  factory fit(Size size) {
    final wide = size.width > size.height;
    final radius = wide ? size.height * 0.46 : math.min(size.width * 0.68, size.height * 0.33);
    final band = radius * 0.055;
    final gap = math.max(1.5, radius * 0.011);
    final edge = 2 * band + gap;
    return StrobeGeometry._(
      size: size,
      radius: radius,
      band: band,
      gap: gap,
      anchor: Offset(edge + 12, size.height * (wide ? 0.56 : 0.47)),
    );
  }

  const new _({
    required this.size,
    required this.radius,
    required this.band,
    required this.gap,
    required this.anchor,
  });

  /// The space.
  final Size size;

  /// The sweep's radius, midway between its bands.
  final double radius;

  /// Half a band's thickness.
  final double band;

  /// Half the space between the bands.
  final double gap;

  /// The sweep's leftmost point. A string that nobody listens to stands there too, out of the way.
  final Offset anchor;

  /// Where the string stands, from the left, while somebody listens: a third of the way in.
  double get rest => size.shortestSide / 3;

  /// The farthest it swings to either side.
  double get swing => math.min(24, size.shortestSide * 0.06);

  /// Half the string's thickness.
  double get string => 1.1;

  /// The length of an inner segment and the space after it.
  double get period => radius * 0.34;

  /// How far the sweep runs up from [anchor], over the top and on. Its end is soft.
  double get up => radius * 2.3;

  /// And down: less than half as far.
  double get down => radius * 1.4;

  /// The sweep's centre.
  Offset get centre => anchor + Offset(radius, 0);

  /// The bounds of the whole circle the sweep is a part of.
  Rect get outside => Rect.fromCircle(center: centre, radius: radius + 2 * band + gap);

  /// The open space for the note, with [below] left for what goes under it. It is clear of the string where
  /// that stands listening, however far it swings.
  Rect inside({double below = 0}) {
    final left = rest + swing + 8;
    final right = math.min(size.width - 16, centre.dx + radius * 0.8);
    final top = anchor.dy - radius * (below > 0 ? 0.4 : 0.36);
    return Rect.fromLTWH(left, top, right - left, radius * 0.63 + below);
  }

  @override
  bool operator ==(Object other) => other is StrobeGeometry && other.size == size;

  @override
  int get hashCode => size.hashCode;
}
