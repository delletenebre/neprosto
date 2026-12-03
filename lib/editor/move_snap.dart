import 'dart:math' as math;
import 'dart:ui' show Size;

import 'contact.dart';
import 'model.dart';
import 'scene.dart';
import 'step.dart';

typedef GuideSegment = (Vector3, Vector3);
typedef DragSnap = ({Vector3 delta, List<MoveGuide> guides});

const _capturePixels = 6.0, _releasePixels = 10.0;

class MoveGuide {
  final GuideSegment line;
  // A second segment marks the reference gap whose size was matched.
  final GuideSegment? reference;
  MoveGuide(this.line, [this.reference]);
  double? get gap => reference == null ? null : line.$1.distanceTo(line.$2);
}

class _Footprint {
  final Bounds3 box;
  final List<bool> sides;
  _Footprint(this.box, this.sides);
}

/// The six supporting points of a moving selection or of a single resizing end.
class WorkspaceSnap {
  final Vector3 room;
  final List<Vector3> _ends;
  final Set<int> _held = {};

  WorkspaceSnap(this.room, Iterable<Vector3> points)
    : _ends = List.filled(6, points.first) {
    for (final p in points) {
      for (var i = 0; i < 3; i++) {
        if (p[i] < _ends[2 * i][i]) _ends[2 * i] = p;
        if (p[i] > _ends[2 * i + 1][i]) _ends[2 * i + 1] = p;
      }
    }
  }

  void release() => _held.clear();

  double _offset(int wall) {
    final i = wall ~/ 2;
    return (wall.isOdd ? room[i] : 0.0) - _ends[wall][i];
  }

  double travelLimit(Vector3 direction) {
    var limit = double.infinity;
    for (var i = 0; i < 3; i++) {
      if (direction[i].abs() < 1e-8) continue;
      final wall = 2 * i + (direction[i] > 0 ? 1 : 0);
      limit = math.min(limit, _offset(wall) / direction[i]);
    }
    return math.max(0.0, limit);
  }

  DragSnap apply(
    Vector3 raw,
    Vector3 stepped,
    List<Vector3> directions,
    Camera camera,
  ) {
    final walls = <int>[];
    while (directions.isNotEmpty) {
      int? nearest;
      var bestScore = double.infinity;
      late Vector3 correction;
      for (var i = 0; i < 3; i++) {
        // Move only along the axes that remain free in this gesture.
        final normal = Vector3.zero();
        for (final dir in directions) {
          normal.addScaled(dir, dir[i]);
        }
        if (normal[i] < 1e-10) continue;
        final perUnit = normal / normal[i];
        for (final wall in [2 * i, 2 * i + 1]) {
          final from = _ends[wall] + raw;
          final screen = camera.project(from, Size.zero);
          final to = from + perUnit * (_offset(wall) - raw[i]);
          final pixels = (camera.project(to, Size.zero) - screen).distance;
          final held = _held.contains(wall);
          final score = pixels - (held ? .7 : 0);
          if (pixels > (held ? _releasePixels : _capturePixels) ||
              score >= bestScore ||
              (camera.project(from + normal.normalized(), Size.zero) - screen)
                      .distance <
                  .0001) {
            continue;
          }
          bestScore = score;
          nearest = wall;
          correction = perUnit;
        }
      }
      if (nearest == null) break;
      walls.add(nearest);
      final i = nearest ~/ 2, offset = _offset(nearest);
      stepped = stepped + correction * (offset - stepped[i]);
      if (directions.length == 1) break;
      raw = raw + correction * (offset - raw[i]);
      // After the first snap the remaining motion is along that wall.
      final tangent = directions[0].cross(directions[1]).cross(axis(i));
      directions = [tangent.normalized()];
    }
    _held
      ..clear()
      ..addAll(walls);
    return (
      delta: stepped,
      guides: [for (final wall in walls) _guide(wall, stepped, camera)],
    );
  }

