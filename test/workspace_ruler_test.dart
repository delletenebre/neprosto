import 'dart:ui' show PictureRecorder;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/drawing.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/scene.dart';
import 'package:neprosto/main.dart';

void main() {
  const viewport = Size(900, 600);
  final room = Vector3(600, 320, 240);
  final empty = Project('', []).withWorkspace(room);

  test('Perspective ruler follows all twelve drawn workspace edges', () {
    final camera = Camera()..view(ViewAngle.perspective);
    camera.fit(empty, viewport);
    final scene = Scene(empty, camera, viewport);
    final corners = empty.workspaceCorners;
    for (var i = 0; i < corners.length; i++) {
      for (final bit in [1, 2, 4]) {
        if (i & bit != 0) continue;
        final a = corners[i], b = corners[i | bit];
        final point = a + (b - a) * .32;
        final pos = camera.project(point, viewport);
        final edge = camera.project(b, viewport) - camera.project(a, viewport);
        final cursor = pos + Offset(-edge.dy, edge.dx) / edge.distance * 2;
        final target = scene.rulerTarget(cursor, sticky: true)!;
        expect(target.anchor.point.distanceTo(point), lessThan(1e-6));
        expect(target.anchor.onWorkspace, isTrue);
        expect(target.guide, (a, b));
        expect(scene.rulerTarget(cursor, sticky: false), isNull);
      }
    }
  });

  test('Workspace corners, midpoints and free edge points respect the selected snap mode', () {
    final camera = Camera()..view(ViewAngle.front);
    camera.fit(empty, viewport);
    final scene = Scene(empty, camera, viewport);
    RulerTarget? aim(Vector3 p, SnapMode mode) => scene.rulerTarget(
      camera.project(p, viewport) + const Offset(2, 1),
      sticky: true,
      mode: mode,
    );
    final corner = Vector3(room.x, 0, room.z);
    final mid = Vector3(room.x, 0, room.z / 2);
    expect(aim(corner, SnapMode.corner)!.anchor.point, corner);
    expect(aim(mid, SnapMode.edge)!.anchor.point, mid);
    expect(aim(mid, SnapMode.corner), isNull);
    expect(aim(corner, SnapMode.edge), isNull);
    expect(aim(mid, SnapMode.surface), isNull);
    expect(aim(Vector3(120, 0, 80), SnapMode.auto), isNull);
    expect(
      Scene(
        Project('', []),
        camera,
        viewport,
      ).rulerTarget(camera.project(corner, viewport), sticky: true),
      isNull,
    );

    final span = Dimension(
      aim(mid, SnapMode.edge)!.anchor,
      aim(corner, SnapMode.corner)!.anchor,
    );
    final saved = Project.decode(empty.copy(dimensions: [span]).encode());
    final resized = saved.withWorkspace(room * 2);
    final measured = resized.dimensions.single;
    expect(measured.locked, isTrue);
    expect(measured.a.resolve(resized), mid * 2);
    expect(measured.b.resolve(resized), corner * 2);
    final unbounded = resized.withWorkspace(null);
    expect(unbounded.dimensions.single.b.resolve(unbounded), corner * 2);
  });

  test(
    'Ruler catches a visible board edge over empty space or another face',
    () {
      final board = Beam(
        1,
        'Полка',
        Vector3(80, 70, 120),
        Vector3(400, 50, 18),
        axis(0),
        axis(1),
      );
      final back = board.copy(
        id: 2,
        origin: Vector3(80, 180, 70),
        size: Vector3(400, 50, 120),
      );
      final camera = Camera()
        ..view(ViewAngle.front)
        ..target = room * .5
        ..scale = 1;
      final edge = Vector3(160, 70, 120);
      final screen = camera.project(edge, viewport);
      for (final (beams, offset) in [
        ([board], 7.5),
        ([board, back], 4.0),
      ]) {
        final scene = Scene(Project('', beams), camera, viewport);
        final target = scene.rulerTarget(
          screen + Offset(0, offset),
          sticky: true,
        )!;
        expect(target.anchor.beam, board.id);
        expect(target.anchor.point, edge);
        expect(target.guide, isNotNull);
      }
    },
  );

  testWidgets(
    'Measure from a board to the bottom workspace boundary in front view',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1360, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final board = Beam(
        1,
        'Полка',
        Vector3(80, 70, 120),
        Vector3(400, 50, 18),
        axis(0),
        axis(1),
      );
      final editor = Editor(Project('', [board]).withWorkspace(room))
        ..setView(ViewAngle.front)
        ..setTool(Tool.measure)
        ..fitRequested = false;
      editor.camera
        ..target = room * .5
        ..scale = 1;
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final canvas = find.byKey(const Key('drawing'));
      Offset at(double z) =>
          t.getTopLeft(canvas) +
          editor.camera.project(Vector3(160, 70, z), t.getSize(canvas));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at(121));
      await mouse.down(at(121));
      await mouse.up();
      await t.pump();
      expect(editor.first!.beam, board.id);
      await mouse.moveTo(at(4));
      await t.pump();
      DrawingPainter painter() =>
          t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
      expect(painter().rulerTarget!.guide, isNotNull);
      expect(editor.hover!.point, Vector3(160, 70, 0));
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(painter().rulerTarget, isNull);
      expect(editor.hover!.point.z, 4);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      await mouse.down(at(4));
      await mouse.up();
      await t.pump();
      final dimension = editor.project.dimensions.single;
      expect(dimension.b.onWorkspace, isTrue);
      expect(dimension.length(editor.project), 120);
      expect(
        painter().dimensionEndpointAt(at(0) - t.getTopLeft(canvas)),
        DimensionEndpoint.second,
      );
      editor.setTool(Tool.measure);
      await t.pump(kDoubleTapTimeout);
      await mouse.down(at(4));
      await mouse.up();
      await t.pump();
      await mouse.moveTo(at(121));
      await t.pump();
      expect(painter().first!.point, Vector3(160, 70, 0));
      await mouse.down(at(121));
      await mouse.up();
      await t.pump();
      final reverse = editor.project.dimensions.last;
      expect(reverse.a.onWorkspace, isTrue);
      expect(reverse.b.beam, board.id);
      expect(reverse.length(editor.project), 120);
      await mouse.removePointer();
    },
  );

  testWidgets('Perspective ruler measures to the floor grid with Shift', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(960, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final board = Beam(
      1,
      'Полка',
      Vector3(80, 70, 180),
      Vector3(400, 50, 18),
      axis(0),
      axis(1),
    );
    final editor = Editor(Project('', [board]).withWorkspace(room))
      ..setView(ViewAngle.perspective)
      ..setTool(Tool.measure)
      ..fitRequested = false;
    editor.camera
      ..target = room * .5
      ..scale = 1;
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();
    final canvas = find.byKey(const Key('drawing'));
    Offset at(Vector3 p) =>
        t.getTopLeft(canvas) + editor.camera.project(p, t.getSize(canvas));
    DrawingPainter painter() =>
        t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    final edge = at(Vector3(160, 70, 180));
    await mouse.addPointer(location: edge);
    await mouse.down(edge);
    await mouse.up();
    await t.pump();
    expect(editor.first!.point, Vector3(160, 70, 180));

    final floor = at(Vector3(160, 70, 0)) + const Offset(4, -2);
    await mouse.moveTo(floor);
    await t.pump();
    expect(editor.hover!.point.z, 0);
    expect(editor.hover!.point.x, isNot(160));
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(painter().measurementAxis, 2);
    expect(editor.hover!.point, Vector3(160, 70, 0));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(painter().measurementAxis, isNull);
    expect(editor.hover!.point.x, isNot(160));

    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftRight);
    await mouse.down(floor);
    await mouse.up();
    await t.pump();
    final dimension = editor.project.dimensions.single;
    expect(dimension.projectionAxis, 2);
    expect(dimension.length(editor.project), 180);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftRight);
    await mouse.removePointer();
  });

  testWidgets(
    'A straight dimension can replace either anchor and preserves its axis',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1360, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final lower = Beam(
        1,
        'Нижняя',
        Vector3(80, 70, 40),
        Vector3(200, 50, 18),
        axis(0),
        axis(1),
      );
      final upper = lower.copy(id: 2, origin: Vector3(100, 170, 180));
      final higher = upper.copy(id: 3, origin: Vector3(100, 170, 222));
      final editor = Editor(Project('', [lower, upper, higher]))
        ..setView(ViewAngle.front)
        ..setTool(Tool.measure)
        ..fitRequested = false;
      editor.camera
        ..target = room * .5
        ..scale = 1;
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final canvas = find.byKey(const Key('drawing'));
      DrawingPainter painter() =>
          t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
      Offset at(Vector3 p) =>
          t.getTopLeft(canvas) + editor.camera.project(p, t.getSize(canvas));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      final first = at(Vector3(150, 70, 58));
      final second = at(Vector3(179, 170, 180));
      await mouse.addPointer(location: first);
      await mouse.down(first);
      await mouse.up();
      await t.pump();
      await mouse.moveTo(second);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump();
      expect(editor.hover!.beam, upper.id);
      await mouse.down(second);
      await mouse.up();
      await t.pump();
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

      final saved = Project.decode(editor.project.encode());
      final dimension = saved.dimensions.single;
      expect(dimension.a.beam, lower.id);
      expect(dimension.b.beam, upper.id);
      expect(dimension.projectionAxis, 2);
      expect(dimension.length(saved), 122);
      final moved = saved.move({upper.id}, Vector3(30, 20, 10));
      expect(dimension.copy(name: 'Высота').length(moved), 132);
      expect(dimension.geometry(moved)!.to, Vector3(150, 70, 190));

      final original = editor.project.dimensions.single;
      final named = original.copy(name: 'Высота', locked: false);
      editor.updateDimension(original, named);
      await t.pump();
      await t.tapAt(second);
      await t.pump();
      expect(editor.editedDimensionEndpoint, DimensionEndpoint.second);
      final newEnd = at(Vector3(223, 170, 222));
      await mouse.moveTo(newEnd);
      await t.pump();
      expect(painter().dimensionPreview!.b.beam, higher.id);
      expect(editor.project.dimensions.single, same(named));
      await t.tapAt(newEnd);
      await t.pump();
      final rebound = editor.project.dimensions.single;
      expect(editor.selectedDimension, same(rebound));
      expect(
        editor.dimensionRowId(rebound),
        same(editor.dimensionRowId(named)),
      );
      expect(rebound.a, same(named.a));
      expect(rebound.b.beam, higher.id);
      expect(rebound.name, 'Высота');
      expect(rebound.locked, isFalse);
      expect(rebound.projectionAxis, 2);
      expect(rebound.length(editor.project), 164);

      final free = at(Vector3(115, 170, 90));
      await t.tapAt(first);
      await mouse.moveTo(free);
      await t.pump();
      expect(editor.editedDimensionEndpoint, DimensionEndpoint.first);
      expect(painter().dimensionPreview!.a.attached, isFalse);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(editor.editedDimensionEndpoint, isNull);
      expect(editor.selectedDimension, same(rebound));
      expect(editor.project.dimensions.single, same(rebound));

      await t.tapAt(first);
      await t.pump();
      await t.tapAt(free);
      await t.pump();
      final updated = editor.project.dimensions.single;
      expect(updated.a.attached, isFalse);
      expect(updated.b, same(rebound.b));
      expect(updated.length(editor.project), 132);
      expect(
        Project.decode(editor.project.encode()).dimensions.single.b.beam,
        higher.id,
      );
      editor.undo();
      expect(editor.project.dimensions.single, same(rebound));
      await mouse.removePointer();
    },
  );

  testWidgets(
    'Canvas selection follows the clicked object and Tab visibility',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1180, 740));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final board = Beam(
        1,
        'Панель',
        Vector3(80, 70, 40),
        Vector3(240, 50, 72),
        axis(0),
        axis(1),
      );
      final dimension = Dimension(
        Anchor(Vector3(120, 70, 60)),
        Anchor(Vector3(220, 70, 60)),
      );
      final editor = Editor(Project('', [board], [dimension]))
        ..setView(ViewAngle.front)
        ..dimensionsByDefault = false
        ..fitRequested = false;
      editor.camera
        ..target = room * .5
        ..scale = 1;
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final canvas = find.byKey(const Key('drawing'));
      DrawingPainter painter() =>
          t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
      final label =
          painter().project(Vector3(170, 70, 60)) - const Offset(0, 17);
      final origin = t.getTopLeft(canvas);

      expect(painter().dimensionAt(label), isNull);
      await t.tapAt(origin + label);
      await t.pump();
      expect(editor.tool, Tool.select);
      expect(editor.selection, {board.id});
      await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(painter().dimensionAt(label), same(dimension));
      await t.tapAt(origin + label);
      await t.pump();
      expect(editor.tool, Tool.ruler);
      expect(editor.selectedDimension, same(dimension));
      expect(find.text('Новый размер'), findsOneWidget);
      await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(painter().dimensionAt(label), same(dimension));
      final marker = painter().project(dimension.a.point);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: origin + marker);
      await t.pump();
      expect(
        find.ancestor(
          of: canvas,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is MouseRegion &&
                widget.cursor == SystemMouseCursors.click,
          ),
        ),
        findsOneWidget,
      );
      await mouse.removePointer();
      await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(painter().dimensionAt(label), isNull);
      expect(painter().dimensionEndpointAt(marker), isNull);
      await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(painter().dimensionAt(label), same(dimension));

      await t.tapAt(origin + painter().project(Vector3(260, 70, 90)));
      await t.pump();
      expect(editor.tool, Tool.select);
      expect(editor.selection, {board.id});
      expect(editor.selectedDimension, isNull);
      expect(find.text('Новая деталь'), findsOneWidget);
      expect(painter().dimensionAt(label), isNull);

      editor.dimensionsByDefault = true;
      editor.refresh();
      await t.pump();
      await t.tapAt(origin + label);
      await t.pump(kDoubleTapTimeout);
      expect(editor.tool, Tool.ruler);
      expect(editor.selectedDimension, same(dimension));
      expect(editor.canUndo, isFalse);
    },
  );

  test('Both dimension endpoints can be picked in an end-on view', () {
    final camera = Camera()..view(ViewAngle.front);
    final dimension = Dimension(
      Anchor(Vector3(0, 0, 0)),
      Anchor(Vector3(0, 70, 0)),
    );
    final project = Project('', [], [dimension]);
    final drawing = DrawingPainter(
      scene: Scene(project, camera, viewport),
      selection: {},
      selectedDimension: dimension,
      dimensions: true,
    );
    final recorder = PictureRecorder();
    drawing.paint(Canvas(recorder), viewport);
    final point = drawing.project(dimension.a.point);
    expect(drawing.project(dimension.b.point), point);
    expect(
      drawing.dimensionEndpointAt(point - const Offset(8, 0)),
      DimensionEndpoint.first,
    );
    expect(
      drawing.dimensionEndpointAt(point + const Offset(8, 0)),
      DimensionEndpoint.second,
    );
    recorder.endRecording().dispose();
  });

  testWidgets('A clearance anchor can move to another parallel shelf', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1180, 740));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lower = Beam(
      1,
      'Нижняя',
      Vector3(80, 70, 40),
      Vector3(200, 50, 18),
      axis(0),
      axis(1),
    );
    final upper = lower.copy(id: 2, origin: Vector3(80, 70, 180));
    final higher = lower.copy(id: 3, origin: Vector3(80, 70, 222));
    final gap = shelfClearance(lower, upper)!;
    final editor = Editor(Project('', [lower, upper, higher], [gap]))
      ..setView(ViewAngle.front)
      ..selectDimension(gap)
      ..fitRequested = false;
    editor.camera
      ..target = room * .5
      ..scale = 1;
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();
    final canvas = find.byKey(const Key('drawing'));
    Offset at(Vector3 p) =>
        t.getTopLeft(canvas) + editor.camera.project(p, t.getSize(canvas));
    await t.tapAt(at(gap.geometry(editor.project)!.to));
    await t.pump();
    expect(editor.editedDimensionEndpoint, DimensionEndpoint.second);
    await t.tapAt(at(Vector3(180, 70, 49)));
    await t.pump();
    expect(editor.project.dimensions.single, same(gap));
    expect(editor.editedDimensionEndpoint, DimensionEndpoint.second);
    await t.tapAt(at(Vector3(180, 70, 230)));
    await t.pump();
    final updated = editor.project.dimensions.single;
    expect(editor.selectedDimension, same(updated));
    expect(editor.editedDimensionEndpoint, isNull);
    expect(updated.clearance, isTrue);
    expect(updated.a, same(gap.a));
    expect(updated.b.beam, higher.id);
    expect(updated.length(editor.project), 164);
  });
}
