import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Where the string stands in a space of a given size, and the sweep it coils into: from the upper right,
/// around the left, to the lower right, with the note in the open space.
@immutable
class StrobeGeometry {
  /// Fits the sweep into [size].
  factory fit(Size size) {
    final wide = size.width > size.height;
    final radius = wide ? size.height * 0.40 : math.min(size.width * 0.56, size.height * 0.36);
    final band = radius * 0.062;
    final gap = math.max(1.5, radius * 0.012);
    final edge = 2 * band + gap;
    return StrobeGeometry._(
      size: size,
      radius: radius,
      band: band,
      gap: gap,
      anchor: Offset(edge + math.max(16, size.width * 0.05), size.height * (wide ? 0.5 : 0.47)),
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

  /// The sweep's leftmost point, where the string stands.
  final Offset anchor;

  /// Half the string's thickness.
  double get string => 1.1;

  /// The length of an inner segment and the space after it.
  double get period => radius * 0.4;

  /// How far the sweep runs up from [anchor]. Its end is soft.
  double get up => radius * 2.75;

  /// And down.
  double get down => radius * 2.3;

  /// The sweep's centre.
  Offset get centre => anchor + Offset(radius, 0);

  /// The bounds of the whole circle the sweep is a part of.
  Rect get outside => Rect.fromCircle(center: centre, radius: radius + 2 * band + gap);

  /// The open space for the note, inside the bands.
  Rect get inside {
    final half = (radius - 2 * band - gap) * 0.76;
    final right = math.min(size.width - 16, centre.dx + half);
    return Rect.fromLTRB(centre.dx - half, centre.dy - half, right, centre.dy + half);
  }

  @override
  bool operator ==(Object other) => other is StrobeGeometry && other.size == size;

  @override
  int get hashCode => size.hashCode;
}