  MoveGuide _guide(int wall, Vector3 delta, Camera camera) {
    final point = _ends[wall] + delta;
    var line = (point, point);
    var longest = 0.0;
    for (var i = 0; i < 3; i++) {
      if (i == wall ~/ 2) continue;
      final a = point.clone()..[i] = _ends[2 * i][i] + delta[i];
      final b = point.clone()..[i] = _ends[2 * i + 1][i] + delta[i];
      final visible = camera.clipLine(a, b);
      if (visible == null) continue;
      final length =
          (camera.project(visible.$2, Size.zero) -
                  camera.project(visible.$1, Size.zero))
              .distanceSquared;
      if (length > longest) {
        line = visible;
        longest = length;
      }
    }
    return MoveGuide(line);
  }
}

class _ContactHold {
  final int obstacle;
  final Vector3 origin, pointer, point, across, along;
  Vector3? direction;
  _ContactHold(
    this.obstacle,
    this.origin,
    this.pointer,
    this.point,
    this.across,
    this.along,
  );

  double pixels(Vector3 motion, Camera camera) =>
      (camera.project(point + motion, Size.zero) -
              camera.project(point, Size.zero))
          .distance;

  Vector3 track(Vector3 cursor, Camera camera, double? stepMm) {
    final motion = cursor - pointer;
    if (direction == null) {
      final out = motion.dot(across), sideways = motion.dot(along);
      // Pressure into the obstacle is not a movement away from the face.
      final axis = out > sideways.abs() ? across : along;
      if (pixels(axis * motion.dot(axis), camera) < 3) return origin;
      direction = axis;
    }
    final axis = direction!;
    final travel = motion.dot(axis);
    return origin +
        axis * (stepMm == null ? travel : roundToIncrement(travel, stepMm));
  }
}

/// All extents are measured in the working plane. Building the reference
/// footprints once per drag keeps pointer updates independent of mesh size.
class MoveSnap {
  final double? stepMm;
  final Bounds3? workspaceLimits;
  final WorkspaceSnap? _workspace;
  final MoveContacts _contacts;
  final Stopwatch _dwell;
  _ContactHold? _hold;
  bool get directionLocked =>
      _hold != null && _dwell.elapsed >= const Duration(milliseconds: 350);
  MoveGuide? get directionGuide {
    final hold = _hold;
    if (hold == null || hold.direction == null) return null;
    return MoveGuide((hold.point, hold.point + (_lastSnapped - hold.origin)));
  }

  Vector3 _lastSnapped = Vector3.zero();
  Vector3? _freePosition;
  Vector3? _previousPointer;
  bool _checkStartingContact = true;
  bool _alongGuide = false;
  GuideSegment? contactGap;
  MoveRulerReference? get rulerReference => _contacts.rulerReference;
  GuideSegment? get rulerGap => _contacts.rulerGapAt(_lastSnapped, _axes[2]);
  bool get onContact =>
      contactGap != null &&
      contactGap!.$1.distanceToSquared(contactGap!.$2) < 1e-10;
  bool _fitsWorkspace(Vector3 delta) =>
      workspaceLimits == null ||
      workspaceLimits!.clampTranslation(delta).distanceToSquared(delta) < 1e-14;

  Vector3 get _resumePosition {
    final free = _freePosition;
    return free != null && _fitsWorkspace(free) && !_contacts.overlapsAt(free)
        ? free
        : _lastSnapped;
  }

  bool canSnapTo(Vector3 target) =>
      _fitsWorkspace(target) && _contacts.canTravel(_resumePosition, target);

  MoveMeasurements? measure(MoveDatum datum) {
    final gap = rulerGap;
    return gap == null
        ? null
        : _contacts.measurements(_lastSnapped, _axes[2], gap, datum);
  }

  Vector3? offsetForLength(MoveDatum datum, double length) {
    final gap = rulerGap;
    if (gap == null) return null;
    return _contacts.exactOffset(
      _lastSnapped,
      _axes[2],
      gap,
      datum,
      length,
      track: _alongGuide ? _axes[0] : _hold?.direction,
      workspace: workspaceLimits,
    );
  }

  final List<Vector3> _axes;
  late final _Footprint _moving;
  final Map<int, _Footprint> _fixed = {};
  final List<double?> _held = [null, null];
  int? _openingAxis;

