import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:la_fabrica_frontend/studio/geometry.dart';

void main() {
  group('angles', () {
    test('normalizeDeg wraps into (-180, 180]', () {
      expect(normalizeDeg(190), closeTo(-170, 1e-9));
      expect(normalizeDeg(-190), closeTo(170, 1e-9));
      expect(normalizeDeg(360), closeTo(0, 1e-9));
      expect(normalizeDeg(180), closeTo(180, 1e-9));
    });

    test('rotateOffset turns a vector', () {
      final Offset r = rotateOffset(const Offset(1, 0), math.pi / 2);
      expect(r.dx, closeTo(0, 1e-9));
      expect(r.dy, closeTo(1, 1e-9));
    });
  });

  group('ElementFrame', () {
    const ElementFrame flat = ElementFrame(center: Offset(100, 100), halfW: 20, halfH: 5, rotation: 0);

    test('contains uses the rotated rectangle', () {
      final ElementFrame turned = ElementFrame(
        center: const Offset(100, 100),
        halfW: 20,
        halfH: 5,
        rotation: math.pi / 4,
      );
      final Offset onLongAxis = Offset(100 + 18 * math.cos(math.pi / 4), 100 + 18 * math.sin(math.pi / 4));
      expect(turned.contains(onLongAxis), isTrue);
      expect(turned.contains(const Offset(118, 100)), isFalse);
      expect(flat.contains(const Offset(118, 100)), isTrue);
    });

    test('inflate widens the hit area', () {
      expect(flat.contains(const Offset(100, 108)), isFalse);
      expect(flat.contains(const Offset(100, 108), inflate: 4), isTrue);
    });

    test('bounds of an unrotated frame', () {
      final Rect b = flat.bounds();
      expect(b.left, closeTo(80, 1e-9));
      expect(b.right, closeTo(120, 1e-9));
      expect(b.top, closeTo(95, 1e-9));
      expect(b.bottom, closeTo(105, 1e-9));
    });

    test('bounds of a frame rotated 90 degrees swap width and height', () {
      final Rect b = ElementFrame(
        center: const Offset(100, 100),
        halfW: 20,
        halfH: 5,
        rotation: math.pi / 2,
      ).bounds();
      expect(b.width, closeTo(10, 1e-9));
      expect(b.height, closeTo(40, 1e-9));
    });
  });
}
