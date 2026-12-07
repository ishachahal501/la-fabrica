import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../models/design_element.dart';
import '../models/design_project.dart';
import '../services/api_service.dart';
import '../utils/image_helper.dart';
import 'geometry.dart';

enum LoadState { loading, ready, failed }

enum SaveState { idle, saving, saved, error }

enum ExportMode { none, print, mockup }

class _Snapshot {
  _Snapshot({
    required this.elements,
    required this.colorways,
    required this.activeColorwayId,
    required this.apparelType,
    required this.selectedId,
  });

  final List<DesignElement> elements;
  final List<GarmentColorway> colorways;
  final String activeColorwayId;
  final ApparelType apparelType;
  final String? selectedId;
}

class _CachedImage {
  _CachedImage(this.source, this.bytes);
  final String source;
  final Uint8List bytes;
}

/// Owns everything about one open design: its content, selection, undo history, the zoom/pan
/// of the canvas, autosave and export capture. Widgets listen to it and rebuild only themselves,
/// so dragging an element no longer rebuilds the whole screen.
class EditorController extends ChangeNotifier {
  EditorController({required this.project, ApiService? api})
      : api = api ?? ApiService(),
        apparelType = project.type;

  final DesignProject project;
  final ApiService api;

  // ---- keys used to capture images for export --------------------------------------------
  final GlobalKey artboardKey = GlobalKey();
  final GlobalKey printKey = GlobalKey();

  // ---- loading ---------------------------------------------------------------------------
  LoadState loadState = LoadState.loading;
  String? loadError;

  // ---- design content --------------------------------------------------------------------
  ApparelType apparelType;
  List<DesignElement> elements = <DesignElement>[];
  List<GarmentColorway> colorways = <GarmentColorway>[];
  String activeColorwayId = '';
  String? selectedId;

  // ---- save state ------------------------------------------------------------------------
  bool dirty = false;
  SaveState saveState = SaveState.idle;
  String? saveMessage;
  DateTime? lastSavedAt;
  int _revision = 0;
  bool _saving = false;
  bool _savePending = false;
  Timer? _autosaveTimer;

  // ---- history ---------------------------------------------------------------------------
  final List<_Snapshot> _undoStack = <_Snapshot>[];
  final List<_Snapshot> _redoStack = <_Snapshot>[];
  bool _gestureOpen = false;
  String? _lastEditGroup;
  DateTime _lastEditAt = DateTime.fromMillisecondsSinceEpoch(0);

  // ---- view (zoom / pan) -----------------------------------------------------------------
  double zoom = 1.0;
  Offset pan = Offset.zero;
  Size stageSize = Size.zero;
  bool userMovedView = false;
  bool _viewReady = false;

  // ---- transient UI state ----------------------------------------------------------------
  ExportMode exportMode = ExportMode.none;
  List<GuideLine> guides = <GuideLine>[];
  bool snapEnabled = true;
  bool focusMode = false;
  bool spaceHeld = false;
  int textFocusTick = 0;

  int _idCounter = 0;
  bool _disposed = false;
  final Map<String, Size> _textSizeCache = <String, Size>{};
  final Map<String, _CachedImage> _imageCache = <String, _CachedImage>{};

  // =========================================================================================
  // Derived values
  // =========================================================================================

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  DesignElement? get selected {
    final String? id = selectedId;
    if (id == null) return null;
    for (final DesignElement e in elements) {
      if (e.id == id) return e;
    }
    return null;
  }

  GarmentColorway? get activeColorway {
    for (final GarmentColorway c in colorways) {
      if (c.id == activeColorwayId) return c;
    }
    return colorways.isEmpty ? null : colorways.first;
  }

  Color get garmentColor => activeColorway?.color ?? project.color;

  /// A readable default ink colour for the current garment.
  Color get inkColor =>
      garmentColor.computeLuminance() < 0.45 ? Colors.white : const Color(0xff181a18);

  bool get hasArtworkOutsidePrintArea {
    for (final DesignElement e in elements) {
      if (e.hidden) continue;
      final Rect b = frameOf(e).bounds();
      if (b.left < -0.5 || b.top < -0.5 || b.right > kPrintW + 0.5 || b.bottom > kPrintH + 0.5) {
        return true;
      }
    }
    return false;
  }