  MoveSnap(
    Project project,
    Set<int> ids,
    WorkPlane plane, {
    this.stepMm,
    Stopwatch? clock,
    Vector3? guide,
    MoveRulerReference? reference,
  }) : _dwell = clock ?? Stopwatch(),
       workspaceLimits = project.moveLimits(ids),
       _workspace = project.workspaceSize == null
           ? null
           : WorkspaceSnap(
               project.workspaceSize!,
               ids.expand((id) => project.byId[id]!.corners),
             ),
       _contacts = MoveContacts(project, ids),
       _axes = guide == null
           ? _basis(project.byId[ids.first]!, plane)
           : [guide, plane.normal.cross(guide), plane.normal] {
    _moving = _footprint(project.beams.where((b) => ids.contains(b.id)));
    for (final b in project.beams) {
      if (!ids.contains(b.id)) _fixed[b.id] = _footprint([b]);
    }
    if (reference != null) _contacts.restoreRuler(reference);
    if (guide != null) _contacts.findGuideReference(_lastSnapped, guide);
  }

  static List<Vector3> _basis(Beam part, WorkPlane plane) {
    final n = plane.normal;
    final u =
        [
          part.along,
          part.across,
          part.up,
        ].where((dir) => dir.dot(n).abs() < 1e-6).firstOrNull ??
        plane.u;
    return [u, n.cross(u), n];
  }

  Vector3 _local(Vector3 p) =>
      Vector3(p.dot(_axes[0]), p.dot(_axes[1]), p.dot(_axes[2]));
  Vector3 _world(Vector3 p) => _axes[0] * p.x + _axes[1] * p.y + _axes[2] * p.z;

  _Footprint _footprint(Iterable<Beam> parts) {
    final corners = [
      for (final part in parts) part.corners.map(_local).toList(),
    ];
    final box = Bounds3.points(corners.expand((c) => c));
    final sides = <bool>[];
    for (var i = 0; i < 2; i++) {
      for (final edge in [box.low[i], box.high[i]]) {
        sides.add(
          corners.any(
            (c) => faceCorners.any(
              (face) => face.every((k) => (c[k][i] - edge).abs() < 1e-5),
            ),
          ),
        );
      }
    }
    return _Footprint(box, sides);
  }

  void release() {
    _openingAxis = null;
    _held.fillRange(0, 2, null);
    _workspace?.release();
  }

  void moveFreely(Vector3 delta) {
    release();
    _alongGuide = false;
    _hold = null;
    _dwell.stop();
    _freePosition = delta;
    _previousPointer = delta;
    _contacts.forgetContact();
    contactGap = null;
    _checkStartingContact = true;
  }

  void _updateHold(Vector3 pointer, Camera camera) {
    final gap = contactGap, obstacle = _contacts.obstacle, normal = _axes[2];
    final outward = gap != null && onContact
        ? -_contacts.towardReference(_lastSnapped, normal, gap)
        : null;
    if (gap == null ||
        obstacle == null ||
        outward == null ||
        outward.length2 < .5) {
      _hold = null;
      _dwell.stop();
      return;
    }
    final hold = _hold;
    if (hold != null &&
        hold.obstacle == obstacle &&
        hold.across.dot(outward) > .99999 &&
        hold.pixels(_lastSnapped - hold.origin, camera) < 3 &&
        hold.pixels(pointer - hold.pointer, camera) < 3) {
      return;
    }
    _hold = _ContactHold(
      obstacle,
      _lastSnapped,
      pointer,
      gap.$1,
      outward,
      normal.cross(outward),
    );
    _dwell
      ..reset()
      ..start();
  }

