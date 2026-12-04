import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/connection_inspection.dart';
import 'package:neprosto/editor/desktop.dart';
import 'package:neprosto/editor/hole_dialog.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/part_finish.dart';
import 'package:neprosto/editor/controls.dart';
import 'package:neprosto/editor/scene.dart';
import 'package:neprosto/editor/viewport.dart';
import 'package:neprosto/main.dart';

void main() {
  final board = Beam(
    1,
    'Полка',
    Vector3.zero(),
    Vector3(360, 210, 19),
    axis(0),
    axis(1),
  );
  final shelf = board.copy(finish: FinishPreset.whiteBoard.finish);
  final side = board.copy(
    id: 2,
    name: 'Боковина',
    origin: Vector3(0, 229, 0),
    size: Vector3(360, 90, 19),
    along: axis(0),
    across: axis(2),
    finish: FinishPreset.whiteBoard.finish,
  );
  final cabinet = Project('Шкаф', [shelf, side]);

  test('A single fitting drills matching stock coordinates on a rotated partial contact', () {
    final rotated = cabinet
        .move({2}, Vector3(40, 0, 0))
        .rotate({1, 2}, axis(0), 31);
    final contact = connectionContacts(rotated.beams).first;
    for (final f in ConnectionFitting.values.where(contact.supports)) {
      for (final back in [false, true]) {
        final point = contact.rowCenter(f, back) + contact.along * 15;
        final drill = contact.bore(f, point, back: back);
        expect(drill.issue, isNull, reason: f.label);
        final project = rotated.edit({
          1,
          2,
        }, (b) => withDrillLayout(b, drill.layouts[b.id]!));
        final saved = Project.decode(project.encode());
        final loaded = connectionContacts(saved.beams).first;
        expect(
          loaded.marks.single.distanceTo(point),
          lessThan(1e-6),
          reason: f.label,
        );
        expect(loaded.bore(f, point, back: back).issue, isNotNull);
        final first = drill.layouts[1]!, second = drill.layouts[2]!;
        if (f.kind == ConnectionKind.confirmat) {
          expect(first.edges.single.depth, closeTo(f.length - 19, 1e-6));
          expect(first.edges.single.diameter, f.pilot);
          expect(second.faces.single.diameter, f.diameter);
          expect(second.faces.single.depth, isNull);
        } else if (f.kind == ConnectionKind.dowel) {
          expect(
            first.edges.single.depth! + second.faces.single.depth!,
            closeTo(f.length + 2, 1e-6),
          );
        } else if (f.kind == ConnectionKind.minifix) {
          expect(first.faces.single.diameter, f.diameter);
          expect(
            first.faces.single.boringEdge!.centerInset(
              first.faces.single,
              shelf.size,
            ),
            closeTo(f.length, 1e-6),
          );
        }
      }
    }
    expect(
      contact
          .bore(
            ConnectionFitting.screw5x50,
            contact.center + contact.along * 178,
          )
          .issue,
      isNotNull,
    );
    expect(
      connectionContacts([shelf, side.copy(origin: Vector3(0, 230, 0))]),
      isEmpty,
    );
    expect(
      connectionContacts([shelf, side.copy(origin: Vector3(360, 229, 0))]),
      isEmpty,
    );
  });

  test('A cut away from the contact allows drilling, and a bore entering a rabbet is rejected', () {
    final profiled = shelf.copy(startCut: (y: 8, z: 0));
    final c = connectionContacts([profiled, side]).first;
    expect(c.bore(ConnectionFitting.screw5x50, c.center).issue, isNull);
    final cut = shelf.copy(
      rabbets: {RabbetEdge.topRight: (width: 20, depth: 8)},
    );
    final throughCut = connectionLayoutIssue(cut, (
      faces: [const PanelHole(100, 195, 6, back: true, depth: 12)],
      edges: [],
    ));
    expect(throughCut, isNotNull);
    expect(
      connectionLayoutIssue(cut, (
        faces: [const PanelHole(100, 100, 6, back: true, depth: 12)],
        edges: [],
      )),
      isNull,
    );
  });

  test('Face pairs and wooden edge pairs use the exact clicked position', () {
    final stacked = connectionContacts([
      board,
      board.copy(id: 2, origin: Vector3(0, 0, 19)),
    ]).first;
    expect(stacked.isSurface, isTrue);
    expect(stacked.supports(ConnectionFitting.dowel40), isFalse);
    final point = Vector3(44, 131, 19);
    final bore = stacked.bore(ConnectionFitting.dowel30, point);
    expect(bore.issue, isNull);
    for (final h in bore.layouts.values.map((layout) => layout.faces.single)) {
      expect([h.x, h.y, h.depth], [44, 131, 16]);
    }
    final joint = connectionContacts([
      board,
      board.copy(id: 2, origin: Vector3(80, 210, 0)),
    ]).first;
    for (final f in [ConnectionFitting.dowel40, ConnectionFitting.pocket]) {
      final p = joint.rowCenter(f, false) + joint.along * 15;
      final bore = joint.bore(f, p);
      expect(bore.issue, isNull);
      expect(bore.layouts[1]!.edges.single.offset, closeTo(p.x, 1e-6));
      expect(
        bore.layouts[2]!.edges.length,
        f == ConnectionFitting.pocket ? 0 : 1,
      );
    }
  });

  test(
    'Pocket Hole rounds the metric layout and uses exact Kreg inch pitches',
    () {
      const metric = LengthUnit.millimeter;
      const imperial = LengthUnit.inch;
      for (final (width, mmPitch, inchPitch, near, far) in [
        (30.0, 14.0, 9 / 16, 8.0, 8.0),
        (60.0, 22.0, 7 / 8, 19.0, 19.0),
        (90.0, 37.0, 23 / 16, 27.0, 26.0),
        (30.25, 14.0, 9 / 16, 8.0, 8.25),
      ]) {
        final plan = PocketSpacing.automatic.layout(
          width,
          9.525,
          20,
          unit: metric,
        );
        expect(plan.count, 2);
        expect(plan.step, mmPitch);
        expect([plan.inset, plan.farInset], [near, far]);
        final inches = PocketSpacing.automatic.layout(
          width,
          9.525,
          20,
          unit: imperial,
        );
        expect(inches.step, closeTo(inchPitch * imperial.factor, 1e-6));
        expect(inches.inset, closeTo(inches.farInset, 1e-6));
      }
      expect(PocketSpacing.outer.layout(30, 9.525, 20, unit: metric).count, 1);
      expect(
        PocketSpacing.automatic.layout(10, 9.525, 20, unit: metric).count,
        0,
      );
      final custom = PocketSpacing.custom.layout(30, 9.525, 17.8, unit: metric);
      expect(custom.step, 18);
      expect(custom.inset, 6);
      final panel = PocketSpacing.automatic.layout(
        600,
        9.525,
        20,
        unit: metric,
      );
      expect([panel.inset, panel.farInset], [17, 16]);
      expect(panel.step, 189);
      expect(panel.count, 4);
      expect(
        panel.inset + panel.farInset + panel.step * (panel.count - 1),
        closeTo(600, 1e-6),
      );
    },
  );

  testWidgets(
    'Pick a Pocket Hole entry face on the model and place the Kreg pair',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1300, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final rail = board.copy(size: Vector3(220, 30, 30));
      final mate = rail.copy(id: 2, origin: Vector3(220, 0, 0));
      final editor = Editor(Project('Рама', [rail, mate]))
        ..select(1)
        ..select(2, multi: true)
        ..beginConnection(
          {...defaultFittings, ConnectionClick.plain: ConnectionFitting.pocket},
          false,
          32,
        )
        ..setView(ViewAngle.front);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      Offset screen(Vector3 p) =>
          t.getTopLeft(drawing) + editor.camera.project(p, t.getSize(drawing));

      await t.tap(find.byKey(const ValueKey('pocket-pick-face')));
      await t.pumpAndSettle();
      expect(editor.pickingPocketFace, isTrue);
      final facePoint = screen(Vector3(165, 0, 15));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: facePoint);
      await mouse.moveTo(facePoint);
      await t.pumpAndSettle();
      expect(editor.faceHover?.face, 2);
      await mouse.removePointer();
      await t.tapAt(facePoint);
      await t.pumpAndSettle();
      expect(editor.pocketFace, (1, 2));
      expect(editor.pickingPocketFace, isFalse);
      expect(editor.project.installedConnections, isEmpty);
      expect(find.text('От краёв 8 мм · Между центрами 14 мм'), findsOneWidget);

      final (contact, face) = editor.pocketPlacementFace!;
      final entry = contact.pocketBase(face) + contact.pocketEntryOffset(face);
      for (final (index, offset) in [7.86, 22.14].indexed) {
        await t.tapAt(screen(entry + contact.pocketAxis(face) * offset));
        await t.pumpAndSettle();
        expect(editor.project.installedConnections, hasLength(index + 1));
      }
      final loaded = Project.decode(editor.project.encode());
      final holes = loaded.byId[1]!.edgeHoles;
      expect(holes, hasLength(2));
      expect(loaded.byId[2]!.edgeHoles, isEmpty);
      expect(holes.map((h) => h.entryFace), [2, 2]);
      expect(holes[0].offset, closeTo(8, 1e-6));
      expect(holes[1].offset - holes[0].offset, closeTo(14, 1e-6));
      expect(holes.first.drills(rail.size).first.entry.y, 0);
      expect(loaded.installedConnections, hasLength(2));
      expect(editor.connectionRuler.pitch, 32);

      final menu = find.byKey(const ValueKey('pocket-spacing'));
      t.widget<MenuChoice<PocketSpacing>>(menu).change(PocketSpacing.custom);
      await t.pumpAndSettle();
      final custom = find.byKey(const ValueKey('pocket-custom-spacing'));
      final text = find.descendant(
        of: custom,
        matching: find.byType(EditableText),
      );
      await t.enterText(text, '17.8');
      await t.pumpAndSettle();
      expect(editor.pocketCustomStep, 18);
      t.widget<MenuChoice<PocketSpacing>>(menu).change(PocketSpacing.automatic);
      await t.pumpAndSettle();
      t.widget<MenuChoice<PocketSpacing>>(menu).change(PocketSpacing.custom);
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(text).controller.text, '18');

      await t.binding.setSurfaceSize(const Size(900, 640));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(editor.project.installedConnections, hasLength(2));

      editor.undo();
      editor.undo();
      editor.displayUnit = LengthUnit.inch;
      editor.pocketSpacing = PocketSpacing.automatic;
      await t.binding.setSurfaceSize(const Size(1300, 840));
      editor.refresh();
      await t.pumpAndSettle();
      expect(find.textContaining('Между центрами 9/16 ″'), findsOneWidget);
      for (final offset in [7.86, 22.14]) {
        await t.tapAt(screen(entry + contact.pocketAxis(face) * offset));
        await t.pumpAndSettle();
      }
      final inchHoles = editor.project.byId[1]!.edgeHoles;
      expect(inchHoles, hasLength(2));
      expect(inchHoles.first.offset, closeTo(7.85625, 1e-6));
      expect(
        inchHoles.last.offset - inchHoles.first.offset,
        closeTo(25.4 * 9 / 16, 1e-6),
      );
    },
  );

  testWidgets(
    'Pick a touching pair, assign click sizes, place repeatedly and measure from a new datum',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final editor = Editor(cabinet)..setView(ViewAngle.top);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final oldCamera = editor.camera.copy();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      final button = find.widgetWithText(DeskButton, 'Соединения');
      await tap(button);
      expect(editor.tool, Tool.connection);
      await tap(find.byKey(const ValueKey(1)));
      await tap(find.byKey(const ValueKey(2)));
      expect(find.text('Alt-клик'), findsOneWidget);
      final sizeMenu = t.widget<MenuChoice<FittingChoice>>(
        find.byKey(const ValueKey('connection-size-plain')),
      );
      expect(
        sizeMenu.items.map((item) => item.$1),
        containsAll([
          ConnectionFitting.screw47x50,
          ConnectionFitting.screw4x50,
          ConnectionFitting.screw5x70,
        ]),
      );
      sizeMenu.change(ConnectionFitting.screw5x70);
      await t.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('connection-tool-pitch')),
          matching: find.byType(EditableText),
        ),
        '25',
      );
      await t.pumpAndSettle();
      await tap(find.text('Разместить на схеме'));
      expect(editor.project, same(cabinet));
      expect(editor.placingConnections, isTrue);
      final contact = editor.selectedContact!;
      expect(editor.camera.target.distanceTo(contact.center), lessThan(1e-6));
      expect(editor.canOrbit, isTrue);
      final drawing = find.byKey(const Key('drawing'));
      Offset at(double x, [double height = 9.5]) =>
          t.getTopLeft(drawing) +
          editor.camera.project(Vector3(x, 210, height), t.getSize(drawing));
      Future<void> place(double x, [double z = 9.5]) async {
        await t.tapAt(at(x, z));
        await t.pumpAndSettle();
      }

      await place(68); // 37 + 25
      expect(
        editor.project.byId[1]!.edgeHoles.single.offset,
        closeTo(62, 1e-6),
      );
      expect(editor.project.byId[1]!.edgeHoles.single.depth, 51);
      final first = editor.project;
      await place(68);
      expect(editor.project, same(first));
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await place(143);
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      expect(editor.project.byId[1]!.edgeHoles.last.kind, EdgeHoleKind.dowel);
      expect(editor.project.byId[1]!.edgeHoles.last.offset, closeTo(137, 1e-6));

      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final right = await t.startGesture(at(150), buttons: 2);
      await right.up();
      await t.pumpAndSettle();
      expect(editor.connectionDatum!.x, closeTo(150, 1e-6));
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await place(203.3, 9);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      final locked = editor.project.byId[1]!.edgeHoles.last;
      expect(locked.kind, EdgeHoleKind.confirmat);
      expect(locked.offset, closeTo(203, 1e-6));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(at(229));
      await t.pumpAndSettle();
      expect(
        find.bySemanticsLabel(RegExp('Расстояние от базы · 75 мм')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('До ближайшего соединения · 22 мм')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('От краёв стыка · 225 мм / 135 мм')),
        findsOneWidget,
      );
      final axes = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is AxesPainter,
      );
      final card = find.byKey(const ValueKey('connection-readout'));
      expect(t.getRect(axes).right, lessThan(t.getRect(card).left));
      await place(229);
      expect(editor.project.byId[1]!.edgeHoles.last.offset, closeTo(225, 1e-6));
      editor.undo();
      await t.pumpAndSettle();
      expect(editor.placingConnections, isTrue);
      expect(editor.selectedContact!.marks, hasLength(3));
      editor.redo();
      await t.pumpAndSettle();
      expect(editor.selectedContact!.marks, hasLength(4));
      final orbit = await t.startGesture(at(15), buttons: 2);
      await orbit.moveBy(const Offset(40, 20));
      await orbit.up();
      await t.pumpAndSettle();
      expect(editor.camera.yaw, isNot(oldCamera.yaw));
      expect(editor.camera.target.distanceTo(contact.center), lessThan(1e-6));
      await mouse.removePointer();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(editor.tool, Tool.select);
      expect(editor.camera.target, oldCamera.target);
      expect(editor.camera.scale, oldCamera.scale);
      expect(editor.activeView, ViewAngle.top);
    },
  );

  testWidgets(
    'Custom dimensions drive all three fittings and survive reopening the picker',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final editor = Editor(cabinet)
        ..select(1)
        ..select(2, multi: true);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      final open = find.widgetWithText(DeskButton, 'Соединения');
      final apply = find.widgetWithText(DeskButton, 'Применить');
      Finder sizeMenu(String slot) =>
          find.byKey(ValueKey('connection-size-$slot'));
      Future<void> custom(String slot) async {
        await tap(find.byKey(ValueKey('connection-custom-$slot')));
      }

      Finder field(String label) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == label,
        ),
        matching: find.byType(EditableText),
      );
      Future<void> enter(String label, String value) async {
        await t.enterText(field(label), value);
        await t.pumpAndSettle();
      }

      await tap(open);
      final sizeColumn = t.getRect(sizeMenu('plain'));
      for (final click in ConnectionClick.values) {
        final size = t.getRect(sizeMenu(click.name));
        expect(size.left, sizeColumn.left);
        expect(size.right, sizeColumn.right);
        final button = find.byKey(ValueKey('connection-custom-${click.name}'));
        expect(t.getRect(button).center.dy, closeTo(size.center.dy, .01));
        expect(
          t
              .widget<MenuChoice<FittingChoice>>(sizeMenu(click.name))
              .items
              .map((item) => item.$2),
          isNot(contains('Свой размер…')),
        );
      }
      await custom('plain');
      await enter('Диаметр', '6,3');
      await enter('Длина', '62');
      await enter('Диаметр направляющего отверстия', '7');
      expect(t.widget<DeskButton>(apply).onPressed, isNull);
      await enter('Диаметр направляющего отверстия', '4,2');
      await tap(apply);
      expect(find.text('6.3 × 62 мм'), findsOneWidget);
      await custom('alt');
      await enter('Диаметр', '8,5');
      await enter('Длина', '5');
      expect(t.widget<DeskButton>(apply).onPressed, isNull);
      await enter('Длина', '43');
      await tap(apply);
      await tap(sizeMenu('shift'));
      await tap(find.text('Maxifix Ø35 · 35 мм'));
      await custom('shift');
      await enter('Диаметр эксцентрика', '30');
      await enter('От торца до центра эксцентрика', '41');
      await tap(apply);
      await tap(find.text('Разместить на схеме'));
      final contact = editor.selectedContact!;
      for (final slot in ConnectionClick.values) {
        final fitting = editor.connectionFittings[slot]!;
        final drilled = contact.bore(
          fitting,
          contact.rowCenter(fitting, true),
          back: true,
        );
        expect(drilled.issue, isNull);
        final part = drilled.layouts[shelf.id]!,
            mate = drilled.layouts[side.id]!;
        switch (slot) {
          case ConnectionClick.plain:
            expect(part.edges.single.diameter, 4.2);
            expect(part.edges.single.depth, 43);
            expect(mate.faces.single.diameter, 6.3);
          case ConnectionClick.alt:
            expect(part.edges.single.diameter, 8.5);
            expect(mate.faces.single.diameter, 8.5);
            expect(part.edges.single.depth! + mate.faces.single.depth!, 45);
          case ConnectionClick.shift:
            final cam = part.faces.single;
            expect(cam.diameter, 30);
            expect(cam.boringEdge!.centerInset(cam, shelf.size), 41);
            expect(cam.boltBore!.diameter, 9);
            expect(mate.faces.single.diameter, 8);
        }
      }
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await tap(open);
      expect(find.text('8.5 × 43 мм'), findsOneWidget);
      await custom('plain');
      expect(t.widget<EditableText>(field('Диаметр')).controller.text, '6.3');
      await enter('Диаметр', '7');
      await tap(find.widgetWithText(DeskButton, 'Отмена').last);
      expect(find.text('6.3 × 62 мм'), findsOneWidget);
      await tap(sizeMenu('plain'));
      await tap(find.text('7 × 50 мм'));
      expect(find.text('7 × 50 мм'), findsOneWidget);
      await tap(find.widgetWithText(DeskButton, 'Отмена'));
      expect(
        editor.connectionFittings[ConnectionClick.plain]!.sizeLabel,
        '6.3 × 62 мм',
      );
    },
  );

  testWidgets(
    'On a narrow canvas the connection readout wraps above the axes',
    (t) async {
      final editor = Editor(cabinet)
        ..select(1)
        ..select(2, multi: true)
        ..beginConnection(defaultFittings, false, 32);
      await t.pumpWidget(
        MaterialApp(
          home: Material(
            child: Center(
              child: SizedBox(
                width: 240,
                height: 400,
                child: ListenableBuilder(
                  listenable: editor,
                  builder: (_, _) => DrawingViewport(
                    editor,
                    axes: const SizedBox(
                      key: Key('axes'),
                      width: 62,
                      height: 51,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      final point = editor.selectedContact!.center;
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await mouse.moveTo(
        t.getTopLeft(drawing) +
            editor.camera.project(point, t.getSize(drawing)),
      );
      await t.pumpAndSettle();
      expect(
        find.bySemanticsLabel(RegExp('До ближайшего соединения')),
        findsOneWidget,
      );
      final card = t.getRect(find.byKey(const Key('connection-readout')));
      final axes = t.getRect(find.byKey(const Key('axes')));
      expect(card.bottom, lessThan(axes.top));
      expect(t.getRect(drawing).contains(card.topLeft), isTrue);
      expect(t.getRect(drawing).contains(card.bottomRight), isTrue);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await mouse.removePointer();
    },
  );

  testWidgets(
    'Alt inspects one installation and Alt+Z toggles all in assembled and exploded views',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      var document = cabinet;
      for (final (f, offset) in [
        (ConnectionFitting.screw7x50, -70.0),
        (ConnectionFitting.dowel40, 70.0),
      ]) {
        final contact = connectionContacts(document.beams).first;
        final drilling = contact.bore(
          f,
          contact.center + contact.along * offset,
        );
        expect(drilling.issue, isNull);
        document = document.edit({
          1,
          2,
        }, (part) => withDrillLayout(part, drilling.layouts[part.id]!));
      }
      document = Project.decode(document.encode());
      final editor = Editor(document)..setView(ViewAngle.top);
      expect(document.installedConnections, hasLength(2));
      expect(
        document.installedConnections.every((item) => item.drills.length == 2),
        isTrue,
      );
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      final label = find.byKey(const Key('connection-hover-label'));
      final highlight = find.byKey(const Key('connection-highlight'));
      for (final exploded in [false, true]) {
        if (exploded) {
          await t.sendKeyEvent(LogicalKeyboardKey.keyP);
          await t.pumpAndSettle();
        }
        final canvas = find.byType(ConnectionInspection).last;
        final scene = t.widget<ConnectionInspection>(canvas).scene;
        final origin = t.getTopLeft(canvas);
        Offset holeAt(int index) {
          final panel = scene.project.byId[1]!;
          final drill = panel.edgeHoles[index].drill(panel.size);
          final p = (drill.entry + drill.stop) * .5;
          return origin +
              scene.camera.project(
                panel.origin +
                    panel.along * p.x +
                    panel.across * p.y +
                    panel.up * p.z,
                scene.size,
              );
        }

        Future<void> pointAt(int index) async {
          await mouse.moveTo(holeAt(index));
          await t.pumpAndSettle();
        }

        await pointAt(0);
        expect(label, findsNothing);
        await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await t.pumpAndSettle();
        expect(find.text('Конфирмат · Ø7 × 50 мм'), findsOneWidget);
        await pointAt(1);
        expect(find.text('Шкант · Ø10 × 40 мм'), findsOneWidget);
        await mouse.moveTo(origin + const Offset(16, 10));
        await t.pumpAndSettle();
        expect(label, findsNothing);
        expect(highlight, findsNothing);
        await t.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
        await t.pumpAndSettle();
        expect(highlight, findsOneWidget);
        expect(label, findsNothing);
        await t.sendKeyRepeatEvent(LogicalKeyboardKey.keyZ);
        await t.pumpAndSettle();
        expect(editor.connectionsHighlighted, isTrue);
        await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await t.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
        await t.pumpAndSettle();
        expect(highlight, findsOneWidget);
        expect(label, findsNothing);
        await t.sendKeyDownEvent(LogicalKeyboardKey.altRight);
        await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await t.pumpAndSettle();
        expect(highlight, findsNothing);
        expect(editor.connectionsHighlighted, isFalse);
        if (exploded) {
          await pointAt(1);
          await mouse.down(holeAt(1));
          await mouse.up();
          await t.pumpAndSettle();
          expect(find.byType(ConnectionInspection), findsOneWidget);
          expect(editor.selectedFitting!.kind, EdgeHoleKind.dowel);
          expect(editor.placingConnections, isTrue);
        }
        await t.sendKeyUpEvent(LogicalKeyboardKey.altRight);
      }
      await mouse.removePointer();
      expect(editor.project, same(document));
    },
  );

  testWidgets(
    'Open a fitting on the drawing, edit its position and size, add and delete on the same joint',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final contact = connectionContacts(cabinet.beams).first;
      final drilling = contact.bore(
        ConnectionFitting.screw7x50,
        contact.center,
      );
      final document = cabinet.edit({
        1,
        2,
      }, (p) => withDrillLayout(p, drilling.layouts[p.id]!));
      final editor = Editor(Project.decode(document.encode()))
        ..setView(ViewAngle.top);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      Offset at(Vector3 p) =>
          t.getTopLeft(drawing) + editor.camera.project(p, t.getSize(drawing));
      final actions = find.byKey(const ValueKey('connection-inspector'));
      Finder action(String title) =>
          find.descendant(of: actions, matching: find.text(title));
      Future<void> tap(Finder f) async {
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.tapAt(at(contact.center));
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await t.pumpAndSettle();
      expect(editor.tool, Tool.connection);
      expect(editor.selection, {1, 2});
      expect(editor.selectedFitting!.kind, EdgeHoleKind.confirmat);
      expect(actions, findsOneWidget);
      final original = editor.project;
      final position = find.descendant(
        of: find.byKey(const ValueKey('connection-edit-position')),
        matching: find.byType(EditableText),
      );
      await t.enterText(position, '5000');
      await t.pumpAndSettle();
      expect(
        t
            .widget<DeskButton>(find.widgetWithText(DeskButton, 'Применить'))
            .onPressed,
        isNull,
      );
      expect(editor.project, same(original));
      final size = t.widget<MenuChoice<FittingChoice>>(
        find.byKey(const ValueKey('connection-size-plain')),
      );
      size.change(ConnectionFitting.screw5x70);
      await t.enterText(position, '118');
      await t.pumpAndSettle();
      await tap(find.text('Применить'));
      final edited = editor.project;
      expect(edited.installedConnections.single.label, contains('Ø5 × 70'));
      expect(edited.byId[1]!.edgeHoles.single.offset, closeTo(118, 1e-6));
      expect(editor.selectedFitting, same(edited.installedConnections.single));
      editor.undo();
      expect(editor.project, same(original));
      editor.redo();
      await t.pumpAndSettle();
      await t.tapAt(at(edited.installedConnections.single.position));
      await t.pumpAndSettle();
      await tap(action('Добавить'));
      expect(action('Удалить'), findsNothing);
      expect(editor.placingConnections, isTrue);
      expect(find.byKey(const ValueKey('connection-readout')), findsOneWidget);
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.tapAt(at(contact.center + contact.along * 68));
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await t.pumpAndSettle();
      final pair = editor.project;
      expect(pair.installedConnections, hasLength(2));
      final newDowel = pair.installedConnections.singleWhere(
        (f) => f.kind == EdgeHoleKind.dowel,
      );
      await t.tapAt(at(newDowel.position));
      await t.pumpAndSettle();
      await tap(action('Удалить'));
      expect(
        editor.project.installedConnections.single.label,
        contains('Ø5 × 70'),
      );
      expect(editor.project.byId[2]!.holes, hasLength(1));
      editor.undo();
      expect(editor.project, same(pair));
      await t.pumpAndSettle();
      await t.tapAt(at(newDowel.position));
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      await t.pumpAndSettle();
      expect(editor.project.installedConnections, hasLength(1));
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(editor.project.beams, hasLength(2));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(editor.connectionsHighlighted, isFalse);
      expect(editor.tool, Tool.select);
    },
  );

  testWidgets(
    'The visibility toggle preserves the selected bench joint while the Connections tool places a screw',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1300, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench())
        ..select(11)
        ..select(5, multi: true);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('show-connections'));
      final highlight = find.byKey(const ValueKey('connection-highlight'));
      final camera = e.camera;
      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(highlight, findsOneWidget);
      expect(e.tool, Tool.select);
      expect(e.selection, {11, 5});
      expect(e.camera, same(camera));
      expect(find.byKey(const ValueKey('connection-mode')), findsNothing);

      await t.tap(find.widgetWithText(DeskButton, 'Соединения'));
      await t.pumpAndSettle();
      await t.tap(find.text('Разместить на схеме'));
      await t.pumpAndSettle();
      final c = e.selectedContact!;
      final screw = e.connectionFittings[ConnectionClick.plain]!;
      expect(screw.kind, ConnectionKind.woodScrew);
      expect(
        (screw as ConnectionFitting).length,
        greaterThan(c.mate.size[c.mateFace ~/ 2]),
      );
      expect(find.byKey(const ValueKey('connection-mode')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('connection-inspector')),
        findsOneWidget,
      );
      expect(find.text('Габариты сборки'), findsNothing);
      final drawing = find.byKey(const Key('drawing'));
      // Move a few screen pixels off the exact centre, on a 25 x 85 mm end face.
      final at =
          t.getTopLeft(drawing) +
          e.camera.project(c.center, t.getSize(drawing)) +
          const Offset(2, 1);
      await t.tapAt(at);
      await t.pumpAndSettle();
      final installed = e.project.installedConnections.single;
      expect(installed.kind, EdgeHoleKind.woodScrew);
      expect(installed.position.distanceTo(c.center), lessThan(1e-6));
      expect(
        installed.choice(e.project, e.fittingLibrary)!.sizeLabel,
        screw.sizeLabel,
      );
      expect(installed.drills[5]!.single.through, isTrue);
      await t.tapAt(at);
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('selected-fitting-label')),
        findsOneWidget,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(e.tool, Tool.select);
      expect(find.byKey(const ValueKey('connection-inspector')), findsNothing);
      e.select(1);
      e.setTool(Tool.move);
      await t.pumpAndSettle();
      expect(highlight, findsOneWidget);
      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(highlight, findsNothing);
      expect(e.selection, {1});
      expect(e.tool, Tool.move);
    },
  );

  testWidgets(
    'A new dowel stays on the previous row in perspective, with precision placement for a new row',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1300, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench())
        ..select(1)
        ..select(9, multi: true)
        ..beginConnection(defaultFittings, false, 32);
      final c = e.selectedContact!;
      e.camera.facePlane(WorkPlane('', c.center, c.along, c.across));
      e.camera.perspective = true;
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      final span = c.limits(c.center, c.along)!;
      final long = span.$2 - span.$1 > 100 ? c.along : c.across;
      final cross = long == c.along ? c.across : c.along;
      Offset at(double u, double v) =>
          t.getTopLeft(drawing) +
          e.camera.project(c.center + long * u + cross * v, t.getSize(drawing));
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.tapAt(at(-190, 3));
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pumpAndSettle();
      final first = e.project.installedConnections.single.position;
      final base = c.defaultBase(ConnectionFitting.dowel40, false);
      final aimed = c.center - long * 190 + cross * 3 - base;
      expect(
        first.distanceTo(
          base + aimed.normalized() * aimed.length.roundToDouble(),
        ),
        lessThan(1e-6),
      );
      await t.tapAt(at(-70, -8));
      await t.pumpAndSettle();
      final second = e.project.installedConnections
          .singleWhere((f) => f.position.distanceTo(first) > 10)
          .position;
      expect((second - first).dot(cross), closeTo(0, .001));
      final modes = t.widget<MenuChoice<ConnectionMeasure>>(
        find.byKey(const ValueKey('connection-measure')),
      );
      modes.change(ConnectionMeasure.edges);
      await t.pumpAndSettle();
      expect(e.connectionMeasure, ConnectionMeasure.edges);
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      final control = t.widget<DeskSegments<bool>>(
        find.byKey(const ValueKey('connection-snap-mode')),
      );
      control.change(false);
      expect(e.snapConnectionCenters, isFalse);
    },
  );

  testWidgets(
    'Command rounds the measured offset and Shift locks the joint angle without changing the fitting',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1300, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final first = board.copy(size: Vector3(160, 160, 30));
      final other = first.copy(id: 2, origin: Vector3(0, 0, 30));
      final doc = Project('', [first, other]);
      final contact = connectionContacts(doc.beams).first;
      final origin =
          contact.center + contact.along * 0.35 + contact.across * 0.65;
      final initial = contact.bore(ConnectionFitting.dowel40, origin);
      expect(initial.issue, isNull);
      final model = doc.edit({
        1,
        2,
      }, (b) => withDrillLayout(b, initial.layouts[b.id]!));
      final e = Editor(model)
        ..select(1)
        ..select(2, multi: true)
        ..beginConnection(
          {
            ...defaultFittings,
            ConnectionClick.plain: const ConnectionFitting.screw(5, 50, 3),
            ConnectionClick.shift: ConnectionFitting.dowel40,
          },
          false,
          32,
        );
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      final c = e.selectedContact!;
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      late Offset pointer;
      Future<void> aim(Vector3 p) async {
        pointer =
            t.getTopLeft(drawing) + e.camera.project(p, t.getSize(drawing));
        await mouse.moveTo(pointer);
        await t.pumpAndSettle();
      }

      Future<Vector3> drill() async {
        await mouse.down(pointer);
        await mouse.up();
        await t.pumpAndSettle();
        final fitting = e.project.installedConnections.singleWhere(
          (f) => f.kind == EdgeHoleKind.woodScrew,
        );
        e.undo();
        await t.pumpAndSettle();
        return fitting.position;
      }

      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final free = c.along * 8 + c.across * 12.3;
      await aim(origin + free);
      expect(
        find.bySemanticsLabel(RegExp('До ближайшего соединения · 15 мм')),
        findsOneWidget,
      );
      expect(
        (await drill()).distanceTo(origin + free.normalized() * 15),
        lessThan(1e-6),
      );
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      expect(find.text('Шаг 1 мм · 45°'), findsOneWidget);
      for (final (pointer, direction, radius) in [
        (free, c.along + c.across, 15),
        (c.along * .7 - c.across * 14.4, -c.across, 14),
        (-c.along * 14.1 - c.across, -c.along, 14),
        (-c.along * 10 + c.across * 11, c.across - c.along, 15),
      ]) {
        await aim(origin + pointer);
        expect(
          (await drill()).distanceTo(
            origin + direction.normalized() * radius.toDouble(),
          ),
          lessThan(1e-6),
        );
      }
      e.displayUnit = LengthUnit.inch;
      e.connectionMeasure = ConnectionMeasure.datum;
      e.connectionDatum = origin + c.across * 17.3;
      e.refresh();
      await aim(e.connectionDatum! + c.along * 14.6);
      final last = await drill();
      expect(
        last.distanceTo(e.connectionDatum! + c.along * (25.4 * 9 / 16)),
        lessThan(1e-6),
      );
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await mouse.removePointer();
    },
  );

  testWidgets(
    'A screw keeps its type when picked from the opposite part, drags by its head, and nudges without drilling through its neighbour',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1350, 860));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final stock = board.copy(size: Vector3(160, 160, 100));
      final cover = stock.copy(
        id: 2,
        origin: Vector3(0, 0, 100),
        size: Vector3(160, 160, 30),
      );
      var doc = Project('', [cover, stock]);
      final joint = connectionContacts([stock, cover]).first;
      const screw = ConnectionFitting.screw(5, 50, 3);
      final zero = joint.center;
      final neighbor = zero + joint.along * 24;
      for (final at in [zero, neighbor]) {
        final c = connectionContacts([doc.byId[1]!, doc.byId[2]!]).first;
        final bores = c.bore(screw, at);
        expect(bores.issue, isNull);
        doc = doc.edit({1, 2}, (b) => withDrillLayout(b, bores.layouts[b.id]!));
      }
      final e = Editor(doc);
      final original = doc.installedConnections.singleWhere(
        (f) => f.position.distanceTo(zero) < .001,
      );
      e.inspectConnection(original);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      expect(e.selectedContact!.mate.id, 2);
      expect(
        t
            .widget<MenuChoice<ConnectionKind>>(
              find.byKey(const ValueKey('connection-kind-plain')),
            )
            .selected,
        ConnectionKind.woodScrew,
      );
      expect(
        t
            .widget<DeskButton>(find.widgetWithText(DeskButton, 'Применить'))
            .onPressed,
        isNull,
      );
      final drawing = find.byKey(const Key('drawing'));
      Offset screen(Vector3 p) =>
          t.getTopLeft(drawing) + e.camera.project(p, t.getSize(drawing));
      final head = cover.origin + Vector3(zero.x, zero.y, cover.size.z);
      final grip = screen(head) - screen(zero);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await mouse.down(screen(head));
      await mouse.moveTo(screen(neighbor) + grip);
      await t.pumpAndSettle();
      expect(e.project, same(doc));
      expect(
        find.byKey(const ValueKey('connection-collisions')),
        findsOneWidget,
      );
      expect(
        t
            .widget<ConnectionInspection>(find.byType(ConnectionInspection))
            .invalid,
        isTrue,
      );
      await mouse.up();
      await t.pumpAndSettle();
      expect(e.project, same(doc));
      expect(e.blockedFittingMove?.issue, isNotNull);
      await mouse.down(screen(head));
      final target = zero - joint.along * 13.2;
      await mouse.moveTo(screen(target) + grip);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('connection-collisions')), findsNothing);
      expect(e.project, same(doc));
      await mouse.up();
      await t.pumpAndSettle();
      final moved = e.selectedFitting!;
      expect(
        moved.position.distanceTo(zero - joint.along * 13),
        lessThan(.00001),
      );
      expect(moved.choice(e.project, e.fittingLibrary), screw);
      expect(moved.refs, original.refs);
      expect(e.project.installedConnections, hasLength(2));
      final movedDoc = e.project;
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(
        e.selectedFitting!.position.distanceTo(moved.position),
        closeTo(1, .00001),
      );
      expect(
        screen(e.selectedFitting!.position).dx,
        greaterThan(screen(moved.position).dx),
      );
      e.undo();
      expect(e.project, same(movedDoc));
      e.undo();
      expect(e.project, same(doc));
      e.inspectConnection(original);
      e.camera.facePlane(WorkPlane('', zero, joint.along, joint.across));
      e.step = e.step.change(LengthUnit.millimeter, 24);
      e.refresh();
      await t.pumpAndSettle();
      final toNeighbor = screen(neighbor) - screen(zero);
      final key = toNeighbor.dx.abs() > toNeighbor.dy.abs()
          ? (toNeighbor.dx > 0
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowLeft)
          : (toNeighbor.dy > 0
                ? LogicalKeyboardKey.arrowDown
                : LogicalKeyboardKey.arrowUp);
      await t.sendKeyEvent(key);
      await t.pumpAndSettle();
      expect(e.project, same(doc));
      expect(e.blockedFittingMove!.point.distanceTo(neighbor), lessThan(1e-6));
      expect(
        find.byKey(const ValueKey('connection-collisions')),
        findsOneWidget,
      );
      expect(find.text('Отверстия пересекаются'), findsOneWidget);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await mouse.removePointer();
    },
  );

  test('Recognises old fitting names and keeps saved templates and ordinary holes distinct', () {
    final old = PanelHole.fromJson({
      'x': 20,
      'y': 20,
      'diameter': 5,
      'name': 'Confirmat',
    });
    final plain = PanelHole.fromJson(
      const PanelHole(60, 60, 5, name: 'Confirmat').toJson(),
    );
    expect(old.connection, isTrue);
    expect(plain.connection, isFalse);
    const pattern = FittingTemplate('edge-pair', 'Двойная вставка', 30, 18, [
      FittingBore(MountSurface.edge, 0, 0, 5),
      FittingBore(MountSurface.edge, 20, 0, 5),
    ], depth: 12);
    final contact = connectionContacts(cabinet.beams).first;
    final drilling = contact.bore(pattern, contact.center);
    expect(drilling.issue, isNull);
    final project = Project.decode(
      Project('', [
        withDrillLayout(shelf.copy(holes: [plain, old]), drilling.layouts[1]!),
      ]).encode(),
    );
    final all = project.installedConnections;
    expect(all.length, 2);
    final custom = all.singleWhere((h) => h.label.contains('Двойная вставка'));
    expect(custom.drills[1], hasLength(2));
  });

  testWidgets(
    'Non-touching parts cannot drill and cancelling setup leaves the document intact',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1100, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final editor = Editor(cabinet.move({2}, Vector3(0, 1, 0)))
        ..select(1)
        ..select(2, multi: true);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final button = find.widgetWithText(DeskButton, 'Соединения');
      expect(t.widget<DeskButton>(button).onPressed, isNull);
      editor.commit(cabinet);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      await t.tap(find.text('Отмена'));
      await t.pumpAndSettle();
      expect(editor.project, same(cabinet));
      expect(editor.placingConnections, isFalse);
    },
  );

  testWidgets(
    'Edge inspection edits a standalone bore and follows the linked cam back to its face',
    (t) async {
      final layout = (
        faces: [
          const PanelHole(
            37,
            34,
            15,
            depth: 13.5,
            boringEdge: PanelEdge.near,
            boltBore: (diameter: 8, faceOffset: 9),
          ),
        ],
        edges: <EdgeHole>[
          (
            datum: null,
            edge: PanelEdge.near,
            kind: EdgeHoleKind.dowel,
            pocketFaces: null,
            name: '',
            fromEnd: false,
            back: false,
            offset: 69,
            height: 9.5,
            diameter: 8,
            depth: 20,
          ),
        ],
      );
      final part = board.copy(holes: layout.faces, edgeHoles: layout.edges);
      final editor = Editor(Project('', [part]));
      await t.binding.setSurfaceSize(const Size(1080, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showPanelHoles(context, editor, editor.project.beams.single),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      Future<void> press(String label) async {
        final f = find.text(label).last;
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await press('Open');
      final edge = find.byKey(const ValueKey('hole-row-edge-0'));
      final trash = find.descendant(
        of: edge,
        matching: find.byTooltip('Удалить'),
      );
      expect(trash, findsNothing);
      await t.tap(edge);
      await t.pumpAndSettle();
      expect(t.getCenter(trash).dy, t.getCenter(edge).dy);
      await press('Правка');
      await t.pumpAndSettle();
      await t.enterText(find.byType(EditableText).first, '75');
      await t.pump();
      await press('Применить');
      expect(editor.project.beams.single, same(part));
      await t.tap(find.byKey(const ValueKey('hole-row-shaft-0')));
      await t.pumpAndSettle();
      await press('К отверстию № 1');
      await t.pumpAndSettle();
      expect(find.text('Параметры сверления'), findsOneWidget);
      await press('Применить');
      expect(editor.project.beams.single.edgeHoles.single.offset, 75);
      expect(editor.project.beams.single.holes, layout.faces);

      await t.binding.setSurfaceSize(const Size(620, 800));
      await press('Open');
      await t.ensureVisible(edge);
      await t.tap(edge);
      await t.pumpAndSettle();
      expect(trash.hitTestable(), findsOneWidget);
      expect(t.getCenter(trash).dy, t.getCenter(edge).dy);
      expect(t.getRect(trash).right, lessThan(t.getRect(edge).right));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(t.getCenter(trash));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(find.text('Удалить'), findsOneWidget);
      await mouse.removePointer();
      await t.tap(trash);
      await t.pumpAndSettle();
      expect(edge, findsNothing);
      await press('Применить');
      expect(editor.project.beams.single.edgeHoles, isEmpty);
      expect(editor.project.beams.single.holes, layout.faces);
    },
  );
}
