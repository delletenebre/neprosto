import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'model.dart';
import 'scene.dart';

class StockSketch {
  static const defaultWidth = 30.0, defaultThickness = 40.0;
  final WorkPlane plane;
  final Beam? reference;
  StockSketch(this.plane, this.reference);

  Anchor? axisEnd(
    Camera camera,
    Size size,
    Offset cursor,
    Anchor? hit,
    Beam? target,
  ) {
    final start = plane.origin;
    final axes = [plane.u, plane.v, plane.normal];
    if (hit != null) {
      final delta = hit.point - start;
      final direction = axes.reduce(
        (a, b) => delta.dot(a).abs() >= delta.dot(b).abs() ? a : b,
      );
      final travel = delta.dot(direction);
      final point = start + direction * travel;
      if (point.distanceToSquared(hit.point) < 1e-10) return hit;
      if (target != null && target.id != reference?.id) {
        final contact = _axisContact(target, start, direction * travel.sign);
        if (contact != null) return contact;
      }
      return Anchor(point);
    }

    // A screen drag can follow the depth axis even when the starting face
    // cannot supply a point on that axis.
    final origin = camera.project(start, size), motion = cursor - origin;
    final eye = camera.towardEye(start).normalized();
    var bestDistance = double.infinity;
    Vector3? end;
    for (final direction in axes) {
      final side = eye.cross(direction);
      if (side.length2 < .0001) continue;
      final line = camera.project(start + direction, size) - origin;
      final along =
          line *
          (motion.dx * line.dx + motion.dy * line.dy) /
          line.distanceSquared;
      final distance = (motion - along).distanceSquared;
      if (distance >= bestDistance) continue;
      final point = camera.onPlane(
        origin + along,
        size,
        WorkPlane('', start, direction, side.normalized()),
      );
      if (point == null) continue;
      bestDistance = distance;
      end = start + direction * (point - start).dot(direction);
    }
    return end == null ? null : Anchor(end);
  }

  // With Shift the cursor can indicate a post away from the construction
  // line. Stop where the line enters that post, including on its silhouette.
  Anchor? _axisContact(Beam target, Vector3 start, Vector3 direction) {
    Anchor? contact;
    var nearest = double.infinity;
    for (final strip in target.solidStrips()) {
      for (var face = 0; face < 6; face++) {
        final normal = strip.faceNormal(face), approach = direction.dot(normal);
        if (approach >= -1e-8) continue;
        final corner = strip.corner(faceCorners[face].first);
        final distance = (corner - start).dot(normal) / approach;
        if (distance < 0 || distance >= nearest) continue;
        final point = start + direction * distance,
            local = strip.localAt(point);
        if (local.storage.any((v) => v < -1e-8 || v > 1 + 1e-8)) continue;
        nearest = distance;
        contact = Anchor(
          point,
          target.id,
          0,
          target.localAt(point),
          'Грань',
          face,
        );
      }
    }
    return contact;
  }

  Anchor? raisedEnd(
    Camera camera,
    Size size,
    Offset cursor,
    Vector3 start,
    Anchor? hit, {
    required bool verticalOnly,
  }) {
    final z = axis(2), horizontal = camera.right;
    final vertical = WorkPlane('Вертикаль', start, horizontal, z);
    if (hit != null && hit.point.z >= start.z) {
      final delta = hit.point - start;
      final onPath = verticalOnly
          ? delta.x.abs() + delta.y.abs() < .001
          : delta.dot(vertical.normal).abs() < .001;
      if (onPath) return hit;
    }

    double across, rise;
    if (camera.up.z.abs() < .20) {
      // Height has no visible projection in plan view. Use upward pointer travel.
      final scale = camera.scale * camera.projectionFactor(start);
      final drag = (cursor - camera.project(start, size)) / scale;
      across = drag.dx;
      rise = -drag.dy;
    } else {
      final point = camera.onPlane(cursor, size, vertical);
      if (point == null) return null;
      final delta = point - start;
      across = delta.dot(horizontal);
      rise = delta.z;
    }
    return Anchor(
      start +
          horizontal * (verticalOnly ? 0.0 : across) +
          z * math.max(0.0, rise),
    );
  }

  Beam make(
    int id,
    Vector3 start,
    Vector3 end, {
    bool raised = false,
    bool fitSection = false,
  }) {
    final ref = reference;
    final name = Beam.defaultName(id);
    if (raised) {
      final widthAxis = ref?.across.clone() ?? axis(0);
      widthAxis.z = 0;
      if (widthAxis.length2 < 1e-8) widthAxis.setFrom(ref!.along);
      widthAxis.z = 0;
      return Beam.between(
        id,
        name,
        start,
        end,
        axis(2).cross(widthAxis).normalized(),
        ref?.size.y ?? defaultWidth,
        ref?.size.z ?? defaultThickness,
      );
    }
    if (ref == null) {
      return Beam.between(
        id,
        name,
        start,
        end,
        plane.normal,
        defaultWidth,
        defaultThickness,
      );
    }
    final sideDot = plane.normal.dot(ref.across);
    final upDot = plane.normal.dot(ref.up);
    final sideView = sideDot.abs() > upDot.abs();
    final dot = sideView ? sideDot : upDot;
    final normal = dot < 0 ? -plane.normal : plane.normal;
    final direction = (end - start).normalized();
    // Draw from the visible face while keeping the stock in its reference layer.
    final inPlane = (end - start).dot(normal).abs() < 1e-6;
    final depth = inPlane && dot.abs() > .99999
        ? (ref.origin - start).dot(normal)
        : 0.0;
    final Vector3 across;
    if (inPlane) {
      across = sideView ? normal : normal.cross(direction).normalized();
    } else if (direction.dot(ref.up).abs() <= direction.dot(ref.across).abs()) {
      across = ref.up.cross(direction).normalized();
    } else {
      across = (ref.across - direction * direction.dot(ref.across))
          .normalized();
    }
    var origin = start + normal * depth;
    if (fitSection || !inPlane) {
      // Keep both picks on the end faces. Fit the section inside the support
      // when starting on its rim, and centre it when picking the middle.
      origin = start.clone();
      final corners = ref.corners;
      for (final (axis, width) in [
        (across, ref.size.y),
        (direction.cross(across), ref.size.z),
      ]) {
        final offsets = corners.map((p) => (p - start).dot(axis));
        final low = offsets.reduce(math.min),
            high = offsets.reduce(math.max) - width;
        origin.addScaled(
          axis,
          (-width / 2).clamp(math.min(low, high), math.max(low, high)),
        );
      }
    }
    return Beam(
      id,
      name,
      origin,
      Vector3(start.distanceTo(end), ref.size.y, ref.size.z),
      direction,
      across,
    );
  }
}