  Vector3 _trackContact(Vector3 pointer, Camera camera) {
    final target = _hold!.track(pointer, camera, stepMm);
    final motion = target - _lastSnapped;
    // Intersect the straight path with the workspace, even on an oblique axis.
    final room = workspaceLimits;
    var fraction = 1.0;
    if (room != null) {
      final clipped = room.clampTranslation(target);
      for (var i = 0; i < 3; i++) {
        if (clipped[i] != target[i] && motion[i].abs() > 1e-10) {
          fraction = math.min(
            fraction,
            (clipped[i] - _lastSnapped[i]) / motion[i],
          );
        }
      }
    }
    _lastSnapped = _contacts.limitDrag(
      _lastSnapped,
      _lastSnapped + motion * fraction,
    );
    contactGap = _contacts.gapAt(_lastSnapped, _axes[2]);
    return _lastSnapped;
  }

  Vector3 constrain(
    Vector3 delta,
    Camera camera, {
    Vector3? planeNormal,
    Vector3? pointerDelta,
    bool alongGuide = false,
  }) {
    final pointer = pointerDelta ?? delta;
    // Even if a magnet has already seated the part, a push into that face
    // selects it. Dragging away must not select the face on the other side.
    final pressure = pointer - _lastSnapped;
    if (delta.distanceToSquared(_lastSnapped) < 1e-12 &&
        pressure.length2 > 1e-10 &&
        pressure.dot(pointer - (_previousPointer ?? _lastSnapped)) > 1e-10) {
      _contacts.touchRuler(_lastSnapped, pressure.normalized());
    }
    _previousPointer = pointer;
    _alongGuide = alongGuide;
    if (!alongGuide && directionLocked) return _trackContact(pointer, camera);
    final room = workspaceLimits;
    if (_freePosition != null) {
      // Re-enter sticky mode where the free drag left the part if it fits.
      _lastSnapped = _resumePosition;
      _freePosition = null;
    }
    final normal = _axes[2];
    if (_checkStartingContact &&
        delta.distanceToSquared(_lastSnapped) > 1e-14) {
      _checkStartingContact = false;
      _contacts.findStartingContact(_lastSnapped, normal, delta - _lastSnapped);
      contactGap = _contacts.gapAt(_lastSnapped, normal);
    }
    if (alongGuide) {
      // A sloping obstacle or workspace wall stops a guided slide on its line.
      final dir = _axes[0];
      final travel = delta.dot(dir);
      final forward = travel >= 0 ? dir : -dir;
      final limit = _workspace?.travelLimit(forward) ?? double.infinity;
      final target = forward * math.min(travel.abs(), limit);
      _lastSnapped = _contacts.limitDrag(_lastSnapped, target);
      contactGap = _contacts.gapAt(_lastSnapped, normal);
      return _lastSnapped;
    }
    if (planeNormal != null && onContact) {
      // Retain a finite contact face against small sideways pointer drift.
      // Project its normal into the work plane, including for sloping stock.
      final face = _contacts.contactNormal!;
      final across = face - normal * face.dot(normal);
      if (across.normalize() > 1e-7) {
        final correction = across * (delta - _lastSnapped).dot(across);
        final at = contactGap!.$1 + delta - _lastSnapped;
        final pixels =
            (camera.project(at, Size.zero) -
                    camera.project(at - correction, Size.zero))
                .distance;
        if (pixels <= _releasePixels) {
          final slide = delta - correction;
          final gap = _contacts.gapAt(slide, normal);
          if (gap != null && gap.$1.distanceToSquared(gap.$2) < 1e-10) {
            delta = slide;
          }
        }
      }
    }
    final target =
        room?.clampTranslation(delta, planeNormal: planeNormal) ?? delta;
    // At the mouth of a close-fitting opening a diagonal sweep can catch the
    // near corner. Seat the part laterally first if that short path is clear.
    final opening = _openingAxis;
    if (opening != null && planeNormal != null) {
      final axis = _axes[opening];
      final across = (target - _lastSnapped).dot(axis);
      final aligned = _lastSnapped + axis * across;
      final p = _world(_moving.box.center) + _lastSnapped;
      final pixels =
          (camera.project(p + axis * across, Size.zero) -
                  camera.project(p, Size.zero))
              .distance;
      if (across.abs() > 1e-7 &&
          pixels <= _capturePixels &&
          (target.dot(axis) + _moving.box.low[opening] - _held[opening]!)
                  .abs() <
              1e-6 &&
          _fitsWorkspace(aligned) &&
          _contacts.canTravel(_lastSnapped, aligned)) {
        _lastSnapped = aligned;
      }
    }
    _lastSnapped = _contacts.limitDrag(
      _lastSnapped,
      target,
      planeNormal: planeNormal,
      workspace: room,
    );
    contactGap = _contacts.gapAt(_lastSnapped, normal);
    _updateHold(pointer, camera);
    return _lastSnapped;
  }

