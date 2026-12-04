import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neprosto/editor/contact.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/drawing.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/move_snap.dart';
import 'package:neprosto/editor/part_drag.dart';
import 'package:neprosto/editor/scene.dart';
import 'package:neprosto/main.dart';

void main() {
  final room = Vector3(200, 180, 160);
  final board = Beam(
    1,
    'Полка',
    Vector3(30, 40, 20),
    Vector3(80, 40, 16),
    axis(0),
    axis(1),
  );

  for (final sticky in [true, false]) {
    testWidgets(
      'Raise a fitted rail between uprights in 3D (magnet: $sticky)',
      (t) async {
        await t.binding.setSurfaceSize(const Size(1360, 840));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final rail = board.copy(
          origin: Vector3(20, 0, 40),
          size: Vector3(120, 20, 16),
        );
        final upright = board.copy(
          id: 2,
          origin: Vector3.zero(),
          size: Vector3(20, 20, 220),
        );
        final project = Project('', [
          rail,
          upright,
          upright.copy(id: 3, origin: Vector3(140, 0, 0)),
          rail.copy(id: 4, origin: Vector3(20, 0, 24)),
          rail.copy(id: 5, origin: Vector3(20, 0, 170)),
        ]);
        final e = Editor(project)
          ..fitRequested = false
          ..snapByDefault = sticky;
        e.camera
          ..yaw = -.48
          ..pitch = .08
          ..scale = 1.5
          ..target = Vector3(80, 0, 95);
        await t.pumpWidget(NeprostoApp(editor: e));
        await t.pumpAndSettle();
        final canvas = find.byKey(const Key('drawing'));
        final grab = rail.pointAt(Vector3(.37, 0, .5));
        Offset at(double dz) =>
            t.getTopLeft(canvas) +
            e.camera.project(grab + axis(2) * dz, t.getSize(canvas));
        final drag = await t.startGesture(at(0), kind: PointerDeviceKind.mouse);
        for (final dz in [18.0, 83.0, 140.0]) {
          await drag.moveTo(at(dz) + Offset(sticky ? 2 : 0, 0));
          await t.pump();
          final delta = e.single!.origin - rail.origin;
          expect(delta.x, closeTo(0, 1e-6));
          expect(delta.y, closeTo(0, 1e-6));
          expect(delta.z, closeTo(sticky && dz == 140 ? 114 : dz, .51));
          if (sticky) expect(e.project.overlaps, isEmpty);
        }
        await drag.up();
        e.undo();
        expect(e.project, same(project));
        expect(e.canUndo, isFalse);
        await t.pump(kDoubleTapTimeout);
      },
    );
  }

  testWidgets('Tab shows only nonzero gaps between selected parts', (t) async {
    await t.binding.setSurfaceSize(const Size(1360, 840));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lower = board.copy(origin: Vector3(20, 0, 24));
    final upper = lower.copy(id: 2, origin: Vector3(20, 0, 120));
    final post = board.copy(
      id: 3,
      origin: Vector3.zero(),
      size: Vector3(20, 40, 240),
    );
    final project = Project('', [
      lower,
      upper,
      post,
      lower.copy(id: 4, origin: Vector3(20, 0, 80)),
      lower.copy(id: 5, origin: Vector3(20, 0, 136.001)),
    ]);
    final e = Editor(project)
      ..dimensionsByDefault = false
      ..select(1);
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final canvas = find.byKey(const Key('drawing'));
    DrawingPainter painter() =>
        t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
    await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(painter().stockLabels, isNotEmpty);
    expect(painter().selectionClearances, isEmpty);
    e.select(post.id, multi: true);
    await t.pump();
    expect(painter().selectionClearances, isEmpty);
    e.select(lower.id);
    e.select(upper.id, multi: true);
    await t.pump();
    final gap = painter().selectionClearances.single;
    expect({gap.a.beam, gap.b.beam}, {lower.id, upper.id});
    expect([gap.a.point.z, gap.b.point.z], unorderedEquals([40, 120]));

    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
    final outer = painter().selectionClearances.single;
    expect(outer.clearance, isFalse);
    expect({outer.a.beam, outer.b.beam}, {lower.id, upper.id});
    expect([outer.a.point.z, outer.b.point.z], unorderedEquals([24, 136]));
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    final centers = painter().selectionClearances.single;
    expect({centers.a.beam, centers.b.beam}, {lower.id, upper.id});
    expect([centers.a.point.z, centers.b.point.z], unorderedEquals([32, 128]));
    expect(centers.length(project), 96);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(painter().selectionClearances.single.length(project), 112);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
    expect(painter().selectionClearances.single.clearance, isTrue);
    expect(painter().selectionClearances.single.length(project), 80);

    e.select(4, multi: true);
    await t.pump();
    expect(
      painter().selectionClearances.map((g) => g.a.point.distanceTo(g.b.point)),
      unorderedEquals([40, 24]),
    );
    e.select(upper.id);
    e.select(5, multi: true);
    await t.pump();
    expect(painter().selectionClearances, isEmpty);
    e.select(lower.id);
    e.select(upper.id, multi: true);
    await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(painter().selectionClearances, isEmpty);

    await t.sendKeyDownEvent(LogicalKeyboardKey.altRight);
    await t.pump();
    expect(painter().selectionClearances, isEmpty);
    await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(painter().selectionClearances.single.length(project), 112);
    await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(painter().selectionClearances, isEmpty);

    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftRight);
    await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(painter().selectionClearances.single.length(project), 96);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altRight);
    await t.pump();
    expect(painter().selectionClearances.single.length(project), 80);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(painter().selectionClearances, isEmpty);

    await t.tap(find.byKey(const ValueKey('show-dimensions')));
    await t.pump();
    expect(e.dimensionTabHeld, isFalse);
    expect(painter().selectionClearances.single.length(project), 80);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
    expect(painter().selectionClearances.single.length(project), 112);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(painter().selectionClearances.single.length(project), 96);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(painter().selectionClearances.single.length(project), 112);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
    expect(painter().selectionClearances.single.length(project), 80);
    expect(e.project, same(project));
    expect(e.canUndo, isFalse);
  });

  testWidgets('Automatic dimensions and gaps treat each shelf as an assembly', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(960, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lower = board.copy(group: 1, origin: Vector3(0, 0, 20));
    final upper = board.copy(id: 3, group: 2, origin: Vector3(0, 0, 124));
    final project = Project('', [
      lower,
      lower.copy(id: 2, origin: Vector3(90, 0, 20)),
      upper,
      upper.copy(
        id: 4,
        origin: Vector3(105, 0, 120),
        size: Vector3(80, 40, 24),
      ),
      lower.copy(id: 5, hidden: true, origin: Vector3(180, 0, 20)),
      board.copy(id: 6, origin: Vector3(0, 0, 182)),
    ]);
    final editor = Editor(project)
      ..dimensionsByDefault = false
      ..select(1);
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();
    final canvas = find.byKey(const Key('drawing'));
    DrawingPainter painter() =>
        t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
    Iterable<double> gaps() => painter().selectionClearances.map(
      (g) => g.a.point.distanceTo(g.b.point),
    );

    await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(gaps(), isEmpty);
    expect(painter().stockLabels, isEmpty);
    expect(painter().scene.dimensionParts(editor.selection).map((b) => b.id), [
      1,
      2,
      5,
    ]);

    editor.select(3, multi: true);
    await t.pump();
    expect(gaps(), [84]);
    final gap = painter().selectionClearances.single;
    expect({gap.a.beam, gap.b.beam}, {2, 4});

    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
    expect(gaps(), [124]);
    final outer = painter().selectionClearances.single;
    expect({outer.a.beam, outer.b.beam}, {2, 4});
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(gaps(), [104]);
    final centers = painter().selectionClearances.single;
    expect({centers.a.beam, centers.b.beam}, {2, 4});
    expect(centers.a.point.x, closeTo(centers.b.point.x, 1e-7));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
    expect(gaps(), [84]);

    editor.select(6, multi: true);
    await t.pump();
    expect(gaps(), unorderedEquals([84, 42]));

    editor.select(1, individual: true);
    await t.pump();
    expect(painter().stockLabels, isNotEmpty);
    await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
    expect(editor.project, same(project));
  });

  testWidgets(
    'Bumping either rail sets the gap ruler while the uprights guide the slide',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1360, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final rail = board.copy(
        origin: Vector3(20, 0, 120),
        size: Vector3(120, 20, 16),
      );
      final post = board.copy(
        id: 2,
        origin: Vector3.zero(),
        size: Vector3(20, 20, 240),
      );
      final project = Project('', [
        rail,
        post,
        post.copy(id: 3, origin: Vector3(140, 0, 0)),
        rail.copy(id: 4, origin: Vector3(20, 0, 24.234)),
        rail.copy(id: 5, origin: Vector3(20, 0, 180.347)),
        rail.copy(id: 6, origin: Vector3(20, 0, 205)),
        rail.copy(id: 7, origin: Vector3(20, 60, 110)),
        rail.copy(id: 8, origin: Vector3(20, 0, 102), hidden: true),
      ]);
      final e = Editor(project)
        ..select(1)
        ..fitRequested = false;
      e.camera
        ..yaw = -.48
        ..pitch = .1
        ..scale = 1.5
        ..target = Vector3(80, 0, 100);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final canvas = find.byKey(const Key('drawing'));
      DrawingPainter painter() =>
          t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
      expect(painter().selectionClearances, isEmpty);
      final grab = rail.pointAt(Vector3(.4, 0, .5));
      Offset at(double z) =>
          t.getTopLeft(canvas) +
          e.camera.project(grab + axis(2) * (z - 120), t.getSize(canvas));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at(120));
      await mouse.down(at(120));
      Future<void> aim(double z) async {
        await mouse.moveTo(at(z) + const Offset(1, 0));
        await t.pump();
      }

      void ruler(double referenceZ, {bool upper = false}) {
        final (a, b) = painter().moveMeasurements!.span;
        expect(a.z, closeTo(e.single!.origin.z + (upper ? 16 : 0), 1e-6));
        expect(b.z, closeTo(referenceZ, 1e-6));
        expect(a.x, closeTo(b.x, 1e-6));
        expect(a.x, closeTo(80, 1e-6));
        expect(a.y, closeTo(b.y, 1e-6));
      }

      await aim(130.2);
      ruler(180.347, upper: true);
      expect(e.single!.origin.z, closeTo(130.347, 1e-6));
      await aim(130.9);
      expect(e.single!.origin.z, closeTo(131.347, 1e-6));
      await aim(25);
      expect(e.single!.origin.z, closeTo(40.234, 1e-6));
      ruler(40.234);
      await aim(102.3); // Equidistant from the rails falls between two ticks.
      expect(e.single!.origin.z, closeTo(102.234, 1e-6));
      await aim(
        140,
      ); // The upper rail is closer now, but the lower one was touched.
      ruler(40.234);
      expect(e.single!.origin.z, closeTo(140.234, 1e-6));
      await mouse.up();
      await t.pump(kDoubleTapTimeout);
      await mouse.down(at(140.234));
      await aim(148);
      ruler(40.234);
      await aim(190);
      ruler(180.347, upper: true);
      await aim(100);
      ruler(180.347, upper: true);
      await t.sendKeyEvent(LogicalKeyboardKey.digit3);
      await t.sendKeyEvent(LogicalKeyboardKey.digit0);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await mouse.up();
      await mouse.removePointer();
      await t.pump();
      expect(
        e.single!.origin.distanceTo(Vector3(20, 0, 134.347)),
        lessThan(1e-6),
      );
      expect(e.project.dimensions, isEmpty);
      await t.pump(kDoubleTapTimeout);
    },
  );

  test('Fine movement increments use the measured face as zero', () {
    final project = Project('', [
      board,
      board.copy(id: 2, origin: board.origin - axis(2) * 35.123),
    ]);
    final plane = WorkPlane.xz();
    final camera = Camera()..view(ViewAngle.front);
    for (final (step, expectedGap) in [(0.1, 29.4), (0.01, 29.44)]) {
      final drag = MoveSnap(project, {1}, plane, guide: axis(2), stepMm: step);
      final raw = axis(2) * 10.317;
      final snap = drag.apply(
        raw,
        plane.quantize(raw, step),
        camera,
        alongGuide: true,
      );
      final delta = drag.constrain(
        snap.delta,
        camera,
        pointerDelta: raw,
        alongGuide: true,
      );
      final (a, b) = drag.measure(MoveDatum.inner)!.span;
      expect(a.distanceTo(b), closeTo(expectedGap, 1e-8));
      expect(delta.z + 19.123, closeTo(expectedGap, 1e-8));
    }
  });

  test('A side contact can stop drift without taking over the active gap', () {
    final rail = board.copy(
      origin: Vector3(0, 30, 0),
      size: Vector3(40, 10, 8),
    );
    final lower = board.copy(
      id: 2,
      origin: Vector3(-20, 0, 0),
      size: Vector3(90, 10, 8),
    );
    final side = board.copy(
      id: 3,
      origin: Vector3(42, 10, 0),
      size: Vector3(12, 150, 8),
    );
    final snap = MoveSnap(Project('', [rail, lower, side]), {
      1,
    }, WorkPlane.xy());
    final camera = Camera()
      ..view(ViewAngle.top)
      ..scale = 1;
    Vector3 aim(double x, double y) =>
        snap.constrain(Vector3(x, y, 0), camera, planeNormal: axis(2));
    expect(aim(0, -30), Vector3(0, -20, 0));
    expect(aim(4, 45), Vector3(2, 45, 0));
    final gap = snap.measure(MoveDatum.inner)!.span;
    expect(gap.$1.y - gap.$2.y, closeTo(65, 1e-6));
    expect(
      snap.contactGap!.$1.distanceTo(snap.contactGap!.$2),
      closeTo(0, 1e-6),
    );
    // Pushing across the slide, directly into the side, now selects it.
    aim(22, 45);
    final sideGap = snap.measure(MoveDatum.inner)!.span;
    expect(sideGap.$1.x, closeTo(42, 1e-6));
    expect(sideGap.$1.distanceTo(sideGap.$2), closeTo(0, 1e-6));
  });

  test('A tilted upright guides a group grabbed by its top face', () {
    final rail = board.copy(
      origin: Vector3(20, 0, 40),
      size: Vector3(100, 20, 16),
    );
    final post = board.copy(
      id: 2,
      origin: Vector3.zero(),
      size: Vector3(20, 20, 200),
    );
    final project = Project('', [
      rail,
      rail.copy(id: 4, origin: Vector3(20, 0, 24)),
      post,
      post.copy(id: 3, origin: Vector3(120, 0, 0)),
      rail.copy(id: 5, origin: Vector3(20, 20, 40)),
    ]).rotate({1, 2, 3, 4, 5}, axis(1), 19);
    final part = project.byId[1]!;
    final grab = part.pointAt(Vector3(.4, .5, 1));
    const size = Size(600, 400);
    final camera = Camera()
      ..yaw = 0
      ..pitch = .48
      ..scale = 2
      ..target = grab;
    final scene = Scene(project, camera, size);
    final start = camera.project(grab, size);
    final face = scene.hit(start)!;
    expect(face.normal.dot(part.up), closeTo(1, 1e-7));
    final motion = camera.project(grab + part.up * 40, size) - start;
    PartDrag begin(WorkPlane? fixedPlane) => PartDrag.start(
      project: project,
      moving: {1, 5},
      camera: camera,
      grab: grab,
      motion: motion,
      fixedPlane: fixedPlane,
      face: face,
      sticky: true,
    );
    final drag = begin(null);
    expect(drag.guide!.dot(part.up).abs(), closeTo(1, 1e-7));
    final target = drag.target(camera, size, motion, sticky: true);
    expect(
      camera.onPlane(target, size, drag.plane)!.distanceTo(grab + part.up * 40),
      lessThan(1e-7),
    );
    final sideways = motion + const Offset(36, 0);
    expect(drag.target(camera, size, sideways, sticky: true), start + sideways);
    expect(drag.guide, isNull);
    final fixed = begin(WorkPlane.xy());
    expect(fixed.plane.normal.dot(axis(2)).abs(), closeTo(1, 1e-7));
  });

  for (final clearance in [0.0, 4.0]) {
    test(
      'Enter a narrow opening with $clearance mm clearance before sliding up',
      () {
        final rail = board.copy(
          origin: Vector3(24, 0, 5),
          size: Vector3(100, 20, 12),
        );
        final post = board.copy(
          id: 2,
          origin: Vector3(0, 0, 20),
          size: Vector3(20, 20, 160),
        );
        final project = Project('', [
          rail,
          post,
          post.copy(id: 3, origin: Vector3(120 + clearance, 0, 20)),
        ]);
        final plane = WorkPlane.xz();
        final snap = MoveSnap(project, {rail.id}, plane);
        final camera = Camera()
          ..view(ViewAngle.front)
          ..scale = 1;
        final raw = Vector3(1, 0, 75);
        final aligned = snap.apply(raw, raw, camera);
        final delta = snap.constrain(
          aligned.delta,
          camera,
          planeNormal: plane.normal,
        );
        expect(rail.origin + delta, Vector3(20 + clearance / 2, 0, 80));
        expect(project.move({rail.id}, delta).overlaps, isEmpty);
      },
    );
  }

  test('A blocked lateral path cannot seat a rail through another part', () {
    final rail = board.copy(
      origin: Vector3(24, 0, 5),
      size: Vector3(100, 20, 12),
    );
    final post = rail.copy(
      id: 2,
      origin: Vector3(0, 0, 20),
      size: Vector3(20, 20, 160),
    );
    final barrier = rail.copy(
      id: 4,
      origin: Vector3(21, 0, 0),
      size: Vector3(2, 20, 18),
    );
    final project = Project('', [
      rail,
      post,
      post.copy(id: 3, origin: Vector3(120, 0, 20)),
      barrier,
    ]);
    final plane = WorkPlane.xz();
    final snap = MoveSnap(project, {1}, plane);
    final camera = Camera()
      ..view(ViewAngle.front)
      ..scale = 1;
    final raw = Vector3(0, 0, 75);
    final delta = snap.constrain(
      snap.apply(raw, raw, camera).delta,
      camera,
      planeNormal: plane.normal,
    );
    expect(delta.z, lessThanOrEqualTo(3 + 1e-6));
    expect(project.move({1}, delta).overlaps, isEmpty);
  });

  test(
    'Drag anchors at the same screen position must share the drag plane',
    () {
      final a = board.copy(origin: Vector3.zero());
      final b = a.copy(id: 2, origin: Vector3(0, 100, 0));
      final camera = Camera()
        ..view(ViewAngle.front)
        ..scale = 1;
      const size = Size(600, 400);
      final scene = Scene(Project('', [a, b]), camera, size);
      final pos = camera.project(b.origin, size);
      expect(scene.snap(pos, mode: SnapMode.corner)?.beam, a.id);
      final plane = WorkPlane.xz().through(Vector3(0, 50, 0));
      expect(scene.snap(pos, mode: SnapMode.corner, inPlane: plane), isNull);
    },
  );

  for (final placing in [true, false]) {
    testWidgets(
      'Contact gap and Cmd while ${placing ? "placing" : "dragging"} a part',
      (t) async {
        await t.binding.setSurfaceSize(const Size(1360, 840));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final post = board.copy(
          origin: Vector3.zero(),
          size: Vector3(35, 20, 100),
        );
        final fixed = post.copy(
          id: 2,
          origin: Vector3(80, -30, 0),
          size: Vector3(12, 180, 110),
        );
        final project = Project('', [if (!placing) post, fixed]);
        final e = Editor(project)
          ..setView(ViewAngle.top)
          ..dimensionsByDefault = false
          ..fitRequested = false;
        e.camera.scale = 1;
        await t.pumpWidget(NeprostoApp(editor: e));
        await t.pumpAndSettle();
        final canvas = find.byKey(const Key('drawing'));
        DrawingPainter painter() =>
            t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
        Vector3 origin() =>
            placing ? painter().preview!.origin : e.single!.origin;
        double? gap() {
          final line = painter().moveMeasurements?.span;
          if (line == null) return null;
          expect(line.$1.z, closeTo(line.$2.z, 1e-6));
          return line.$1.distanceTo(line.$2);
        }

        final grab = placing
            ? Vector3.zero()
            : post.pointAt(Vector3(.5, .5, 1));
        Offset at(double x, double y) =>
            t.getTopLeft(canvas) +
            e.camera.project(grab + Vector3(x, y, 0), t.getSize(canvas));
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: at(0, 0));
        if (placing) {
          e.beginPlacing(post);
        } else {
          await mouse.down(at(0, 0));
        }
        await t.pump();
        Future<void> aim(double x, double y) async {
          await mouse.moveTo(at(x, y));
          await t.pump();
        }

        await aim(18, 14);
        expect(gap(), isNull);
        await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await t.pump();
        expect(gap(), isNull);
        await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await aim(45, 30); // Land exactly on the face.
        expect(gap(), closeTo(0, 1e-6));
        await aim(20, 30); // Pull away without a modifier.
        expect(gap(), closeTo(25, 1e-6));
        expect(painter().dimensionsVisible, isFalse);
        expect(
          canvas,
          paints
            ..rrect(color: painter().colors.accent)
            ..paragraph(),
        );
        await aim(45, 30);
        await aim(37, 52); // Slide with eight pixels of drift.
        expect(origin(), Vector3(45, 52, 0));
        expect(gap(), closeTo(0, 1e-6));
        List<double> offsets() => [
          for (final (start, end) in painter().moveMeasurements!.ends)
            start.distanceTo(end),
        ];
        expect(offsets(), unorderedEquals([82.0, 78.0]));
        await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await t.pump();
        expect(gap(), closeTo(47, 1e-6)); // 35 + 12.
        expect(offsets(), unorderedEquals([102.0, 98.0]));
        await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await t.pump();
        expect(gap(), closeTo(23.5, 1e-6));
        expect(offsets(), [2.0]);
        expect(origin(), Vector3(45, 52, 0));
        await aim(21, 62);
        expect(gap(), closeTo(47.5, 1e-6));
        await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await t.pump();
        expect(gap(), closeTo(71, 1e-6));
        await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await t.pump();
        expect(gap(), closeTo(24, 1e-6));
        await aim(55, 70);
        expect(origin().x, 45);
        await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await t.pump();
        expect(gap(), isNull);
        expect(origin().x, 55);
        await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await t.pump();
        expect(origin().x, placing ? 55 : 57);
        await aim(20, 72);
        await aim(45, 73);
        await aim(20, 75);
        expect(gap(), closeTo(25, 1e-6));
        await aim(45, 75);
        await t.pump(const Duration(milliseconds: 400));
        await aim(24, 79); // Pull away with slight sideways drift.
        expect(origin(), Vector3(24, 75, 0));
        await aim(20, 125);
        expect(origin(), Vector3(20, 75, 0));
        expect(gap(), closeTo(25, 1e-6));
        await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await t.pump();
        expect(origin(), Vector3(20, 125, 0));
        expect(gap(), isNull);
        await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await aim(20, 75);
        final last = origin();
        if (placing) await mouse.down(at(20, 75));
        await mouse.up();
        await mouse.removePointer();
        await t.pump();
        expect(e.single!.origin, last);
        expect(gap(), isNull);
        expect(e.project.dimensions, isEmpty);
        e.undo();
        expect(e.project, same(project));
        await t.pump(kDoubleTapTimeout);
      },
    );
  }

  test(
    'Rotated selection meets two walls together and stays in the work plane',
    () {
      final other = board.copy(id: 2, origin: Vector3(70, 60, 30));
      final project = Project('', [
        board,
        other,
      ]).withWorkspace(room).rotate({1, 2}, axis(2), 28);
      final bounds = project.partBounds!;
      final camera = Camera()
        ..view(ViewAngle.top)
        ..scale = 2;
      final raw = Vector3(room.x - bounds.high.x - 2, -bounds.low.y + 2, 0);
      final snap = MoveSnap(project, {
        1,
        2,
      }, WorkPlane.xy()).apply(raw, raw, camera);
      expect(snap.guides, hasLength(2));
      expect(bounds.high.x + snap.delta.x, closeTo(room.x, 1e-7));
      expect(bounds.low.y + snap.delta.y, closeTo(0, 1e-7));
      expect(snap.delta.z, closeTo(0, 1e-7));

      final slope = WorkPlane(
        '',
        Vector3.zero(),
        Vector3(1, 0, 1).normalized(),
        axis(1),
      );
      final travel = room.z - bounds.high.z;
      final diagonal = Vector3(travel - 2, 0, travel - 2);
      final tallRoom = project.withWorkspace(Vector3(500, 180, room.z));
      camera.facePlane(slope);
      final up = MoveSnap(tallRoom, {
        1,
        2,
      }, slope).apply(diagonal, diagonal, camera);
      expect(up.delta.dot(slope.normal), closeTo(0, 1e-7));
      expect(bounds.high.z + up.delta.z, closeTo(room.z, 1e-7));
    },
  );

  for (final (placing, releaseBeforeEnter) in [
    (false, false),
    (false, true),
    (true, false),
  ]) {
    testWidgets(
      'Enter commits one exact gap while ${placing ? "placing" : "dragging"} (mouse released: $releaseBeforeEnter)',
      (t) async {
        await t.binding.setSurfaceSize(const Size(1360, 840));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final part = board.copy(
          origin: Vector3(20, 40, 0),
          size: Vector3(10, 30, 15),
        );
        final fixed = part.copy(
          id: 2,
          origin: Vector3(100, 20, 0),
          size: Vector3(12, 100, 15),
        );
        final project = Project(
          '',
          [if (!placing) part, fixed],
          const [],
          LengthUnit.centimeter,
          room,
        );
        final e = Editor(project)
          ..setView(ViewAngle.top)
          ..fitRequested = false
          ..snap = false;
        e.camera.scale = 1;
        await t.pumpWidget(NeprostoApp(editor: e));
        await t.pumpAndSettle();
        final canvas = find.byKey(const Key('drawing'));
        DrawingPainter painter() =>
            t.widget<CustomPaint>(canvas).painter! as DrawingPainter;
        final grab = placing ? part.origin : part.pointAt(Vector3(.5, .5, 1));
        final start =
            t.getTopLeft(canvas) + e.camera.project(grab, t.getSize(canvas));
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: start);
        if (placing) {
          e.beginPlacing(part);
        } else {
          await mouse.down(start);
        }
        await t.pump();
        await mouse.moveTo(start + const Offset(70, 0));
        await t.pump();
        expect(
          painter().moveMeasurements!.span.$1.distanceTo(
            painter().moveMeasurements!.span.$2,
          ),
          closeTo(0, 1e-6),
        );
        Future<void> key(LogicalKeyboardKey key) async {
          await t.sendKeyEvent(key);
          await t.pump();
        }

        await key(LogicalKeyboardKey.digit1);
        await key(LogicalKeyboardKey.escape);
        expect(painter().moveInputLabel, isNull);
        expect(painter().moveMeasurements, isNotNull);
        await key(LogicalKeyboardKey.minus);
        await key(LogicalKeyboardKey.digit9);
        await key(LogicalKeyboardKey.enter);
        expect(painter().moveInputLabel, contains('Невозможно'));
        expect(e.canUndo, isFalse);
        await key(LogicalKeyboardKey.backspace);
        await key(LogicalKeyboardKey.backspace);
        await key(LogicalKeyboardKey.numpad2);
        await key(LogicalKeyboardKey.comma);
        await key(LogicalKeyboardKey.digit3);
        await key(LogicalKeyboardKey.digit5);
        expect(painter().moveInputLabel, contains('2,35'));
        await mouse.moveTo(start + const Offset(55, 25));
        if (releaseBeforeEnter) await mouse.up();
        await t.pump();
        await key(LogicalKeyboardKey.numpadEnter);
        expect(
          e.single!.origin.distanceTo(Vector3(66.5, 40, 0)),
          lessThan(1e-7),
        );
        expect(painter().moveMeasurements, isNull);
        await mouse.moveTo(start + const Offset(10, 0));
        if (!placing && !releaseBeforeEnter) await mouse.up();
        await mouse.removePointer();
        await t.pump();
        expect(e.project.beams, hasLength(2));
        expect(e.single!.origin.x, closeTo(66.5, 1e-7));
        e.undo();
        expect(e.project, same(project));
        expect(e.canUndo, isFalse);
        await t.pump(kDoubleTapTimeout);
      },
    );
  }

  test(
    'Exact distances use the displayed datum and stop at intervening stock',
    () {
      final part = board.copy(
        origin: Vector3(40, 40, 0),
        size: Vector3(10, 20, 10),
      );
      final reference = part.copy(id: 2, origin: Vector3(100, 40, 0));
      final barrier = part.copy(id: 3, origin: Vector3(18, 40, 0));
      final motion = MoveSnap(Project('', [part, reference, barrier]), {
        1,
      }, WorkPlane.xy());
      final camera = Camera()..view(ViewAngle.top);
      motion.constrain(Vector3(60, 0, 0), camera, planeNormal: axis(2));
      for (final (datum, distance) in [
        (MoveDatum.inner, 5.25),
        (MoveDatum.outer, 25.25),
        (MoveDatum.centers, 15.25),
      ]) {
        expect(
          motion.offsetForLength(datum, distance)!.x,
          closeTo(44.75, 1e-7),
        );
      }
      expect(motion.offsetForLength(MoveDatum.outer, 5), isNull);
      expect(motion.offsetForLength(MoveDatum.inner, 80), isNull);
      expect(motion.offsetForLength(MoveDatum.inner, 0)!.x, closeTo(50, 1e-7));

      final withoutBarrier = MoveSnap(
        Project('', [part, reference]).withWorkspace(room),
        {1},
        WorkPlane.xy(),
      );
      withoutBarrier.constrain(Vector3(60, 0, 0), camera, planeNormal: axis(2));
      expect(
        withoutBarrier.offsetForLength(MoveDatum.inner, 150)!.x,
        closeTo(-100, 1e-7),
      );
    },
  );

  testWidgets(
    'A held contact tracks the face tangent past its end on a rotated plane',
    (t) async {
      final part = board.copy(origin: Vector3.zero(), size: Vector3(20, 10, 8));
      final fixed = part.copy(
        id: 2,
        origin: Vector3(60, 0, 0),
        size: Vector3(10, 45, 8),
      );
      final stop = part.copy(
        id: 3,
        origin: Vector3(10, 100, 0),
        size: Vector3(70, 10, 8),
      );
      final project = Project('', [
        part,
        fixed,
        stop,
      ]).rotate({1, 2, 3}, Vector3(1, 2, 3).normalized(), 37);
      final stock = project.byId[1]!;
      final plane = WorkPlane('', stock.origin, stock.along, stock.across);
      final camera = Camera()
        ..facePlane(plane)
        ..scale = 1;
      final motion = MoveSnap(
        project,
        {1},
        plane,
        clock: t.binding.samplingClock.stopwatch(),
      );
      Vector3 aim(double x, double y) => motion.constrain(
        plane.u * x + plane.v * y,
        camera,
        planeNormal: plane.normal,
      );
      expect(aim(55, 0).distanceTo(plane.u * 40), lessThan(1e-6));
      await t.pump(const Duration(milliseconds: 400));
      expect(
        aim(57, 20).distanceTo(plane.u * 40 + plane.v * 20),
        lessThan(1e-6),
      );
      expect(
        motion
            .offsetForLength(MoveDatum.inner, 8)!
            .distanceTo(plane.u * 40 + plane.v * 53),
        lessThan(1e-6),
      );
      expect(
        aim(-100, 70).distanceTo(plane.u * 40 + plane.v * 70),
        lessThan(1e-6),
      );
      expect(
        aim(180, 170).distanceTo(plane.u * 40 + plane.v * 90),
        lessThan(1e-6),
      );
    },
  );

  testWidgets('Place a part by its corner on or past a workspace guide', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1360, 840));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final project = Project('', [board]).withWorkspace(room);
    final e = Editor(project)
      ..setView(ViewAngle.top)
      ..select(board.id)
      ..setTool(Tool.move)
      ..fitRequested = false;
    e.camera
      ..target = room * .5
      ..scale = 1;
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final canvas = find.byKey(const Key('drawing'));
    Offset at(Vector3 world) =>
        t.getTopLeft(canvas) + e.camera.project(world, t.getSize(canvas));
    await t.tapAt(at(board.corner(7)));
    await t.pump();
    expect(e.first?.beam, board.id);
    await t.tapAt(at(Vector3(room.x - 4, 120, board.corner(7).z)));
    await t.pump();
    expect(e.single!.corner(7), Vector3(room.x, 120, board.corner(7).z));
    e.undo();
    expect(e.project, same(project));
    await t.pump(kDoubleTapTimeout);
    e.setTool(Tool.move);
    await t.pump();
    await t.tapAt(at(board.corner(7)));
    await t.pump();
    final outside = Vector3(room.x + 30, 120, board.corner(7).z);
    await t.tapAt(at(outside));
    await t.pump();
    expect(e.single!.corner(7), outside);
  });

  for (final positive in [false, true]) {
    testWidgets(
      'Resize the ${positive ? "right" : "left"} end to a wall, release and undo',
      (t) async {
        await t.binding.setSurfaceSize(const Size(1360, 840));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final project = Project('', [board]).withWorkspace(room);
        final e = Editor(project)
          ..setView(ViewAngle.top)
          ..select(board.id)
          ..fitRequested = false;
        e.camera
          ..target = room * .5
          ..scale = 1;
        await t.pumpWidget(NeprostoApp(editor: e));
        await t.pumpAndSettle();
        final canvas = find.byKey(const Key('drawing'));
        final edge = board.pointAt(Vector3(positive ? 1 : 0, .5, 1));
        final start =
            t.getTopLeft(canvas) + e.camera.project(edge, t.getSize(canvas));
        final wall = positive ? room.x : 0.0, sign = positive ? 1.0 : -1.0;
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await mouse.addPointer(location: start);
        await mouse.down(start);
        Future<void> drag(double x) async {
          await mouse.moveTo(start + Offset(x - edge.x, 0));
          await t.pump();
        }

        double end() => positive ? e.single!.corner(1).x : e.single!.origin.x;
        await drag(wall - sign * 4);
        expect(end(), wall);
        await drag(wall - sign * 8);
        expect(end(), wall);
        await drag(wall - sign * 12);
        expect(end(), wall - sign * 12);
        await drag(wall + sign * 20);
        expect(end(), wall + sign * 20);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.pump();
        expect(end(), wall + sign * 20);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pump();
        expect(end(), wall + sign * 20);
        expect(
          positive ? e.single!.origin : e.single!.corner(1),
          positive ? board.origin : board.corner(1),
        );
        await mouse.up();
        await mouse.removePointer();
        await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        e.undo();
        expect(e.project, same(project));
        await t.pump(kDoubleTapTimeout);
      },
    );
  }

  for (final sticky in [false, true]) {
    testWidgets(
      'Shift resize aligns a side-by-side end and respects the stop (magnet: $sticky)',
      (t) async {
        await t.binding.setSurfaceSize(const Size(1360, 840));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final neighbour = board.copy(
          id: 2,
          origin: Vector3(86.5, 80, 20),
          size: Vector3(40, 20, 16),
        );
        final barrier = board.copy(id: 3, origin: Vector3(180, 40, 20));
        final beyond = neighbour.copy(id: 4, origin: Vector3(182, 80, 20));
        final project = Project('', [board, neighbour, barrier, beyond]);
        final e = Editor(project)
          ..setView(ViewAngle.top)
          ..select(board.id)
          ..snapByDefault = sticky
          ..fitRequested = false;
        e.camera
          ..target = room * .5
          ..scale = 1;
        await t.pumpWidget(NeprostoApp(editor: e));
        await t.pumpAndSettle();
        final canvas = find.byKey(const Key('drawing'));
        final edge = board.pointAt(Vector3(1, .5, 1));
        final start =
            t.getTopLeft(canvas) + e.camera.project(edge, t.getSize(canvas));
        final modifier = defaultTargetPlatform == TargetPlatform.macOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        if (!sticky) await t.sendKeyDownEvent(modifier);
        await mouse.addPointer(location: start);
        await mouse.down(start);

        Future<void> drag(double x) async {
          await mouse.moveTo(start + Offset(x - edge.x, 0));
          await t.pump();
        }

        Future<void> setAlignment(bool enabled) async {
          if (enabled == sticky) {
            await t.sendKeyUpEvent(modifier);
          } else {
            await t.sendKeyDownEvent(modifier);
          }
          await t.pump();
        }

        double end() => e.single!.corner(1).x;
        List<MoveGuide> guides() =>
            (t.widget<CustomPaint>(canvas).painter! as DrawingPainter)
                .moveGuides;
        await drag(89);
        expect(end(), 86.5);
        await drag(123);
        expect(end(), 126.5);
        expect(guides().single.line.$1.x, 126.5);
        await drag(119);
        expect(end(), 126.5);
        await setAlignment(false);
        expect(end(), 119);
        expect(guides(), isEmpty);
        await drag(123);
        expect(end(), 123);
        await setAlignment(true);
        expect(end(), 126.5);
        await drag(115);
        expect(end(), 115);
        await drag(183);
        expect(end(), 180);
        expect(guides().single.line.$1.x, 180);
        await drag(200);
        expect(end(), 180);
        expect(guides(), isEmpty);
        expect(e.project.overlaps, isEmpty);
        await setAlignment(false);
        expect(end(), 180);
        expect(guides(), isEmpty);
        expect(e.single!.origin, board.origin);
        for (final part in [neighbour, barrier, beyond]) {
          expect(e.project.byId[part.id], same(part));
        }
        await mouse.up();
        await mouse.removePointer();
        if (sticky) await t.sendKeyUpEvent(modifier);
        await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        e.undo();
        expect(e.project, same(project));
        await t.pump(kDoubleTapTimeout);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );
  }
}
