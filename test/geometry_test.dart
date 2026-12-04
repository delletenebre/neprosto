import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:neprosto/editor/arithmetic.dart';
import 'package:neprosto/editor/assembly.dart';
import 'package:neprosto/editor/contact.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/joint.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/move_snap.dart';
import 'package:neprosto/editor/step.dart';
import 'package:neprosto/editor/positioning.dart';
import 'package:neprosto/editor/scene.dart';

import 'dart:ui' show Offset, Size;

Beam bar(
  int id,
  double x,
  double y,
  double z,
  double length, {
  double width = 30,
  double height = 40,
}) => Beam(
  id,
  'Брусок $id',
  Vector3(x, y, z),
  Vector3(length, width, height),
  axis(0),
  axis(1),
);
void near(Vector3 a, Vector3 b) => expect(a.distanceTo(b), lessThan(1e-6));

void main() {
  test('Distribution follows rotated stock and balances off-step space', () {
    final project = Project('', [
      bar(1, 0, 0, 0, 320),
      bar(2, 0, 32, 0, 320, width: 16),
      bar(3, 0, 68, 0, 320, width: 22),
      bar(4, 0, 99.25, 0, 320),
      bar(5, 0, 145, 0, 320),
    ]).rotate({1, 2, 3, 4, 5}, axis(2), 37);
    final e = Editor(project)..selection = {4, 1, 3, 2};
    e.distributeSelection();
    for (final id in [1, 4, 5]) {
      expect(e.project.byId[id], same(project.byId[id]));
    }
    final direction = project.byId[1]!.across;
    final expected = [10.25, 11.0, 10.0];
    for (var id = 1; id < 4; id++) {
      final a = e.project.byId[id]!, b = e.project.byId[id + 1]!;
      expect(
        (b.origin - a.origin).dot(direction) - a.size.y,
        closeTo(expected[id - 1], 1e-9),
      );
      near(a.along, project.byId[id]!.along);
      expect(a.size, project.byId[id]!.size);
    }
    final distributed = e.project;
    e.distributeSelection();
    expect(e.project, same(distributed));
    e.undo();
    expect(e.project, same(project));
  });

  test('Distribution reports insufficient room without moving any part', () {
    final project = Project('', [
      bar(1, 0, 0, 0, 320),
      bar(2, 0, 32, 0, 320, width: 60),
      bar(3, 0, 80, 0, 320),
    ]);
    final e = Editor(project)..selection = {1, 2, 3};
    e.distributeSelection();
    expect(e.project, same(project));
    expect(e.canUndo, isFalse);
    expect(
      e.message,
      'Между крайними деталями не хватает места для остальных.',
    );
  });

  test(
    'A vertical part can turn around Z using its width as the reference',
    () {
      final post = bar(1, 0, 0, 0, 100).copy(along: axis(2), across: axis(0));
      final project = Project('', [post]);
      final turned = project.setPlanAngle(1, 30);
      final placed = turned.byId[1]!;
      near(placed.along, axis(2));
      near(placed.across, turn(axis(0), axis(2), math.pi / 6));
      expect(placed.planAngle, closeTo(30, 1e-10));
      expect(turned.setPlanAngle(1, 210), same(turned));
      expect(turned.incline(1, 45).byId[1]!.planAngle, closeTo(30, 1e-10));
    },
  );

  group('Duplicate placement', () {
    final rail = bar(1, 30, 0, 100, 240, width: 20, height: 40);
    final posts = [
      for (final (id, x) in [(2, 0.0), (3, 270.0)])
        bar(id, x, 0, 0, 30, width: 45, height: 400),
    ];

    test('a rail stays between its uprights on repeated duplication', () {
      final editor = Editor(Project('', [rail, ...posts]))..select(1);
      for (var i = 0; i < 2; i++) {
        final previous = editor.single!;
        editor.duplicate();
        final copy = editor.single!;
        expect(copy.origin.x, rail.origin.x);
        expect(copy.origin.y, rail.origin.y);
        expect(copy.origin.z, greaterThanOrEqualTo(previous.origin.z + 40));
        for (final post in posts) {
          expect(connectionContacts([copy, post]), isNotEmpty);
        }
        expect(editor.project.overlaps, isEmpty);
      }
    });

    test('uses the space below when a rail is blocked above', () {
      final above = rail.copy(id: 4, origin: rail.origin + axis(2) * 45);
      final editor = Editor(Project('', [rail, ...posts, above]))..select(1);
      editor.duplicate();
      final copy = editor.single!;
      expect(copy.origin.x, rail.origin.x);
      expect(copy.origin.y, rail.origin.y);
      expect(copy.origin.z, lessThanOrEqualTo(rail.origin.z - 40));
      expect(editor.project.overlaps, isEmpty);
    });

    test('a rotated frame keeps both end contacts', () {
      final frame = Project('', [
        rail,
        ...posts,
      ]).rotate({1, 2, 3}, axis(2), 32);
      final editor = Editor(frame)..select(1);
      final original = editor.single!;
      editor.duplicate();
      final copy = editor.single!;
      near(copy.origin - original.origin, Vector3(0, 0, 50));
      for (final id in [2, 3]) {
        expect(connectionContacts([copy, frame.byId[id]!]), isNotEmpty);
      }
      expect(editor.project.overlaps, isEmpty);
    });

    test('a diagonal panel clears its thickness on one world axis', () {
      final panel = bar(1, 0, 0, 0, 600, width: 20, height: 200);
      final frame = Project('', [panel]).rotate({1}, axis(2), 45);
      final editor = Editor(frame)..select(1);
      editor.duplicate();
      final offset = editor.single!.origin - frame.beams.single.origin;
      near(offset, Vector3(20 * math.sqrt2 + 10, 0, 0));
      expect(editor.project.overlaps, isEmpty);
    });

    test('finds an in-room slot beyond an occupied neighbour', () {
      final a = bar(1, 0, 0, 0, 80);
      final divider = bar(2, 0, 0, 44, 80, height: 6).copy(hidden: true);
      final project = Project('', [
        a,
        divider,
      ]).withWorkspace(Vector3(80, 30, 90));
      final editor = Editor(project)..select(1);
      editor.duplicate();
      near(editor.single!.origin, Vector3(0, 0, 50));
      expect(editor.project.overlaps, isEmpty);
    });

    test('fits a whole group into an exact-width slot', () {
      final a = bar(1, 0, 0, 0, 80, height: 60).copy(group: 1);
      final b = a.copy(id: 2, origin: Vector3(0, 0, 90));
      final spacer = bar(3, 0, 30, 65, 80, height: 20);
      final project = Project('', [
        a,
        b,
        spacer,
      ]).withWorkspace(Vector3(80, 60, 150));
      final editor = Editor(project)..select(1);
      editor.duplicate();
      near(editor.project.byId[4]!.origin - a.origin, Vector3(0, 30, 0));
      near(editor.project.byId[5]!.origin - b.origin, Vector3(0, 30, 0));
      expect(editor.selection, {4, 5});
      expect(editor.project.overlaps, isEmpty);
      editor.undo();
      expect(editor.project, same(project));
    });
  });

  test(
    'Rear offset datum survives edits and reopening an unbounded project',
    () {
      final legacy = Project('', [
        bar(1, 0, 70, 0, 40),
        bar(2, 12, 20, 8, 50),
      ]).toJson()..remove('rearY');
      final project = Project.fromJson(legacy);
      Vector3 offsets(Project p, int id) =>
          p.offsetsOf(Bounds3.points(p.byId[id]!.corners));

      near(offsets(project, 1), Vector3.zero());
      near(offsets(project, 2), Vector3(12, 50, 8));
      final moved = project.move({1}, Vector3(0, -20, 0));
      final restored = Project.decode(moved.encode());
      near(offsets(restored, 1), Vector3(0, 20, 0));
      near(offsets(restored, 2), Vector3(12, 50, 8));
      near(offsets(restored.remove({1}), 2), Vector3(12, 50, 8));
      final bounded = restored.withWorkspace(Vector3(200, 150, 200));
      near(offsets(bounded, 1), Vector3(0, 70, 0));
      near(offsets(bounded.withWorkspace(null), 1), Vector3(0, 70, 0));
    },
  );

  test('Workspace travel uses all selected corners and permits a return from outside', () {
    final room = Vector3(200, 180, 160);
    const ids = {1, 2};
    final project = Project('', [
      bar(1, 20, 30, 40, 60),
      bar(2, 100, 90, 80, 40),
    ]).rotate(ids, axis(2), 25).withWorkspace(room);
    final low = project.move(ids, Vector3.all(-1000), withinWorkspace: true);
    near(low.partBounds!.low, Vector3.zero());
    final high = project.move(ids, Vector3.all(1000), withinWorkspace: true);
    near(high.partBounds!.high, room);
    near(
      high.byId[2]!.origin - high.byId[1]!.origin,
      project.byId[2]!.origin - project.byId[1]!.origin,
    );

    final outside = low.move(ids, Vector3(-12, 0, 0));
    expect(
      outside.move(ids, Vector3(-8, 0, 0), withinWorkspace: true),
      same(outside),
    );
    near(
      outside
          .move(ids, Vector3(5, 0, 0), withinWorkspace: true)
          .partBounds!
          .low,
      Vector3(-7, 0, 0),
    );

    final normal = Vector3(1, 0, -1).normalized();
    final diagonal = project
        .moveLimits(ids)!
        .clampTranslation(Vector3(150, 0, 150), planeNormal: normal);
    expect(diagonal.dot(normal), closeTo(0, 1e-7));
    expect(diagonal.x, lessThan(150));
  });

  test('Ruler guides stay on the visible face in perspective', () {
    const viewport = Size(900, 600);
    final board = bar(1, 0, 0, 0, 600, height: 60);
    final camera = Camera()
      ..view(ViewAngle.perspective)
      ..target = Vector3(300, 0, 30)
      ..scale = 1.5
      ..eyeDistance = 600;
    final project = Project('Полка', [board]);
    final scene = Scene(project, camera, viewport);
    final point = Vector3(210, 0, 30);
    final pos = camera.project(point, viewport);
    final target = scene.rulerTarget(pos + const Offset(0, 2), sticky: true)!;
    expect(target.face?.face, 2);
    expect(target.anchor.point.z, closeTo(30, 1e-8));
    expect(target.anchor.point.y, closeTo(0, 1e-8));
    near(target.anchor.point, target.anchor.resolve(project));
    near(scene.rulerTarget(pos, sticky: true)!.anchor.point, point);
    final free = scene.rulerTarget(pos + const Offset(0, 2), sticky: false)!;
    expect(free.guide, isNull);
    expect((free.anchor.point.z - 30).abs(), greaterThan(.1));
    final cover = bar(2, 0, -50, -50, 600, width: 30, height: 220);
    final covered = Scene(
      project.copy(beams: [board, cover]),
      camera,
      viewport,
    );
    expect(covered.rulerTarget(pos, sticky: true)!.face?.beam.id, 2);
  });

  test('Hiding an upper part exposes the part below and preserves the assembly on disk', () {
    final bottom = bar(1, 0, 0, 0, 100).copy(group: 1);
    final top = bottom.copy(id: 2, origin: Vector3(0, 0, 60));
    final dimension = Dimension(
      Anchor(bottom.corner(7), 1, 7),
      Anchor(top.corner(7), 2, 7),
    );
    final original = Project('Рама', [bottom, top], [dimension]);
    final e = Editor(original)..select(2);
    const viewport = Size(600, 400);
    final camera = Camera()..view(ViewAngle.top);
    final at = camera.project(top.pointAt(Vector3.all(.5)), viewport);
    Scene scene() => Scene(e.project, camera, viewport);
    expect(scene().hit(at)?.beam.id, 2);
    e.setPartsHidden({2}, true);
    expect(e.selection, {1});
    expect(scene().hit(at)?.beam.id, 1);
    expect(scene().snap(at, mode: SnapMode.surface)?.beam, 1);
    expect(scene().project.dimensions, isEmpty);
    e.selectAll();
    expect(e.selection, {1});
    e.select(1);
    expect(e.selection, {1});
    final restored = Project.decode(e.project.encode());
    expect(restored.assembly(1), {1, 2});
    expect(restored.byId[2]!.hidden, isTrue);
    expect(restored.dimensions.single.b.beam, 2);
    e.undo();
    expect(scene().hit(at)?.beam.id, 2);
    e.redo();
    expect(scene().hit(at)?.beam.id, 1);
  });

  test(
    'Dragging aligns stock ends and matches the clear space between slats',
    () {
      final parts = [
        bar(1, 0, 0, 0, 300),
        bar(2, 0, 38.25, 0, 300, width: 40),
        bar(3, 21, 160, 0, 300),
        bar(4, 0, 80, 90, 300),
      ];
      final cam = Camera()
        ..view(ViewAngle.top)
        ..scale = 1;
      final project = Project('Столешница', parts);
      final m = MoveSnap(project, {3}, WorkPlane.xy());
      final raw = Vector3(-19.8, -72, 0);
      final matched = m.apply(raw, raw, cam);
      near(matched.delta, Vector3(-21, -73.5, 0));
      expect(
        matched.guides.map((g) => g.gap).nonNulls.single,
        closeTo(8.25, 1e-7),
      );
      // A group moves rigidly as one footprint.
      final assembly = project.copy(beams: [...parts, bar(5, 21, 200, 0, 300)]);
      final group = MoveSnap(assembly, {
        3,
        5,
      }, WorkPlane.xy()).apply(raw, raw, cam);
      near(group.delta, matched.delta);
      // Between two neighbours the gaps can be equalised even without a third reference.
      final middle = Project('Полки', [
        parts[0],
        bar(2, 0, 110, 0, 300),
        parts[2],
      ]);
      final between = Vector3(-21, -103.75, 0);
      final centered = MoveSnap(middle, {
        3,
      }, WorkPlane.xy()).apply(between, between, cam);
      near(centered.delta, Vector3(-21, -105, 0));
      expect(
        centered.guides.map((g) => g.gap).nonNulls.single,
        closeTo(25, 1e-7),
      );
      final rotated = project.rotate(project.byId.keys.toSet(), axis(2), 30);
      final offset = turn(raw, axis(2), math.pi / 6);
      final rotatedSnap = MoveSnap(rotated, {
        3,
      }, WorkPlane.xy()).apply(offset, offset, cam);
      near(rotatedSnap.delta, turn(matched.delta, axis(2), math.pi / 6));
    },
  );

  test(
    'Independent locks preserve 30×40 stock and rail contacts while resizing',
    () {
      final leg = Beam(
        1,
        'Стойка',
        Vector3.zero(),
        Vector3(400, 30, 40),
        axis(2),
        axis(0),
        locks: 6,
      );
      final p = Project('Рама', [
        leg,
        leg.copy(id: 2, origin: Vector3(970, 0, 0)),
        bar(3, 30, 0, 360, 940),
      ]);
      final r = resizeAssembly(p, {1, 2, 3}, axis(0), 1200);
      expect(r.error, isNull);
      final next = r.project;
      expect(next.byId[2]!.origin.x, 1170);
      expect(next.byId[2]!.size, leg.size);
      expect(next.byId[3]!.size.x, 1140);
      expect(next.byId[3]!.corner(1).x, next.byId[2]!.origin.x);
      expect(resizeAssembly(p, {1, 2, 3}, axis(0), 59).error, isNotNull);
      expect(bar(4, 0, 0, 0, 400).locks, 0);
    },
  );
  test(
    'A dragged end hits the first obstruction and ignores touching sides',
    () {
      final a = bar(1, 0, 0, 0, 100),
          side = bar(2, 80, 30, 0, 70),
          stop = bar(3, 220, 0, 0, 30);
      final contact = firstContact(a, 0, true, [
        side,
        stop,
        bar(4, 175, 0, 0, 5),
      ])!;
      expect(contact.travel, 75);
      expect(contact.obstacle, 4);
      final grown = resizeEnd(a, 0, true, 120, stop: contact);
      expect(grown.size.x, 175);
      expect(intersects(grown, bar(4, 175, 0, 0, 5)), false);
      final back = firstContact(a, 0, false, [bar(5, -100, 0, 0, 70)])!;
      near(resizeEnd(a, 0, false, 45, stop: back).corner(1), a.corner(1));
      expect(back.travel, 30);
      expect(firstContact(a, 0, true, [side]), null);
      expect(firstContact(a, 0, true, [bar(6, 100, 0, 0, 30)])!.travel, 0);
    },
  );
  test('Rotated stock has exact contact and volume overlap detection', () {
    final p = Project('Рама', [bar(1, 0, 0, 0, 100), bar(2, 180, 0, 0, 40)]);
    final turned = p.rotate({1, 2}, axis(2), 31);
    final a = turned.byId[1]!, b = turned.byId[2]!;
    final contact = firstContact(a, 0, true, [b])!;
    expect(contact.travel, closeTo(80, 1e-6));
    expect(intersects(resizeEnd(a, 0, true, 80), b), false);
    expect(intersects(resizeEnd(a, 0, true, 80.01), b), true);
  });
  test('Fitting needs two opposing supports and an unlocked dimension', () {
    final part = bar(1, 20, 0, 0, 40);
    final touching = bar(2, 0, 0, 0, 20);
    final stop = bar(3, 90, 0, 0, 30);
    final beside = bar(4, 65, 30, 0, 20);
    for (final parts in [
      [part, touching, beside],
      [part.copy(locks: 1), touching, stop],
      [part, touching, stop.copy(origin: Vector3(59, 0, 0))],
    ]) {
      final project = Project('Рама', parts);
      final e = Editor(project)..select(part.id);
      e.stretchBetweenSupports(height: false);
      expect(e.project, same(project));
      expect(e.canUndo, false);
    }
    final frame = Project('Рама', [part, touching, stop, beside]);
    final rotated = frame.rotate(frame.byId.keys.toSet(), axis(2), 25);
    final e = Editor(rotated)..select(part.id);
    e.stretchBetweenSupports(height: false);
    near(e.single!.origin, rotated.byId[part.id]!.origin);
    expect(e.single!.size.x, closeTo(70, 1e-6));
    expect(e.project.overlaps, isEmpty);
  });
  test('Face placement rotates a group rigidly and mates opposite normals', () {
    final a = bar(1, 0, 0, 0, 100), b = bar(2, 300, 40, 30, 200);
    final p = Project('', [a, a.copy(id: 3, origin: Vector3(0, 50, 0)), b]);
    final from = Anchor(
      faceCenter(a, 0, true),
      1,
      0,
      Vector3(1, .5, .5),
      'Плоскость',
      1,
    );
    final to = Anchor(
      faceCenter(b, 2, true),
      2,
      0,
      Vector3(.5, .5, 1),
      'Плоскость',
      5,
    );
    final moved = mate(p, {1, 3}, from, to);
    near(from.resolve(moved), to.resolve(moved));
    near(moved.byId[1]!.along, -b.up);
    expect(
      moved.byId[1]!.origin.distanceTo(moved.byId[3]!.origin),
      closeTo(50, 1e-6),
    );
  });
  test(
    'Miter faces coincide and 30° deflection gives a 15° cut and edge lengths',
    () {
      for (final bend in [true, false]) {
        for (final endA in [true, false]) {
          for (final endB in [true, false]) {
            for (final flip in [true, false]) {
              final j = makeJoint(
                bar(1, 0, 0, 0, 500),
                bar(2, 580, 120, 90, 430),
                firstEnd: endA,
                secondEnd: endB,
                inside: 150,
                bendThroughWidth: bend,
                flip: flip,
              );
              expect(j.saw, closeTo(15, 1e-6));
              expect(endAngle(j.fixed, endA), closeTo(15, 1e-6));
              final end1 = j.fixed.corners.indexed
                  .where((n) => n.$1.isOdd == endA)
                  .map((n) => n.$2);
              final end2 = j.moving.corners.indexed
                  .where((n) => n.$1.isOdd == endB)
                  .map((n) => n.$2);
              for (final v in end1) {
                expect(end2.any((x) => x.distanceTo(v) < 1e-6), true);
              }
              expect(intersects(j.fixed, j.moving), false);
              final lengths = edgeLengths(j.fixed)..sort();
              expect(
                lengths.last - lengths.first,
                closeTo((bend ? 30 : 40) * math.tan(math.pi / 12), 1e-6),
              );
            }
          }
        }
      }
      expect(
        makeJoint(
          bar(1, 0, 0, 0, 500),
          bar(2, 0, 0, 0, 500),
          firstEnd: true,
          secondEnd: false,
          inside: 30,
          bendThroughWidth: true,
          flip: false,
        ).saw,
        75,
      );
    },
  );
  test('An in-place miter uses the actual angle and keeps both far ends', () {
    final a = bar(1, 0, 0, 0, 380);
    final laidOut = makeJoint(
      a,
      bar(2, 0, 0, 0, 290),
      firstEnd: true,
      secondEnd: false,
      inside: 120,
      bendThroughWidth: true,
      flip: true,
    );
    final first = a.copy(size: Vector3(430, 30, 40));
    final second = laidOut.moving.copy(
      origin: laidOut.moving.origin - laidOut.moving.along * 50,
      size: Vector3(340, 30, 40),
      startCut: (y: 0, z: 0),
    );
    final cuts = endJointOption(first, second)!;
    expect(cuts.map((cut) => cut.end), [true, false]);
    for (final cut in cuts) {
      near(cut.part.along, cut.stock.along);
      near(cut.part.across, cut.stock.across);
      expect(endAngle(cut.part, cut.end), closeTo(30, 1e-6));
      for (final i in faceCorners[cut.end ? 0 : 1]) {
        near(cut.part.corner(i), cut.stock.corner(i));
      }
      expect(jointOffcutDepth(cut), greaterThan(0));
    }
    expect(facesMeet(cuts.first.part, 1, cuts.last.part, 0), isTrue);
    expect(intersects(cuts.first.part, cuts.last.part), isFalse);
    expect(endJointOption(laidOut.fixed, laidOut.moving), isNull);
    expect(endJointOption(a, second), isNull);
  });

  test('The inside and outside edges meet across different widths', () {
    final a = bar(1, 0, 0, 0, 220);
    final b = Beam(
      2,
      'Опора',
      Vector3(200, -10, 0),
      Vector3(210, 50, 40),
      axis(1),
      -axis(0),
    );
    final cuts = endJointOption(a, b)!;
    final first = cuts.first.part, second = cuts.last.part;
    expect(facesMeet(first, 1, second, 0), isTrue);
    expect(endAngle(first, true) + endAngle(second, false), closeTo(90, 1e-6));
    expect(endAngle(first, true), isNot(closeTo(45, 1e-6)));
    near(first.corner(1), Vector3(200, 0, 0));
    near(first.corner(3), Vector3(150, 30, 0));
    expect(intersects(first, second), isFalse);
  });

  test('A crossing support creates a compound cut on just the nearby end', () {
    final a = bar(1, -220, 0, 0, 360);
    final normal = Vector3(-1, 1, 1).normalized();
    final along = Vector3(1, 1, 0).normalized();
    final across = -normal;
    final b = Beam(
      2,
      'Опора',
      Vector3(0, 15, 20) - along * 230 - along.cross(across) * 50,
      Vector3(600, 36, 100),
      along,
      across,
    );
    final option = faceJointOptions(b, a).first;
    expect(option.support, same(b));
    expect(option.face, 2);
    final cut = option.cut;
    expect(cut.stock, same(a));
    expect(cut.end, isTrue);
    expect(cut.part.endCut.y.abs(), greaterThan(1));
    expect(cut.part.endCut.z.abs(), greaterThan(1));
    expect(facesMeet(cut.part, 1, b, 2), isTrue);
    expect(intersects(cut.part, b), isFalse);
    near(cut.part.origin, a.origin);
    near(cut.part.along, a.along);
    expect(
      () => trimJointToFace(a.copy(locks: 1), b, 2),
      throwsFormatException,
    );
  });

  test(
    'Groups, dependent dimensions, cuts and units survive a project round trip',
    () {
      final j = makeJoint(
        bar(1, 0, 0, 0, 500),
        bar(2, 350, 0, 0, 310),
        firstEnd: true,
        secondEnd: false,
        inside: 90,
        bendThroughWidth: true,
        flip: false,
      );
      final a = j.fixed.copy(group: 2, locks: 6), b = j.moving.copy(group: 2);
      final d = Dimension(Anchor(a.corner(2), 1, 2), Anchor(b.corner(7), 2, 7));
      final p = Project(
        'Стеллаж',
        [a, b],
        [d],
        LengthUnit.inch,
      ).copy(groupNames: {2: 'Каркас'});
      final copy = Project.decode(p.encode());
      expect(copy.encode(), p.encode());
      expect(copy.assembly(1), {1, 2});
      expect(copy.groupNames, {2: 'Каркас'});
      expect(copy.dimensions.single.length(copy), closeTo(d.length(p), 1e-7));
      expect(copy.remove({1}).dimensions, isEmpty);
      expect(copy.remove({1}).beams.single.group, null);
      expect(copy.remove({1}).groupNames, isEmpty);
      final editor = Editor(copy)..select(1);
      editor.duplicate();
      expect(editor.project.beams, hasLength(4));
      expect(editor.project.groupNames, {2: 'Каркас', 3: 'Каркас'});
      editor.undo();
      expect(editor.project.beams, hasLength(2));
      editor.redo();
      expect(editor.project.beams, hasLength(4));
    },
  );

  test(
    'Ungroup restores one level of assemblies at a time after reopening',
    () {
      final project = Project('Стеллаж', [
        bar(1, 0, 0, 0, 500).copy(group: 1),
        bar(2, 0, 40, 0, 500).copy(group: 1, hidden: true),
        bar(3, 0, 80, 0, 500).copy(group: 2),
        bar(4, 0, 120, 0, 500).copy(group: 2),
        bar(5, 0, 160, 0, 500),
      ]).copy(groupNames: {1: 'Каркас', 2: 'Полки'});
      final editor = Editor(project)
        ..select(1)
        ..select(3, multi: true)
        ..group();
      final middle = editor.selectedGroup!;
      editor
        ..commit(editor.project.withGroupName(middle, 'Секция'))
        ..select(5, multi: true)
        ..group();
      final saved = Project.decode(editor.project.encode());
      expect(saved.assembly(1), {1, 2, 3, 4, 5});
      expect(saved.byId[2]!.hidden, isTrue);
      expect(saved.remove({1}).groupNames, {2: 'Полки', middle: 'Секция'});

      final reopened = Editor(saved)
        ..select(5, individual: true)
        ..ungroup();
      expect(reopened.selection, {1, 3, 4, 5});
      expect(reopened.individualSelection, isFalse);
      expect(reopened.project.assembly(5), {5});
      expect(reopened.project.assembly(1), {1, 2, 3, 4});
      expect(reopened.project.groupNames[middle], 'Секция');
      final firstSplit = reopened.project;
      reopened.undo();
      expect(reopened.project, same(saved));
      reopened.redo();
      expect(reopened.project, same(firstSplit));

      reopened.ungroup();
      expect(reopened.project.assembly(1), {1, 2});
      expect(reopened.project.assembly(3), {3, 4});
      expect(reopened.project.groupNames, project.groupNames);
      reopened.ungroup();
      expect(
        reopened.project.encode(),
        project.edit({1, 2, 3, 4}, (b) => b.copy(ungroup: true)).encode(),
      );
      expect(reopened.canUngroup, isFalse);
    },
  );

  test('Arithmetic, project units and saved length and angle increments', () {
    expect(calculate('4*10+12'), 52);
    expect(calculate(' (12,5 + 3.5) / 2 '), 8);
    expect(calculate('2*-(-4+1)'), 6);
    for (final (formula, result) in [
      ('(5+2)*2', 14),
      ('5+2*2', 9),
      ('5+2 *2', 14),
      ('5 + 2 * 2', 9),
      ('5+ 2*2', 9),
      ('3+2 * 7-4', 15),
      ('1e-2 * (8 - 2) / 3', .02),
      ('8/4/2', 1),
      ('-3−2 × -2', 10),
    ]) {
      expect(calculate(formula), result, reason: formula);
    }
    for (final input in ['1/0', '2(3)', '9+', '1+alert(1)', '(((((']) {
      expect(calculate(input), isNull);
    }
    expect(LengthUnit.inch.format(12.7), '0.5');
    for (final (inches, label) in [
      (1.0, '1″'),
      (1 / 16, '1/16″'),
      (.1, '1/10″'),
      (3 / 8, '3/8″'),
      (1 / 3, '1/3″'),
      (1.25, '5/4″'),
    ]) {
      final inchStep = EditStep(values: {LengthUnit.inch: inches});
      expect(EditStep.decode(inchStep.encode()).label(LengthUnit.inch), label);
    }
    expect(LengthUnit.centimeter.format(1200), '120');
    final steps = EditStep().change(LengthUnit.centimeter, .25);
    expect(
      EditStep.decode('{"enabled":false,"values":{}}').anglePrecision.increment,
      .1,
    );
    for (final precision in AnglePrecision.values) {
      final updated = steps
          .withAnglePrecision(precision)
          .change(LengthUnit.inch, .25);
      expect(EditStep.decode(updated.encode()).anglePrecision, precision);
    }
    expect(steps.round(123.53, LengthUnit.millimeter), 124);
    expect(steps.round(123.53, LengthUnit.centimeter), 122.5);
    final legacy = EditStep.decode(
      '{"enabled":false,"values":{"millimeter":0.5,"centimeter":0.25}}',
    );
    expect(legacy.round(123.53, LengthUnit.millimeter), 123.5);
    expect(legacy.value(LengthUnit.centimeter), .25);
    for (final unit in LengthUnit.values) {
      for (final (resolution, expected) in [
        (1.0, 732.0),
        (.1, 732.0),
        (.01, 732.02),
      ]) {
        final step = EditStep().change(unit, resolution);
        final input = EditStep.decode(step.encode()).input(unit);
        final rounded = closeTo(expected * unit.factor, 1e-9);
        expect(input.parse('732 + 0,023'), rounded);
        expect(input.round(732.023 * unit.factor), rounded);
        expect(input.parse('1/0'), isNull);
      }
      final fine = EditStep().change(unit, .01).input(unit);
      expect(fine.parse('-1,005'), closeTo(-1.01 * unit.factor, 1e-9));
      expect(fine.format(732.023 * unit.factor), '732.02');
    }
  });
  test(
    'Apron sits flush, centred or at an exact reveal relative to a bench post',
    () {
      final p = Project.bench(),
          rail = p.byId[9]!,
          post = adjacentSupport(p, rail)!;
      expect(post.id, 5);
      final placement = StockPlacement(rail, post, false);
      expect(placement.placed(StockAlignment.front, 0).origin.y, 25);
      expect(placement.placed(StockAlignment.middle, 0).origin.y, 40);
      expect(placement.placed(StockAlignment.back, 0).origin.y, 55);
      expect(placement.placed(StockAlignment.offset, 7.25).origin.y, 32.25);
      expect(
        placement.placed(StockAlignment.offset, 7.25).origin.x,
        rail.origin.x,
      );
    },
  );
  test(
    'Directional stop moves the whole selection to its nearest obstruction',
    () {
      final p = Project('', [
        bar(1, 0, 0, 0, 100),
        bar(2, 25, 40, 0, 100),
        bar(3, 150, 40, 0, 50),
        bar(4, 300, 0, 0, 50),
      ]);
      final c = travelToStop(p, {1, 2}, axis(0))!;
      expect(c.travel, 25);
      expect(c.obstacle, 3);
      final moved = p.move({1, 2}, axis(0) * c.travel);
      expect(travelToStop(moved, {1, 2}, axis(0))!.travel, 0);
      expect(travelToStop(moved, {1, 2}, -axis(0)), null);
      expect(travelToStop(moved, {1, 2}, axis(2)), null);
    },
  );
  test(
    'A dragged group slides along one rotated face and stops at the next',
    () {
      final parts = Project('', [
        bar(1, 0, 0, 0, 20, width: 10),
        bar(2, 20, 50, 0, 20, width: 10),
        bar(3, 70, 40, 0, 5, width: 120),
        bar(4, 0, 105, 0, 70, width: 5),
      ]);
      final rotated = parts.rotate(parts.byId.keys.toSet(), axis(1), 30);
      Vector3 rotate(Vector3 v) => turn(v, axis(1), math.pi / 6);
      final motion = MoveContacts(rotated, {1, 2});
      final delta = motion.limitDrag(
        Vector3.zero(),
        rotate(Vector3(130, 100, 0)),
        planeNormal: rotate(axis(2)),
      );
      near(delta, rotate(Vector3(30, 45, 0)));
      expect(rotated.move({1, 2}, delta).overlaps, isEmpty);
    },
  );

  test(
    'A group can pass around stock in its gap and slide across a support',
    () {
      final project = Project('', [
        bar(1, 0, 0, 0, 10, width: 10),
        bar(2, 0, 40, 0, 10, width: 10),
        bar(3, 40, 15, 0, 10, width: 15),
        bar(4, 20, 0, -10, 100, width: 100, height: 10),
      ]);
      final target = Vector3(110, 0, 0);
      near(
        MoveContacts(project, {1, 2}).limitDrag(Vector3.zero(), target),
        target,
      );
    },
  );
  test('Contact ruler follows the nearest edges in a sloping work plane', () {
    final moving = bar(1, 0, 0, 0, 10, width: 20, height: 100);
    final project = Project('', [
      moving,
      bar(2, 40, -50, -100, 10, width: 115, height: 400),
      bar(3, -100, 110, -100, 250, width: 10, height: 400),
    ]);
    final plane = WorkPlane(
      '',
      Vector3.zero(),
      Vector3(1, 0, 1).normalized(),
      axis(1),
    );
    final camera = Camera()
      ..facePlane(plane)
      ..scale = 1;
    final snap = MoveSnap(project, {1}, plane);
    Vector3 drag(double x, double y) =>
        snap.constrain(Vector3(x, y, x), camera, planeNormal: plane.normal);
    void gap(Vector3 span) {
      final (from, to) = snap.contactGap!;
      near(to - from, span);
      expect((to - from).dot(plane.normal), closeTo(0, 1e-7));
    }

    near(drag(35, 0), Vector3(30, 0, 30));
    near(drag(26, 25), Vector3(30, 25, 30));
    gap(Vector3.zero());
    near(
      snap.offsetForLength(MoveDatum.inner, 12)!,
      Vector3(30, 25, 30) - plane.u * 12,
    );
    drag(10, 30);
    gap(Vector3(20, 0, 20));
    drag(10, 80);
    gap(Vector3(20, -15, 20));
    near(drag(10, 140), Vector3(10, 90, 10));
    gap(Vector3.zero());
    drag(10, 68);
    gap(Vector3(0, 22, 0));
  });

  test('Shelf clearance tracks facing surfaces through lateral shifts, edits, rotation and reload', () {
    final a = bar(1, 0, 0, 0, 800, width: 280, height: 18),
        b = bar(2, 120, 50, 310, 600, width: 170, height: 25);
    final d = shelfClearance(a, b)!;
    final p = Project('Полки', [a, b], [d]);
    expect(d.length(p), closeTo(292, 1e-7));
    final moved = p.move({2}, Vector3(100, 0, 30));
    expect(d.length(moved), closeTo(322, 1e-7));
    expect(d.withLength(moved, 250), same(d));
    final rotated = Project.decode(moved.rotate({1, 2}, axis(1), 31).encode());
    expect(rotated.dimensions.single.length(rotated), closeTo(322, 1e-6));
    final edited = d.copy(locked: false).withLength(moved, 250);
    expect(edited.b.beam, isNull);
    expect(edited.length(moved), closeTo(250, 1e-7));
    near(edited.a.resolve(moved), d.geometry(moved)!.from);
    final resized = moved.copy(dimensions: [edited]);
    final restored = Project.decode(resized.encode());
    expect(restored.dimensions.single.locked, isFalse);
    expect(restored.dimensions.single.length(restored), closeTo(250, 1e-7));
    expect(d.geometry(p.move({2}, Vector3(1000, 0, 0))), null);
  });
  test('Rotation dial only offers the active plane and both directions wrap to zero', () {
    final e = Editor(Project.bench())
      ..select(5)
      ..setTool(Tool.rotate);
    for (var i = 0; i < 3; i++) {
      e.chooseRotationAxis(i);
      final dial = RotationDial.project(
        e.camera,
        const Size(800, 600),
        e.single!.pointAt(Vector3.all(.5)),
        e.rotationBasis[i],
      );
      expect(dial.arrows.map((a) => a.sign), [-1, 1]);
      expect(dial.hit(dial.arrows.first.label), -1);
      expect(dial.hit(dial.arrows.last.label), 1);
      expect(
        (dial.arrows.first.label - dial.arrows.last.label).distance,
        greaterThan(170),
      );
    }
    e.setAngle(-90);
    expect(e.angle, 270);
    e.setAngle(e.angle + 90);
    expect(e.angle, 0);
    e.setAngle(90);
    e.setAngle(e.angle - 90);
    expect(e.angle, 0);
  });
}
