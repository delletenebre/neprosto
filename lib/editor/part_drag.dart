import 'dart:ui';

import 'model.dart';
import 'scene.dart';

/// Pick a plane once, so passing over another part cannot change drag depth.
class PartDrag {
  PartDrag._(this.plane, this.guide);
  final WorkPlane plane;
  Vector3? guide;

  static WorkPlane grabPlane({
    required Camera camera,
    required Vector3 grab,
    required WorkPlane? fixedPlane,
    required SceneFace? face,
  }) {
    if (fixedPlane != null) return fixedPlane.through(grab);
    final eye = camera.towardEye(grab).normalized();
    double facing(WorkPlane p) => p.normal.dot(eye).abs();
    final picked = face?.plane;
    if (picked != null && facing(picked) >= .45) return picked.through(grab);
    return [
      WorkPlane.xy(),
      WorkPlane.xz(),
      WorkPlane.yz(),
    ].reduce((a, b) => facing(a) >= facing(b) ? a : b).through(grab);
  }

  factory PartDrag.start({
    required Project project,
    required Set<int> moving,
    required Camera camera,
    required Vector3 grab,
    required Offset motion,
    required WorkPlane? fixedPlane,
    required SceneFace? face,
    required bool sticky,
  }) {
    var plane = grabPlane(
      camera: camera,
      grab: grab,
      fixedPlane: fixedPlane,
      face: face,
    );
    if (!sticky) return PartDrag._(plane, null);

    final eye = camera.towardEye(grab).normalized();
    final start = camera.project(grab, Size.zero);
    final target = start + motion;
    final contacts = _supportFaces(project, moving);
    var bestScore = double.negativeInfinity;
    Vector3? guide;
    for (final contact in contacts) {
      final corners = faceCorners[contact.face]
          .map(contact.part.corner)
          .toList();
      for (var i = 0; i < corners.length; i++) {
        final dir = (corners[(i + 1) % corners.length] - corners[i])
            .normalized();
        if (dir.dot(eye).abs() > .9 ||
            fixedPlane != null && dir.dot(plane.normal).abs() > 1e-6) {
          continue;
        }
        final edge = camera.project(grab + dir, Size.zero) - start;
        if (edge.distance < 1e-9) continue;
        final alignment =
            (motion.dx * edge.dx + motion.dy * edge.dy).abs() /
            (motion.distance * edge.distance);
        // Two edges can project to the same screen line. Prefer the one
        // following the gesture without running away into the depth of the view.
        final score = alignment - .06 * dir.dot(eye).abs();
        final nearEdge =
            alignment >= .95 || (motion.distance < 7 && alignment >= .85);
        if (nearEdge && score > bestScore + 1e-8) {
          bestScore = score;
          guide = dir;
        }
      }
    }
    if (fixedPlane == null) {
      // Prefer sliding on a real contact face when it can follow the pointer
      // without amplifying its movement into depth.
      if (guide != null && guide.dot(plane.normal).abs() > 1e-6) {
        plane = WorkPlane('', grab, guide, eye.cross(guide).normalized());
      }
      double travel(WorkPlane p) =>
          camera.onPlane(target, Size.zero, p)?.distanceTo(grab) ??
          double.infinity;
      var best = travel(plane) * 1.2;
      for (final contact in contacts) {
        final normal = contact.normal;
        if (normal.dot(eye).abs() < .45 ||
            guide != null && guide.dot(normal).abs() > 1e-6) {
          continue;
        }
        final u =
            (contact.part.corner(faceCorners[contact.face][1]) -
                    contact.part.corner(faceCorners[contact.face][0]))
                .normalized();
        final support = WorkPlane('', grab, u, normal.cross(u));
        final distance = travel(support);
        if (distance < best) {
          best = distance;
          plane = support;
        }
      }
    }
    if (guide != null) {
      plane = WorkPlane(
        '',
        grab,
        guide,
        plane.normal.cross(guide).normalized(),
      );
    }
    return PartDrag._(plane, guide);
  }

  static List<PartContact> _supportFaces(Project project, Set<int> ids) {
    final contacts = <PartContact>[];
    final margin = Vector3.all(1e-6);
    final fixed = [
      for (final b in project.beams)
        if (!ids.contains(b.id)) (b, Bounds3.points(b.corners)),
    ];
    for (final id in ids) {
      final part = project.byId[id]!;
      final box = Bounds3.points(part.corners);
      final near = Bounds3(box.low - margin, box.high + margin);
      for (final (other, bounds) in fixed) {
        if (!near.overlapsVolume(bounds)) continue;
        contacts.addAll(
          connectionContacts([part, other]).where((c) => c.part == other),
        );
      }
    }
    return contacts;
  }

  /// A deliberate sideways pull releases the guide for the rest of the drag.
  Offset target(
    Camera camera,
    Size size,
    Offset motion, {
    required bool sticky,
  }) {
    final start = camera.project(plane.origin, size);
    final axis = guide;
    if (!sticky || axis == null) return start + motion;
    final edge = camera.project(plane.origin + axis, size) - start;
    final along =
        edge *
        ((edge.dx * motion.dx + edge.dy * motion.dy) / edge.distanceSquared);
    if ((motion - along).distance <= 10) return start + along;
    guide = null;
    return start + motion;
  }
}
