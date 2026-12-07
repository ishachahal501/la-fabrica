import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/design_element.dart';
import '../widgets/apparel_mockup.dart';
import 'editor_controller.dart';
import 'geometry.dart';

const Color kAccent = Color(0xffd9ee57);
const Color kStageBg = Color(0xff0e100e);

// =============================================================================================
// What gets exported: the garment and the artwork, with no editing overlays.
// =============================================================================================

class ArtboardView extends StatelessWidget {
  const ArtboardView({super.key, required this.controller});

  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final EditorController c = controller;
    return RepaintBoundary(
      key: c.artboardKey,
      child: ApparelMockup(
        type: c.apparelType,
        color: c.garmentColor,
        large: true,
        transparentGarment: c.exportMode == ExportMode.print,
        child: SizedBox(
          width: kPrintW,
          height: kPrintH,
          child: RepaintBoundary(
            key: c.printKey,
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                for (final DesignElement e in c.elements)
                  if (!e.hidden) ElementView(key: ValueKey<String>(e.id), controller: c, element: e),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ElementView extends StatelessWidget {
  const ElementView({super.key, required this.controller, required this.element});

  final EditorController controller;
  final DesignElement element;

  @override
  Widget build(BuildContext context) {
    final DesignElement e = element;
    final Size size = controller.sizeOf(e);
    return Positioned(
      left: e.x,
      top: e.y,
      width: size.width,
      height: size.height,
      child: Opacity(
        opacity: e.opacity.clamp(0.0, 1.0).toDouble(),
        child: Transform(
          alignment: Alignment.center,
          transform: Matrix4.rotationZ(degToRad(e.rotation))
              .multiplied(Matrix4.diagonal3Values(e.scale, e.scale, 1.0)),
          child: _body(e, size),
        ),
      ),
    );
  }

  Widget _body(DesignElement e, Size size) {
    switch (e.type) {
      case ElementType.text:
        return RichText(
          text: TextSpan(text: e.content, style: controller.textStyleFor(e)),
          textAlign: e.textAlign,
          textDirection: TextDirection.ltr,
          softWrap: false,
          overflow: TextOverflow.visible,
        );
      case ElementType.shape:
        switch (e.shapeType) {
          case ShapeType.circle:
            return DecoratedBox(decoration: BoxDecoration(color: e.color, shape: BoxShape.circle));
          case ShapeType.square:
          case ShapeType.rectangle:
          case ShapeType.line:
            return ColoredBox(color: e.color);
        }
      case ElementType.image:
        final bytes = controller.imageBytesFor(e);
        if (bytes == null) {
          return Icon(Icons.broken_image_outlined, size: math.min(size.width, size.height), color: e.color);
        }
        return Semantics(
          image: true,
          label: e.altText.isEmpty ? 'Uploaded artwork' : e.altText,
          child: Image.memory(
            bytes,
            width: size.width,
            height: size.height,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            excludeFromSemantics: true,
          ),
        );
    }
  }
}

// =============================================================================================
// Selection handles (computed in screen space so they stay the same size at every zoom)
// =============================================================================================

class HandleLayout {
  const HandleLayout({
    required this.corners,
    required this.rotationHandle,
    required this.topMid,
    required this.center,
  });

  final List<Offset> corners; // top-left, top-right, bottom-right, bottom-left
  final Offset rotationHandle;
  final Offset topMid;
  final Offset center;
}

HandleLayout handleLayoutFor(EditorController c, DesignElement e) {
  final ElementFrame f = c.frameOf(e);
  final List<Offset> cs = f.corners().map(c.designToScreen).toList();
  final Offset topMid = (cs[0] + cs[1]) / 2.0;
  final Offset up = rotateOffset(const Offset(0, -1), f.rotation);
  return HandleLayout(
    corners: cs,
    rotationHandle: topMid + up * 32.0,
    topMid: topMid,
    center: c.designToScreen(f.center),
  );
}

// =============================================================================================
// Overlay painter: grid, print area, guides, selection. Lives outside the exported boundary.
// =============================================================================================

class StageOverlayPainter extends CustomPainter {
  StageOverlayPainter(this.c) : super(repaint: c);

  final EditorController c;

  @override
  void paint(Canvas canvas, Size size) {
    _paintGrid(canvas, size);
    if (c.exportMode != ExportMode.none) return;
    _paintPrintArea(canvas);
    _paintGuides(canvas);
    _paintSelection(canvas);
  }

  void _paintGrid(Canvas canvas, Size size) {
    const double gap = 28.0;
    final Paint dot = Paint()
      ..color = const Color(0x14ffffff)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final List<Offset> pts = <Offset>[];
    final double ox = c.pan.dx % gap;
    final double oy = c.pan.dy % gap;
    for (double x = ox; x < size.width; x += gap) {
      for (double y = oy; y < size.height; y += gap) {
        pts.add(Offset(x, y));
      }
    }
    canvas.drawPoints(PointMode.points, pts, dot);
  }

  void _paintPrintArea(Canvas canvas) {
    final Offset tl = c.designToScreen(Offset.zero);
    final Rect r = Rect.fromLTWH(tl.dx, tl.dy, kPrintW * c.zoom, kPrintH * c.zoom);
    final Paint p = Paint()
      ..color = const Color(0x99d9ee57)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final Path path = Path()..addRect(r);
    for (final metric in path.computeMetrics()) {
      double d = 0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, math.min(d + 6.0, metric.length)), p);
        d += 11.0;
      }
    }
    final TextPainter label = TextPainter(
      text: const TextSpan(
        text: 'PRINT AREA  12 x 14 in',
        style: TextStyle(color: Color(0xccd9ee57), fontSize: 10, letterSpacing: 0.8, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, Offset(r.left, r.top - 16.0));
    label.dispose();
  }

  void _paintGuides(Canvas canvas) {
    if (c.guides.isEmpty) return;
    final Paint p = Paint()
      ..color = const Color(0xffff4fd8)
      ..strokeWidth = 1.2;
    for (final GuideLine g in c.guides) {
      if (g.vertical) {
        canvas.drawLine(c.designToScreen(Offset(g.position, -14)), c.designToScreen(Offset(g.position, kPrintH + 14)), p);
      } else {
        canvas.drawLine(c.designToScreen(Offset(-14, g.position)), c.designToScreen(Offset(kPrintW + 14, g.position)), p);
      }
    }
  }

  void _paintSelection(Canvas canvas) {
    final DesignElement? e = c.selected;
    if (e == null || e.hidden) return;
    final HandleLayout h = handleLayoutFor(c, e);
    final Path outline = Path()..addPolygon(h.corners, true);

    final Paint stroke = Paint()
      ..color = e.locked ? const Color(0xff9aa096) : kAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawPath(outline, stroke);
    if (e.locked) return;

    // rotation stem + handle
    canvas.drawLine(h.topMid, h.rotationHandle, stroke);
    final Paint fill = Paint()..color = Colors.white;
    final Paint ring = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawCircle(h.rotationHandle, 8.0, fill);
    canvas.drawCircle(h.rotationHandle, 8.0, ring);
    final Paint arrow = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawArc(Rect.fromCircle(center: h.rotationHandle, radius: 3.6), -2.6, 4.6, false, arrow);

    // corner handles
    for (final Offset corner in h.corners) {
      final Rect sq = Rect.fromCenter(center: corner, width: 12, height: 12);
      canvas.drawRect(sq, fill);
      canvas.drawRect(sq, ring);
    }
  }

  @override
  bool shouldRepaint(covariant StageOverlayPainter oldDelegate) => oldDelegate.c != c;
}

// =============================================================================================
// The interactive stage
// =============================================================================================

enum _DragMode { none, move, resize, rotate, panView, pinch }

class CanvasStage extends StatefulWidget {
  const CanvasStage({super.key, required this.controller, required this.onEditText});

  final EditorController controller;
  final VoidCallback onEditText;

  @override
  State<CanvasStage> createState() => _CanvasStageState();
}

class _CanvasStageState extends State<CanvasStage> {
  EditorController get c => widget.controller;

  final ValueNotifier<MouseCursor> _cursor = ValueNotifier<MouseCursor>(SystemMouseCursors.basic);

  _DragMode _mode = _DragMode.none;
  Offset _downPos = Offset.zero; // exact pointer-down position, used for hit testing
  Offset _startFocal = Offset.zero;
  Offset _startPan = Offset.zero;
  double _startZoom = 1.0;
  Offset _pinchArtPoint = Offset.zero;
  Offset _startCenter = Offset.zero; // design space
  Offset _startCenterScreen = Offset.zero;
  double _startRotation = 0.0;
  double _startScale = 1.0;
  double _startDist = 1.0;
  double _startAngle = 0.0;
  Offset _lastTapPos = Offset.zero;
  DateTime _lastTapAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void dispose() {
    _cursor.dispose();
    super.dispose();
  }

  // ---- hit testing ---------------------------------------------------------------------

  String? _handleAt(Offset p, DesignElement e) {
    final HandleLayout h = handleLayoutFor(c, e);
    const double radius = 16.0;
    if ((p - h.rotationHandle).distance <= radius) return 'rot';
    const List<String> names = <String>['tl', 'tr', 'br', 'bl'];
    for (int i = 0; i < 4; i++) {
      if ((p - h.corners[i]).distance <= radius) return names[i];
    }
    return null;
  }

  DesignElement? _elementAt(Offset screenPoint) {
    final Offset d = c.screenToDesign(screenPoint);
    final double inflate = 6.0 / c.zoom;
    final DesignElement? sel = c.selected;
    if (sel != null && !sel.hidden && !sel.locked && c.frameOf(sel).contains(d, inflate: inflate)) {
      return sel;
    }
    for (int i = c.elements.length - 1; i >= 0; i--) {
      final DesignElement e = c.elements[i];
      if (e.hidden || e.locked) continue;
      if (c.frameOf(e).contains(d, inflate: inflate)) return e;
    }
    return null;
  }

  // ---- pointer events ------------------------------------------------------------------

  void _onPointerDown(PointerDownEvent e) {
    _downPos = e.localPosition;
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    final bool ctrl =
        HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    if (ctrl) {
      c.zoomAt(math.exp(-e.scrollDelta.dy * 0.0025), e.localPosition);
    } else {
      c.panBy(Offset(-e.scrollDelta.dx, -e.scrollDelta.dy));
    }
  }

  void _onHover(PointerHoverEvent ev) {
    MouseCursor cur = SystemMouseCursors.basic;
    if (c.spaceHeld) {
      cur = SystemMouseCursors.grab;
    } else {
      final DesignElement? sel = c.selected;
      final String? h = (sel != null && !sel.locked && !sel.hidden) ? _handleAt(ev.localPosition, sel) : null;
      if (h == 'rot') {
        cur = SystemMouseCursors.grab;
      } else if (h == 'tl' || h == 'br') {
        cur = SystemMouseCursors.resizeUpLeftDownRight;
      } else if (h == 'tr' || h == 'bl') {
        cur = SystemMouseCursors.resizeUpRightDownLeft;
      } else if (_elementAt(ev.localPosition) != null) {
        cur = SystemMouseCursors.move;
      }
    }
    if (_cursor.value != cur) _cursor.value = cur;
  }

  // ---- gestures ------------------------------------------------------------------------

  void _beginPinch(Offset focal) {
    _mode = _DragMode.pinch;
    _startZoom = c.zoom;
    _startFocal = focal;
    _pinchArtPoint = (focal - c.pan) / c.zoom;
  }

  void _onScaleStart(ScaleStartDetails d) {
    if (d.pointerCount >= 2) {
      _beginPinch(d.localFocalPoint);
      return;
    }
    final Offset p = _downPos;
    if (c.spaceHeld) {
      _mode = _DragMode.panView;
      _startFocal = p;
      _startPan = c.pan;
      return;
    }

    final DesignElement? sel = c.selected;
    if (sel != null && !sel.locked && !sel.hidden) {
      final String? h = _handleAt(p, sel);
      if (h != null) {
        final HandleLayout layout = handleLayoutFor(c, sel);
        _startCenterScreen = layout.center;
        _startRotation = sel.rotation;
        _startScale = sel.scale;
        _startDist = math.max(1.0, (p - layout.center).distance);
        _startAngle = math.atan2(p.dy - layout.center.dy, p.dx - layout.center.dx);
        _mode = h == 'rot' ? _DragMode.rotate : _DragMode.resize;
        c.beginGesture();
        return;
      }
    }

    final DesignElement? hit = _elementAt(p);
    if (hit != null) {
      c.select(hit.id);
      _mode = _DragMode.move;
      _startFocal = p;
      _startCenter = c.frameOf(hit).center;
      c.beginGesture();
      return;
    }

    _mode = _DragMode.panView;
    _startFocal = p;
    _startPan = c.pan;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2) {
      if (_mode != _DragMode.pinch) {
        c.endGesture();
        _beginPinch(d.localFocalPoint);
      }
      final double nz = (_startZoom * d.scale).clamp(0.2, 5.0).toDouble();
      c.setView(nz, d.localFocalPoint - _pinchArtPoint * nz);
      return;
    }
    if (_mode == _DragMode.pinch) return; // one finger left after a pinch: wait for the end

    final Offset cur = d.localFocalPoint;
    final DesignElement? el = c.selected;

    switch (_mode) {
      case _DragMode.panView:
        c.setView(c.zoom, _startPan + (cur - _startFocal));
      case _DragMode.move:
        if (el == null) return;
        Offset delta = (cur - _startFocal) / c.zoom;
        if (HardwareKeyboard.instance.isShiftPressed) {
          delta = delta.dx.abs() > delta.dy.abs() ? Offset(delta.dx, 0) : Offset(0, delta.dy);
        }
        Offset center = _startCenter + delta;
        if (HardwareKeyboard.instance.isAltPressed) {
          c.guides = <GuideLine>[];
        } else {
          center = c.snapMove(el, center);
        }
        c.setCenter(el, center);
        c.touch();
      case _DragMode.resize:
        if (el == null) return;
        final double dist = math.max(1.0, (cur - _startCenterScreen).distance);
        el.scale = (_startScale * dist / _startDist).clamp(0.1, 10.0).toDouble();
        c.touch();
      case _DragMode.rotate:
        if (el == null) return;
        final double angle = math.atan2(cur.dy - _startCenterScreen.dy, cur.dx - _startCenterScreen.dx);
        double deg = radToDeg(angle - _startAngle) + _startRotation;
        if (HardwareKeyboard.instance.isShiftPressed) {
          deg = (deg / 15.0).round() * 15.0;
        } else {
          final double near = (deg / 45.0).round() * 45.0;
          if ((deg - near).abs() < 3.0) deg = near;
        }
        el.rotation = normalizeDeg(deg);
        c.touch();
      case _DragMode.pinch:
      case _DragMode.none:
        break;
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    c.endGesture();
    _mode = _DragMode.none;
  }

  void _onTapUp(TapUpDetails d) {
    final Offset p = d.localPosition;
    final DateTime now = DateTime.now();
    final bool isDouble =
        now.difference(_lastTapAt).inMilliseconds < 350 && (p - _lastTapPos).distance < 14.0;
    _lastTapAt = now;
    _lastTapPos = p;

    final DesignElement? sel = c.selected;
    if (sel != null && !sel.locked && !sel.hidden && _handleAt(p, sel) != null) return;

    final DesignElement? hit = _elementAt(p);
    c.select(hit?.id);
    if (isDouble && hit != null && hit.type == ElementType.text) widget.onEditText();
  }

  // ---- build ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints cons) {
        c.setStageSize(Size(cons.maxWidth, cons.maxHeight));
        return Listener(
          onPointerDown: _onPointerDown,
          onPointerSignal: _onSignal,
          child: ValueListenableBuilder<MouseCursor>(
            valueListenable: _cursor,
            builder: (BuildContext context, MouseCursor cursor, Widget? _) => MouseRegion(
              cursor: cursor,
              onHover: _onHover,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: _onScaleStart,
                onScaleUpdate: _onScaleUpdate,
                onScaleEnd: _onScaleEnd,
                onTapUp: _onTapUp,
                child: ClipRect(
                  child: Stack(
                    children: <Widget>[
                      const Positioned.fill(child: ColoredBox(color: kStageBg)),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ListenableBuilder(
                            listenable: c,
                            builder: (BuildContext context, Widget? _) => Transform(
                              transform: Matrix4.translationValues(c.pan.dx, c.pan.dy, 0.0)
                                  .multiplied(Matrix4.diagonal3Values(c.zoom, c.zoom, 1.0)),
                              child: Align(
                                alignment: Alignment.topLeft,
                                child: ArtboardView(controller: c),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(child: CustomPaint(painter: StageOverlayPainter(c))),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ListenableBuilder(
                            listenable: c,
                            builder: (BuildContext context, Widget? _) => c.elements.isEmpty
                                ? const Align(
                                    alignment: Alignment(0, 0.82),
                                    child: Text(
                                      'Add text, a shape or an image to begin',
                                      style: TextStyle(color: Color(0xffb4b8ae), fontSize: 14),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