  String _newId() {
    _idCounter++;
    return '${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }

  // =========================================================================================
  // Element sizing (so selection boxes always match what is drawn)
  // =========================================================================================

  TextStyle textStyleFor(DesignElement e) => TextStyle(
        color: e.color,
        fontSize: e.fontSize,
        fontWeight: e.fontWeight,
        letterSpacing: 1.2,
      );

  Size sizeOf(DesignElement e) {
    switch (e.type) {
      case ElementType.text:
        final String key =
            '${e.content}|${e.fontSize}|${e.fontWeight.value}|${e.textAlign.index}';
        final Size? hit = _textSizeCache[key];
        if (hit != null) return hit;
        if (_textSizeCache.length > 300) _textSizeCache.clear();
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: e.content.isEmpty ? ' ' : e.content,
            style: TextStyle(
              fontSize: e.fontSize,
              fontWeight: e.fontWeight,
              letterSpacing: 1.2,
            ),
          ),
          textAlign: e.textAlign,
          textDirection: TextDirection.ltr,
        )..layout();
        final Size measured = Size(tp.width.ceilToDouble() + 2.0, tp.height.ceilToDouble());
        tp.dispose();
        _textSizeCache[key] = measured;
        return measured;
      case ElementType.shape:
        switch (e.shapeType) {
          case ShapeType.circle:
          case ShapeType.rectangle:
            return Size(e.width, e.height);
          case ShapeType.square:
            return Size(e.width, e.width);
          case ShapeType.line:
            return Size(e.width, math.max(e.strokeWidth, 1.0));
        }
      case ElementType.image:
        return Size(e.width, e.height);
    }
  }

  ElementFrame frameOf(DesignElement e) {
    final Size s = sizeOf(e);
    return ElementFrame(
      center: Offset(e.x + s.width / 2.0, e.y + s.height / 2.0),
      halfW: s.width * e.scale / 2.0,
      halfH: s.height * e.scale / 2.0,
      rotation: degToRad(e.rotation),
    );
  }

  void setCenter(DesignElement e, Offset center) {
    final Size s = sizeOf(e);
    e.x = center.dx - s.width / 2.0;
    e.y = center.dy - s.height / 2.0;
  }

  Uint8List? imageBytesFor(DesignElement e) {
    final String? src = e.imageData;
    if (src == null || !src.startsWith('data:image')) return null;
    final _CachedImage? hit = _imageCache[e.id];
    if (hit != null && identical(hit.source, src)) return hit.bytes;
    try {
      final Uint8List bytes = base64Decode(src.split(',').last);
      _imageCache[e.id] = _CachedImage(src, bytes);
      return bytes;
    } catch (_) {
      return null;
    }
  }

  // =========================================================================================
  // Loading (never falls back to a blank canvas for a design that exists on the server)
  // =========================================================================================

  Future<void> load() async {
    loadState = LoadState.loading;
    loadError = null;
    notifyListeners();

    String? jsonStr = project.designData;
    final bool needsRemote =
        (jsonStr == null || jsonStr.trim().isEmpty || jsonStr == '{}') && project.id != null;

    if (needsRemote) {
      final Map<String, dynamic>? remote = await api.getDesignById(project.id!);
      if (remote == null) {
        loadState = LoadState.failed;
        loadError = 'Could not load this design. Check your connection and try again.';
        notifyListeners();
        return;
      }
      jsonStr = remote['designData']?.toString();
    }

    try {
      if (jsonStr != null && jsonStr.trim().isNotEmpty && jsonStr != '{}') {
        final dynamic decoded = jsonDecode(jsonStr);
        if (decoded is Map<String, dynamic>) {
          final String? typeStr = decoded['apparelType']?.toString();
          if (typeStr != null) {
            apparelType = ApparelType.values.firstWhere(
              (ApparelType t) => t.name == typeStr,
              orElse: () => project.type,
            );
          }
          if (decoded['colorways'] is List && (decoded['colorways'] as List).isNotEmpty) {
            colorways = (decoded['colorways'] as List)
                .map((dynamic c) => GarmentColorway.fromJson(Map<String, dynamic>.from(c as Map)))
                .toList();
          }
          activeColorwayId = decoded['activeColorwayId']?.toString() ?? '';
          if (decoded['elements'] is List) {
            elements = (decoded['elements'] as List)
                .map((dynamic e) => DesignElement.fromJson(Map<String, dynamic>.from(e as Map)))
                .toList();
          }
        }
      }
    } catch (e) {
      debugPrint('Error parsing designData: $e');
      if (project.id != null) {
        loadState = LoadState.failed;
        loadError = 'This design could not be read, so it was left untouched.';
        notifyListeners();
        return;
      }
    }

    if (colorways.isEmpty) {
      colorways = <GarmentColorway>[
        GarmentColorway(id: 'c_primary', name: 'Primary garment', color: project.color, isPrimary: true),
        GarmentColorway(id: 'c_cream', name: 'Vintage Cream', color: const Color(0xfff3f0e6)),
        GarmentColorway(id: 'c_navy', name: 'Deep Navy', color: const Color(0xff1c2538)),
        GarmentColorway(id: 'c_heather', name: 'Heather Grey', color: const Color(0xff94979e)),
      ];
      activeColorwayId = 'c_primary';
    } else if (!colorways.any((GarmentColorway c) => c.id == activeColorwayId)) {
      activeColorwayId = colorways.first.id;
    }

    loadState = LoadState.ready;
    dirty = false;
    saveState = SaveState.idle;
    _viewReady = false;
    if (stageSize != Size.zero) _fit();
    notifyListeners();
  }

  // =========================================================================================
  // History
  // =========================================================================================

  _Snapshot _snapshot() => _Snapshot(
        elements: elements.map((DesignElement e) => e.clone()).toList(),
        colorways: colorways.map((GarmentColorway c) => c.clone()).toList(),
        activeColorwayId: activeColorwayId,
        apparelType: apparelType,
        selectedId: selectedId,
      );

  void _restore(_Snapshot s) {
    elements = s.elements.map((DesignElement e) => e.clone()).toList();
    colorways = s.colorways.map((GarmentColorway c) => c.clone()).toList();
    activeColorwayId = s.activeColorwayId;
    apparelType = s.apparelType;
    selectedId = elements.any((DesignElement e) => e.id == s.selectedId) ? s.selectedId : null;
  }

  void pushHistory() {
    _undoStack.add(_snapshot());
    if (_undoStack.length > 100) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  /// Call once when a drag/resize/rotate starts: one undo step for the whole gesture.
  void beginGesture() {
    if (_gestureOpen) return;
    _gestureOpen = true;
    pushHistory();
  }

  void endGesture() {
    _gestureOpen = false;
    if (guides.isNotEmpty) {
      guides = <GuideLine>[];
      notifyListeners();
    }
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_snapshot());
    _restore(_undoStack.removeLast());
    _lastEditGroup = null;
    _touch();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_snapshot());
    _restore(_redoStack.removeLast());
    _lastEditGroup = null;
    _touch();
  }

  /// Applies a property edit. Repeated edits of the same property within a second (slider
  /// drags, typing) share one undo step.
  void edit(DesignElement e, void Function(DesignElement) change, {String? group}) {
    final DateTime now = DateTime.now();
    final String? g = group == null ? null : '${e.id}:$group';
    final bool continuing =
        g != null && g == _lastEditGroup && now.difference(_lastEditAt).inMilliseconds < 1000;
    if (!_gestureOpen && !continuing) pushHistory();
    _lastEditGroup = g;
    _lastEditAt = now;
    change(e);
    _touch();
  }

  void _touch() {
    _revision++;
    dirty = true;
    if (saveState == SaveState.saved) saveState = SaveState.idle;
    _scheduleAutosave(const Duration(milliseconds: 2500));
    notifyListeners();
  }

  /// Marks a change that already happened without extra history handling (used by drags).
  void touch() => _touch();

  // =========================================================================================
  // Selection and element actions
  // =========================================================================================

  void select(String? id) {
    if (selectedId == id) return;
    selectedId = id;
    notifyListeners();
  }

  Offset get _printCenter => const Offset(kPrintW / 2, kPrintH / 2);

  void addText() {
    pushHistory();
    final DesignElement e = DesignElement(
      id: _newId(),
      type: ElementType.text,
      content: 'Your text',
      fontSize: 32,
      color: inkColor,
      fontWeight: FontWeight.w800,
    );
    setCenter(e, _printCenter);
    elements.add(e);
    selectedId = e.id;
    textFocusTick++;
    _touch();
  }

  void addShape(ShapeType type) {
    pushHistory();
    final DesignElement e = DesignElement(
      id: _newId(),
      type: ElementType.shape,
      shapeType: type,
      color: inkColor,
      width: switch (type) {
        ShapeType.line => 160.0,
        ShapeType.rectangle => 140.0,
        _ => 100.0,
      },
      height: switch (type) {
        ShapeType.rectangle => 90.0,
        _ => 100.0,
      },
      strokeWidth: 4.0,
    );
    setCenter(e, _printCenter);
    elements.add(e);
    selectedId = e.id;
    _touch();
  }

  /// Returns null on success, or a message that can be shown to the person.
  Future<String?> addImage(Uint8List raw) async {
    try {
      final String dataUri = await ImageHelper.processAndCompressImage(raw);
      final Uint8List bytes = base64Decode(dataUri.split(',').last);
      final ui.Codec codec = await ui.instantiateImageCodec(bytes);
      final ui.FrameInfo frame = await codec.getNextFrame();
      final double w = frame.image.width.toDouble();
      final double h = frame.image.height.toDouble();
      frame.image.dispose();
      codec.dispose();

      const double box = 180.0;
      final double ratio = math.min(box / w, box / h);
      pushHistory();
      final DesignElement e = DesignElement(
        id: _newId(),
        type: ElementType.image,
        imageData: dataUri,
        width: (w * ratio).roundToDouble(),
        height: (h * ratio).roundToDouble(),
      );
      setCenter(e, _printCenter);
      elements.add(e);
      selectedId = e.id;
      _touch();
      return null;
    } on Exception catch (e) {
      return e.toString().replaceFirst('Exception: ', '');
    } catch (e) {
      return 'Could not use that image.';
    }
  }

  /// Replaces the picture of an image element, keeping its width. Returns null on success.
  Future<String?> replaceImage(DesignElement e, Uint8List raw) async {
    try {
      final String dataUri = await ImageHelper.processAndCompressImage(raw);
      final Uint8List bytes = base64Decode(dataUri.split(',').last);
      final ui.Codec codec = await ui.instantiateImageCodec(bytes);
      final ui.FrameInfo frame = await codec.getNextFrame();
      final double w = frame.image.width.toDouble();
      final double h = frame.image.height.toDouble();
      frame.image.dispose();
      codec.dispose();
      edit(e, (DesignElement x) {
        x.imageData = dataUri;
        x.height = (x.width * h / w).roundToDouble();
      });
      return null;
    } on Exception catch (err) {
      return err.toString().replaceFirst('Exception: ', '');
    } catch (_) {
      return 'Could not use that image.';
    }
  }

  void deleteSelected() {
    final DesignElement? e = selected;
    if (e == null) return;
    pushHistory();
    elements.removeWhere((DesignElement x) => x.id == e.id);
    _imageCache.remove(e.id);
    selectedId = null;
    _touch();
  }

  void duplicateSelected() {
    final DesignElement? e = selected;
    if (e == null) return;
    pushHistory();
    final Map<String, dynamic> json = e.toJson();
    json['id'] = _newId();
    final DesignElement copy = DesignElement.fromJson(json);
    copy.x += 14;
    copy.y += 14;
    copy.locked = false;
    elements.insert(elements.indexWhere((DesignElement x) => x.id == e.id) + 1, copy);
    selectedId = copy.id;
    _touch();
  }

  void toggleLock(DesignElement e) {
    edit(e, (DesignElement x) => x.locked = !x.locked);
  }

  void toggleHidden(DesignElement e) {
    edit(e, (DesignElement x) => x.hidden = !x.hidden);
    if (e.hidden && selectedId == e.id) selectedId = null;
    notifyListeners();
  }

  // ---- layer order ---------------------------------------------------------------------

  /// [oldDisplay]/[newDisplay] are indexes in the layers list, where 0 is the top layer.
  void reorderLayers(int oldDisplay, int newDisplay) {
    if (newDisplay > oldDisplay) newDisplay -= 1;
    final int n = elements.length;
    final int oldIdx = n - 1 - oldDisplay;
    final int newIdx = n - 1 - newDisplay;
    if (oldIdx == newIdx || oldIdx < 0 || oldIdx >= n || newIdx < 0 || newIdx >= n) return;
    pushHistory();
    final DesignElement e = elements.removeAt(oldIdx);
    elements.insert(newIdx, e);
    _touch();
  }

  void moveLayer(DesignElement e, int delta, {bool toEdge = false}) {
    final int i = elements.indexWhere((DesignElement x) => x.id == e.id);
    if (i < 0) return;
    int target = toEdge ? (delta > 0 ? elements.length - 1 : 0) : i + delta;
    target = target.clamp(0, elements.length - 1);
    if (target == i) return;
    pushHistory();
    elements.removeAt(i);
    elements.insert(target, e);
    _touch();
  }

  // ---- placement -----------------------------------------------------------------------

  /// [where]: left, right, top, bottom, center_h, center_v, center. Uses the rotated bounds.
  void align(String where) {
    final DesignElement? e = selected;
    if (e == null || e.locked) return;
    const double margin = 8.0;
    final Rect b = frameOf(e).bounds();
    double dx = 0, dy = 0;
    switch (where) {
      case 'left':
        dx = margin - b.left;
      case 'right':
        dx = kPrintW - margin - b.right;
      case 'top':
        dy = margin - b.top;
      case 'bottom':
        dy = kPrintH - margin - b.bottom;
      case 'center_h':
        dx = kPrintW / 2 - b.center.dx;
      case 'center_v':
        dy = kPrintH / 2 - b.center.dy;
      case 'center':
        dx = kPrintW / 2 - b.center.dx;
        dy = kPrintH / 2 - b.center.dy;
    }
    pushHistory();
    e.x += dx;
    e.y += dy;
    _touch();
  }

  void nudge(double dx, double dy) {
    final DesignElement? e = selected;
    if (e == null || e.locked) return;
    edit(e, (DesignElement x) {
      x.x += dx;
      x.y += dy;
    }, group: 'nudge');
  }

  /// Snaps [proposedCenter] to the print-area edges/centre and to other elements.
  /// Fills [guides] so the canvas can draw the lines that are active.
  Offset snapMove(DesignElement e, Offset proposedCenter) {
    guides = <GuideLine>[];
    if (!snapEnabled) return proposedCenter;

    final Size s = sizeOf(e);
    final Rect probe = ElementFrame(
      center: proposedCenter,
      halfW: s.width * e.scale / 2.0,
      halfH: s.height * e.scale / 2.0,
      rotation: degToRad(e.rotation),
    ).bounds();

    final double threshold = 6.0 / zoom;
    final List<double> xs = <double>[0.0, kPrintW / 2.0, kPrintW];
    final List<double> ys = <double>[0.0, kPrintH / 2.0, kPrintH];
    for (final DesignElement o in elements) {
      if (o.id == e.id || o.hidden) continue;
      final Rect b = frameOf(o).bounds();
      xs.addAll(<double>[b.left, b.center.dx, b.right]);
      ys.addAll(<double>[b.top, b.center.dy, b.bottom]);
    }

    double bestDx = double.infinity;
    double? lineX;
    for (final double mine in <double>[probe.left, probe.center.dx, probe.right]) {
      for (final double t in xs) {
        final double d = t - mine;
        if (d.abs() < threshold && d.abs() < bestDx.abs()) {
          bestDx = d;
          lineX = t;
        }
      }
    }
    double bestDy = double.infinity;
    double? lineY;
    for (final double mine in <double>[probe.top, probe.center.dy, probe.bottom]) {
      for (final double t in ys) {
        final double d = t - mine;
        if (d.abs() < threshold && d.abs() < bestDy.abs()) {
          bestDy = d;
          lineY = t;
        }
      }
    }

    double cx = proposedCenter.dx;
    double cy = proposedCenter.dy;
    if (lineX != null) {
      cx += bestDx;
      guides.add(GuideLine(vertical: true, position: lineX));
    }
    if (lineY != null) {
      cy += bestDy;
      guides.add(GuideLine(vertical: false, position: lineY));
    }
    return Offset(cx, cy);
  }

  // =========================================================================================
  // Garment and colourways
  // =========================================================================================

  void setApparelType(ApparelType t) {
    if (t == apparelType) return;
    pushHistory();
    apparelType = t;
    _touch();
  }

  void switchColorway(GarmentColorway c) {
    if (c.id == activeColorwayId) return;
    pushHistory();
    activeColorwayId = c.id;
    _touch();
  }

  void addColorway(String name, Color color) {
    pushHistory();
    final GarmentColorway c = GarmentColorway(id: 'cw_${_newId()}', name: name, color: color);
    colorways.add(c);
    activeColorwayId = c.id;
    _touch();
  }

  void removeColorway(GarmentColorway c) {
    if (c.isPrimary || colorways.length <= 1) return;
    pushHistory();
    colorways.removeWhere((GarmentColorway x) => x.id == c.id);
    if (activeColorwayId == c.id) activeColorwayId = colorways.first.id;
    _touch();
  }

  /// Gives text a readable colour for the current garment. Returns a short message.
  String optimizeContrast() {
    final bool dark = garmentColor.computeLuminance() < 0.45;
    final Color target = dark ? Colors.white : const Color(0xff181a18);
    pushHistory();
    for (final DesignElement e in elements) {
      if (e.type == ElementType.text) e.color = target;
    }
    _touch();
    return dark ? 'Text set to white for the dark garment' : 'Text set to dark for the light garment';
  }

  // =========================================================================================
  // View (zoom / pan)
  // =========================================================================================

  Offset designToScreen(Offset d) => (d + kPrintOrigin) * zoom + pan;
  Offset screenToDesign(Offset s) => (s - pan) / zoom - kPrintOrigin;

  /// Called from layout. Never notifies (it runs during build); the first call fits the artboard.
  void setStageSize(Size s) {
    if (s == stageSize) return;
    stageSize = s;
    if (!_viewReady || !userMovedView) _fit();
    // Let the toolbar pick up the new zoom value after this frame (we are inside a build now).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }

  void _fit() {
    if (stageSize.width <= 0 || stageSize.height <= 0) return;
    const double margin = 40.0;
    final double zx = (stageSize.width - 2 * margin) / kArtboardSize.width;
    final double zy = (stageSize.height - 2 * margin) / kArtboardSize.height;
    zoom = math.max(0.2, math.min(math.min(zx, zy), 2.0));
    pan = Offset(
      (stageSize.width - kArtboardSize.width * zoom) / 2.0,
      (stageSize.height - kArtboardSize.height * zoom) / 2.0,
    );
    _viewReady = true;
  }

  void fitView() {
    userMovedView = false;
    _fit();
    notifyListeners();
  }

  void notifyView() => notifyListeners();

  void _clampPan() {
    final double w = kArtboardSize.width * zoom;
    final double h = kArtboardSize.height * zoom;
    final double loX = 80.0 - w;
    final double hiX = math.max(loX, stageSize.width - 80.0);
    final double loY = 80.0 - h;
    final double hiY = math.max(loY, stageSize.height - 80.0);
    pan = Offset(pan.dx.clamp(loX, hiX).toDouble(), pan.dy.clamp(loY, hiY).toDouble());
  }

  void zoomAt(double factor, Offset focalScreen) {
    final double nz = (zoom * factor).clamp(0.2, 5.0).toDouble();
    final Offset art = (focalScreen - pan) / zoom;
    zoom = nz;
    pan = focalScreen - art * nz;
    userMovedView = true;
    _clampPan();
    notifyListeners();
  }

  void setZoom(double z) =>
      zoomAt(z / zoom, Offset(stageSize.width / 2.0, stageSize.height / 2.0));

  void panBy(Offset delta) {
    pan += delta;
    userMovedView = true;
    _clampPan();
    notifyListeners();
  }

  /// Sets zoom and pan together (used by two-finger pinch).
  void setView(double newZoom, Offset newPan) {
    zoom = newZoom.clamp(0.2, 5.0).toDouble();
    pan = newPan;
    userMovedView = true;
    _clampPan();
    notifyListeners();
  }

  void toggleFocusMode() {
    focusMode = !focusMode;
    notifyListeners();
  }

  void requestTextEdit() {
    textFocusTick++;
    notifyListeners();
  }

  void setSpaceHeld(bool v) {
    if (spaceHeld == v) return;
    spaceHeld = v;
    notifyListeners();
  }

  // =========================================================================================
  // Saving
  // =========================================================================================

  Map<String, dynamic> _serialize() => <String, dynamic>{
        'apparelType': apparelType.name,
        'apparelColor': hexOf(garmentColor, withAlpha: true),
        'colorways': colorways.map((GarmentColorway c) => c.toJson()).toList(),
        'activeColorwayId': activeColorwayId,
        'elements': elements.map((DesignElement e) => e.toJson()).toList(),
      };

  void _scheduleAutosave(Duration delay) {
    if (loadState != LoadState.ready || project.id == null) return;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(delay, () {
      if (dirty) save();
    });
  }

  /// Saves now. Returns true when the server confirmed the save.
  Future<bool> save() async {
    if (loadState != LoadState.ready) return false;
    if (project.id == null) {
      saveState = SaveState.error;
      saveMessage = 'This design was never created on the server, so it cannot be saved.';
      notifyListeners();
      return false;
    }
    if (_saving) {
      _savePending = true;
      return false;
    }
    _saving = true;
    saveState = SaveState.saving;
    saveMessage = null;
    notifyListeners();

    final int revisionAtStart = _revision;
    final String payload = jsonEncode(_serialize());
    if (payload.length > 2 * 1024 * 1024) {
      _saving = false;
      saveState = SaveState.error;
      saveMessage =
          'The design is over the 2 MB limit. Remove or shrink large images, then it will save.';
      notifyListeners();
      return false;
    }

    final Map<String, dynamic> res = await api.updateDesign(
      project.id!,
      name: project.name,
      apparelType: apparelType.name,
      designData: payload,
    );
    _saving = false;

    final bool ok = res['_id'] != null || res['name'] != null;
    if (ok) {
      if (revisionAtStart == _revision) dirty = false;
      saveState = SaveState.saved;
      lastSavedAt = DateTime.now();
      saveMessage = null;
    } else {
      saveState = SaveState.error;
      saveMessage = res['message']?.toString() ?? 'Could not save. Your changes are kept here.';
      _scheduleAutosave(const Duration(seconds: 8));
    }
    if (_savePending || (ok && dirty)) {
      _savePending = false;
      _scheduleAutosave(const Duration(milliseconds: 800));
    }
    notifyListeners();
    return ok;
  }

  /// Waits for any running save and saves pending changes. True when nothing is left unsaved.
  Future<bool> flush() async {
    if (loadState != LoadState.ready) return true;
    for (int attempt = 0; attempt < 3; attempt++) {
      while (_saving) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      if (!dirty) return true;
      final bool ok = await save();
      if (!ok && saveState == SaveState.error) return false;
    }
    return !dirty;
  }

  // =========================================================================================
  // Export
  // =========================================================================================

  /// Renders the print area (transparent, artwork only) or the garment mock-up to PNG bytes.
  /// Editing overlays live outside the captured areas, so they can never leak into the file.
  Future<Uint8List?> capture(ExportMode mode, {required double pixelRatio}) async {
    exportMode = mode;
    notifyListeners();
    try {
      await WidgetsBinding.instance.endOfFrame;
      final GlobalKey key = mode == ExportMode.print ? printKey : artboardKey;
      final RenderObject? ro = key.currentContext?.findRenderObject();
      if (ro is! RenderRepaintBoundary) return null;
      final ui.Image image = await ro.toImage(pixelRatio: pixelRatio);
      final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data?.buffer.asUint8List();
    } finally {
      exportMode = ExportMode.none;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _autosaveTimer?.cancel();
    super.dispose();
  }
}

/// '#RRGGBB' (or '#AARRGGBB' when [withAlpha]).
String hexOf(Color c, {bool withAlpha = false}) {
  final int v = c.toARGB32();
  final String full = v.toRadixString(16).padLeft(8, '0');
  return withAlpha ? '#$full' : '#${full.substring(2)}'.toUpperCase();
}

/// Parses '#RGB', '#RRGGBB' or '#AARRGGBB'. Returns null when it is not a colour.
Color? parseHexColor(String input) {
  String h = input.trim().replaceAll('#', '');
  if (h.length == 3) h = h.split('').map((String c) => '$c$c').join();
  if (h.length == 6) h = 'FF$h';
  if (h.length != 8) return null;
  final int? v = int.tryParse(h, radix: 16);
  return v == null ? null : Color(v);
}
