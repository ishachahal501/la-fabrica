import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:la_fabrica_frontend/models/design_element.dart';
import 'package:la_fabrica_frontend/models/design_project.dart';
import 'package:la_fabrica_frontend/services/api_service.dart';
import 'package:la_fabrica_frontend/studio/editor_controller.dart';
import 'package:la_fabrica_frontend/studio/geometry.dart';

class FakeApi extends ApiService {
  Map<String, dynamic>? remote;
  bool failSave = false;
  int saves = 0;
  Map<String, dynamic>? lastSaved;

  @override
  Future<Map<String, dynamic>?> getDesignById(String id) async => remote;

  @override
  Future<Map<String, dynamic>> updateDesign(
    String id, {
    String? name,
    String? apparelType,
    String? previewImage,
    String? designData,
  }) async {
    if (failSave) return <String, dynamic>{'message': 'boom'};
    saves++;
    lastSaved = jsonDecode(designData!) as Map<String, dynamic>;
    return <String, dynamic>{'_id': id};
  }
}

DesignProject project({String? id = 'd1'}) => DesignProject(
      id: id,
      name: 'Tee',
      type: ApparelType.tshirt,
      color: const Color(0xff181a18),
      edited: 'now',
    );

Future<EditorController> ready(FakeApi api) async {
  api.remote ??= <String, dynamic>{'designData': '{}'};
  final EditorController c = EditorController(project: project(), api: api);
  addTearDown(c.dispose);
  await c.load();
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('loading', () {
    test('a design that cannot be fetched is never replaced by a blank one', () async {
      final FakeApi api = FakeApi()..remote = null;
      final EditorController c = EditorController(project: project(), api: api);
      addTearDown(c.dispose);
      await c.load();
      expect(c.loadState, LoadState.failed);
      expect(c.elements, isEmpty);
      expect(await c.save(), isFalse);
      expect(api.saves, 0);
    });

    test('parses a saved design', () async {
      final FakeApi api = FakeApi()
        ..remote = <String, dynamic>{
          'designData': jsonEncode(<String, dynamic>{
            'apparelType': 'hoodie',
            'colorways': <dynamic>[
              GarmentColorway(id: 'a', name: 'Red', color: Colors.red, isPrimary: true).toJson(),
            ],
            'activeColorwayId': 'a',
            'elements': <dynamic>[
              DesignElement(id: 'e1', type: ElementType.text, content: 'Hi').toJson(),
            ],
          }),
        };
      final EditorController c = await ready(api);
      expect(c.loadState, LoadState.ready);
      expect(c.apparelType, ApparelType.hoodie);
      expect(c.elements.single.content, 'Hi');
      expect(c.garmentColor, const Color(0xFFF44336));
    });

    test('an unreadable saved design is left untouched', () async {
      final FakeApi api = FakeApi()..remote = <String, dynamic>{'designData': '{not json'};
      final EditorController c = EditorController(project: project(), api: api);
      addTearDown(c.dispose);
      await c.load();
      expect(c.loadState, LoadState.failed);
    });

    test('a new design gets default colourways', () async {
      final EditorController c = await ready(FakeApi());
      expect(c.colorways.length, 4);
      expect(c.activeColorwayId, 'c_primary');
    });
  });

  group('editing', () {
    test('new text is centred in the print area and selected', () async {
      final EditorController c = await ready(FakeApi());
      c.addText();
      final DesignElement e = c.selected!;
      final Offset centre = c.frameOf(e).center;
      expect(centre.dx, closeTo(kPrintW / 2, 0.5));
      expect(centre.dy, closeTo(kPrintH / 2, 0.5));
      expect(e.color, Colors.white); // dark garment gets light ink
    });

    test('undo and redo walk through history', () async {
      final EditorController c = await ready(FakeApi());
      c.addShape(ShapeType.circle);
      c.addShape(ShapeType.square);
      expect(c.elements.length, 2);
      c.undo();
      expect(c.elements.length, 1);
      c.undo();
      expect(c.elements, isEmpty);
      c.redo();
      expect(c.elements.length, 1);
    });

    test('one drag is one undo step', () async {
      final EditorController c = await ready(FakeApi());
      c.addShape(ShapeType.rectangle);
      final DesignElement e = c.selected!;
      final double startX = e.x;
      c.beginGesture();
      e.x += 50;
      c.touch();
      e.x += 10;
      c.touch();
      c.endGesture();
      c.undo();
      expect(c.elements.single.x, closeTo(startX, 1e-9));
      expect(c.elements.length, 1);
    });

    test('repeated edits of one property share an undo step', () async {
      final EditorController c = await ready(FakeApi());
      c.addText();
      final DesignElement e = c.selected!;
      final double original = e.fontSize;
      c.edit(e, (DesignElement x) => x.fontSize = 40, group: 'fs');
      c.edit(e, (DesignElement x) => x.fontSize = 50, group: 'fs');
      c.undo();
      expect(c.elements.single.fontSize, original);
    });

    test('reorderLayers uses top-first display order', () async {
      final EditorController c = await ready(FakeApi());
      c.addShape(ShapeType.rectangle);
      final String a = c.selected!.id;
      c.addShape(ShapeType.circle);
      final String b = c.selected!.id;
      c.addShape(ShapeType.line);
      final String l = c.selected!.id;
      expect(c.elements.map((DesignElement e) => e.id), <String>[a, b, l]);
      c.reorderLayers(0, 3); // top layer to the very bottom
      expect(c.elements.map((DesignElement e) => e.id), <String>[l, a, b]);
    });

    test('align centre uses the real bounds', () async {
      final EditorController c = await ready(FakeApi());
      c.addShape(ShapeType.rectangle);
      final DesignElement e = c.selected!;
      e.x += 40;
      e.y -= 25;
      e.scale = 1.5;
      e.rotation = 30;
      c.align('center');
      final Rect b = c.frameOf(e).bounds();
      expect(b.center.dx, closeTo(kPrintW / 2, 0.01));
      expect(b.center.dy, closeTo(kPrintH / 2, 0.01));
    });

    test('locked layers do not move', () async {
      final EditorController c = await ready(FakeApi());
      c.addShape(ShapeType.square);
      final DesignElement e = c.selected!;
      c.toggleLock(e);
      final double x = e.x;
      c.nudge(10, 0);
      c.align('left');
      expect(e.x, x);
    });

    test('snapping pulls an element onto the print-area centre and reports guides', () async {
      final EditorController c = await ready(FakeApi());
      c.addShape(ShapeType.rectangle);
      final DesignElement e = c.selected!;
      final Offset snapped = c.snapMove(e, const Offset(133, 152));
      expect(snapped.dx, closeTo(130, 1e-9));
      expect(snapped.dy, closeTo(150, 1e-9));
      expect(c.guides.length, 2);
      c.endGesture();
      expect(c.guides, isEmpty);
    });

    test('far from any line nothing snaps', () async {
      final EditorController c = await ready(FakeApi());
      c.addShape(ShapeType.rectangle);
      final DesignElement e = c.selected!;
      final Offset p = c.snapMove(e, const Offset(80, 90));
      expect(p, const Offset(80, 90));
      expect(c.guides, isEmpty);
    });

    test('optimizeContrast makes text readable on the garment', () async {
      final EditorController c = await ready(FakeApi());
      c.addText();
      c.selected!.color = Colors.black;
      c.optimizeContrast();
      expect(c.elements.single.color, Colors.white);
    });

    test('duplicate offsets the copy and selects it', () async {
      final EditorController c = await ready(FakeApi());
      c.addShape(ShapeType.circle);
      final DesignElement original = c.selected!;
      c.duplicateSelected();
      expect(c.elements.length, 2);
      expect(c.selected!.id, isNot(original.id));
      expect(c.selected!.x, closeTo(original.x + 14, 1e-9));
    });
  });

  group('saving', () {
    test('saves the design and clears the unsaved flag', () async {
      final FakeApi api = FakeApi();
      final EditorController c = await ready(api);
      c.addText();
      expect(c.dirty, isTrue);
      expect(await c.save(), isTrue);
      expect(c.dirty, isFalse);
      expect(c.saveState, SaveState.saved);
      expect(api.saves, 1);
      expect((api.lastSaved!['elements'] as List<dynamic>).length, 1);
      expect(api.lastSaved!['apparelColor'], startsWith('#'));
    });

    test('a failed save keeps the changes and reports the error', () async {
      final FakeApi api = FakeApi();
      final EditorController c = await ready(api);
      c.addText();
      api.failSave = true;
      expect(await c.save(), isFalse);
      expect(c.dirty, isTrue);
      expect(c.saveState, SaveState.error);
      expect(c.saveMessage, 'boom');
      expect(await c.flush(), isFalse);
    });

    test('flush is immediate when nothing changed', () async {
      final EditorController c = await ready(FakeApi());
      expect(await c.flush(), isTrue);
    });

    test('a design with no server id cannot be saved', () async {
      final EditorController c = EditorController(project: project(id: null), api: FakeApi());
      addTearDown(c.dispose);
      await c.load();
      c.addText();
      expect(await c.save(), isFalse);
      expect(c.saveState, SaveState.error);
    });
  });

  group('colour helpers', () {
    test('hexOf and parseHexColor round trip', () {
      expect(hexOf(const Color(0xff112233)), '#112233');
      expect(hexOf(const Color(0xff112233), withAlpha: true), '#ff112233');
      expect(parseHexColor('#abc'), const Color(0xffaabbcc));
      expect(parseHexColor('112233'), const Color(0xff112233));
      expect(parseHexColor('zzz'), isNull);
    });
  });
}