  DragSnap apply(
    Vector3 rawDelta,
    Vector3 steppedDelta,
    Camera camera, {
    bool alongGuide = false,
  }) {
    _openingAxis = null;
    if (directionLocked) return (delta: steppedDelta, guides: const []);
    final raw = _local(rawDelta), result = _local(steppedDelta);
    final guides = <MoveGuide>[];
    final axisCount = alongGuide ? 1 : 2;
    if (alongGuide) result.y = 0;
    final center = _world(_moving.box.center) + rawDelta;
    final screen = camera.project(center, Size.zero);
    final step = stepMm;
    final gap = step == null ? null : rulerGap;
    final toward = gap == null
        ? null
        : _contacts.rulerDirection(_lastSnapped, _axes[2], gap);
    for (var i = 0; i < axisCount; i++) {
      final dir = _axes[i];
      // Put zero on the face we are measuring from. This also works when an
      // imported part or a new contact starts between editing increments.
      final zero = gap != null && toward!.dot(dir).abs() > 1 - 1e-7
          ? (_lastSnapped + (gap.$2 - gap.$1)).dot(dir)
          : null;
      if (zero != null) {
        result[i] = zero + roundToIncrement(raw[i] - zero, step!);
      }
      final scale = (camera.project(center + dir, Size.zero) - screen).distance;
      if (scale < .0001) continue;
      final other = 1 - i, stock = _moving.box;
      final lo = stock.low + raw, hi = stock.high + raw;
      final width = hi[i] - lo[i];
      var score = double.infinity;
      double? chosen;
      var fitsOpening = false;
      MoveGuide? guide;
      void offer(
        double low,
        MoveGuide Function() makeGuide, {
        bool gap = false,
        bool opening = false,
        bool contact = false,
      }) {
        final pixels = (low - lo[i]).abs() * scale;
        final held = _held[i] != null && (_held[i]! - low).abs() < 1e-6;
        if (pixels > (held ? _releasePixels : _capturePixels)) return;
        if (zero != null && !contact && !opening) {
          final distance = low - stock.low[i] - zero;
          if ((distance - roundToIncrement(distance, step!)).abs() > 1e-7) {
            return;
          }
        }
        final rank = pixels - (held ? .7 : 0) - (gap ? .08 : 0);
        if (fitsOpening && !opening ||
            fitsOpening == opening && rank >= score) {
          return;
        }
        score = rank;
        chosen = low;
        fitsOpening = opening;
        guide = makeGuide();
      }

      Vector3 point(double edge, double across, double depth) {
        final p = Vector3.zero()
          ..[i] = edge
          ..[other] = across
          ..z = depth;
        return _world(p);
      }

      final left = <_Footprint>[], right = <_Footprint>[];
      for (final entry in _fixed.entries) {
        final ref = entry.value;
        final b = ref.box;
        final near = math.max(lo[other], b.low[other]);
        final far = math.min(hi[other], b.high[other]);
        final depth = math.min(hi.z, b.high.z);
        final thickness = depth - math.max(lo.z, b.low.z);
        // The last touched part remains an alignment reference across the gap.
        if (thickness < -1e-5 ||
            (entry.key != _contacts.obstacle &&
                near - far > 100 / camera.scale)) {
          continue;
        }
        for (var s = 0; s < 2; s++) {
          if (!_moving.sides[i * 2 + s]) continue;
          for (var r = 0; r < 2; r++) {
            if (!ref.sides[i * 2 + r]) continue;
            final edge = r == 0 ? b.low[i] : b.high[i];
            offer(
              edge - s * width,
              () => MoveGuide((
                point(edge, math.min(lo[other], b.low[other]), depth),
                point(edge, math.max(hi[other], b.high[other]), depth),
              )),
              contact: r != s && far - near > 1e-5 && thickness > 1e-5,
            );
          }
        }
        // A bearer touching the underside of several slats is outside their row.
        if (far - near < 1e-5 || thickness < 1e-5) continue;
        if (b.center[i] < (lo[i] + hi[i]) / 2) {
          left.add(ref);
        } else {
          right.add(ref);
        }
      }
      left.sort((a, b) => b.box.high[i].compareTo(a.box.high[i]));
      right.sort((a, b) => a.box.low[i].compareTo(b.box.low[i]));
      final leftEdge = left.firstOrNull?.box.high[i] ?? double.negativeInfinity;
      final rightEdge = right.firstOrNull?.box.low[i] ?? double.infinity;

      void spacing(
        _Footprint a,
        _Footprint b,
        double low,
        double newStart,
        double refStart,
        double gap, {
        bool between = false,
      }) {
        if ((between ? gap < -1e-7 : gap <= 1e-5) ||
            low < leftEdge - 1e-5 ||
            low + width > rightEdge + 1e-5) {
          return;
        }
        final near = math.max(
          lo[other],
          math.max(a.box.low[other], b.box.low[other]),
        );
        final far = math.min(
          hi[other],
          math.min(a.box.high[other], b.box.high[other]),
        );
        final depth = math.min(hi.z, math.min(a.box.high.z, b.box.high.z));
        if (near >= far ||
            depth <= math.max(lo.z, math.max(a.box.low.z, b.box.low.z))) {
          return;
        }
        GuideSegment segment(double start) => (
          point(start, (near + far) / 2, depth),
          point(start + gap, (near + far) / 2, depth),
        );
        offer(
          low,
          () => gap <= 1e-5
              ? MoveGuide((point(low, near, depth), point(low, far, depth)))
              : MoveGuide(segment(newStart), segment(refStart)),
          gap: gap > 1e-5,
          opening: between && gap * 2 * scale <= _capturePixels,
        );
      }

      if (_moving.sides[2 * i] && _moving.sides[2 * i + 1]) {
        if (left.isNotEmpty &&
            right.isNotEmpty &&
            left.first.sides[2 * i + 1] &&
            right.first.sides[2 * i]) {
          final gap = (rightEdge - leftEdge - width) / 2;
          spacing(
            left.first,
            right.first,
            leftEdge + gap,
            leftEdge,
            rightEdge - gap,
            gap,
            between: true,
          );
        }
        if (left.length >= 2 &&
            left[1].sides[2 * i + 1] &&
            left.first.sides[2 * i] &&
            left.first.sides[2 * i + 1]) {
          final start = left[1].box.high[i],
              gap = left.first.box.low[i] - start;
          spacing(left[1], left.first, leftEdge + gap, leftEdge, start, gap);
        }
        if (right.length >= 2 &&
            right[1].sides[2 * i] &&
            right.first.sides[2 * i] &&
            right.first.sides[2 * i + 1]) {
          final start = right.first.box.high[i],
              gap = right[1].box.low[i] - start;
          spacing(
            right.first,
            right[1],
            rightEdge - gap - width,
            rightEdge - gap,
            start,
            gap,
          );
        }
      }
      _held[i] = chosen;
      if (fitsOpening) _openingAxis = i;
      if (chosen != null) {
        result[i] = chosen! - stock.low[i];
        guides.add(guide!);
      }
    }
    final delta = _world(result);
    for (var i = 0; i < 2; i++) {
      if (_held[i] != null) raw[i] = result[i];
    }
    final wall = _workspace?.apply(_world(raw), delta, [
      for (var i = 0; i < axisCount; i++)
        if (_held[i] == null) _axes[i],
    ], camera);
    if (wall == null || wall.guides.isEmpty) {
      return (delta: delta, guides: guides);
    }
    return (delta: wall.delta, guides: [...guides, ...wall.guides]);
  }
}
