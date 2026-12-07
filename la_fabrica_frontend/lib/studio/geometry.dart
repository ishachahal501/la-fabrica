import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Printable area in "design units". 260 x 300 units represent roughly 12 x 14 inches.
const double kPrintW = 260.0;
const double kPrintH = 300.0;

/// Where the print area sits on the 480 x 540 garment artboard.
const Offset kPrintOrigin = Offset(110.0, 130.0);
const Size kArtboardSize = Size(480.0, 540.0);

/// Real-world size the print area stands for (used for honest resolution numbers).
const double kPrintInchesW = 12.0;
const double kPrintInchesH = 14.0;

double degToRad(double d) => d * math.pi / 180.0;
double radToDeg(double r) => r * 180.0 / math.pi;

/// Normalises an angle to the range (-180, 180].
double normalizeDeg(double d) {
  double v = d % 360.0;
  if (v > 180.0) v -= 360.0;
  if (v <= -180.0) v += 360.0;
  return v;
}

Offset rotateOffset(Offset v, double rad) {
  final double c = math.cos(rad);
  final double s = math.sin(rad);
  return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
}

/// The on-canvas rectangle of an element: centre, half size (already scaled) and rotation.
class ElementFrame {
  const ElementFrame({
    required this.center,
    required this.halfW,
    required this.halfH,
    required this.rotation,
  });

  final Offset center; // design space
  final double halfW;
  final double halfH;
  final double rotation; // radians

  /// Corners in order: top-left, top-right, bottom-right, bottom-left.
  List<Offset> corners() {
    final List<Offset> local = <Offset>[
      Offset(-halfW, -halfH),
      Offset(halfW, -halfH),
      Offset(halfW, halfH),
      Offset(-halfW, halfH),
    ];
    return local.map((Offset p) => center + rotateOffset(p, rotation)).toList();
  }

  bool contains(Offset point, {double inflate = 0.0}) {
    final Offset local = rotateOffset(point - center, -rotation);
    return local.dx.abs() <= halfW + inflate && local.dy.abs() <= halfH + inflate;
  }

  /// Axis-aligned bounding box of the rotated rectangle.
  Rect bounds() {
    final List<Offset> c = corners();
    double minX = c.first.dx, maxX = c.first.dx, minY = c.first.dy, maxY = c.first.dy;
    for (final Offset p in c) {
      minX = math.min(minX, p.dx);
      maxX = math.max(maxX, p.dx);
      minY = math.min(minY, p.dy);
      maxY = math.max(maxY, p.dy);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}

/// A smart-guide line shown while dragging. [vertical] lines have a fixed x, horizontal ones a fixed y.
class GuideLine {
  const GuideLine({required this.vertical, required this.position});
  final bool vertical;
  final double position; // design space
}
