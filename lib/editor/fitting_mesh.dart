part of 'connection_inspection.dart';

// Turn profiles around the fastener axis in model millimetres. Composite the
// complete mesh once so thread flanks and mating halves do not stack opacity.
typedef _Ring = ({double at, double radius});
typedef _Vertex = ({Offset at, double depth, Color color});
typedef _Triangle = (_Vertex, _Vertex, _Vertex);

class _FittingMesh {
  _FittingMesh(
    this.scene,
    this.fitting,
    Project assembled, {
    this.translation,
  }) {
    final owners = fitting.drills;
    if (!owners.keys.every(scene.project.byId.containsKey)) return;
    Vector3 world(Beam b, Vector3 p) =>
        b.origin + b.along * p.x + b.across * p.y + b.up * p.z;
    final firstId = owners.keys.first;
    final first = owners[firstId]!.first;
    final wood = fitting.kind == EdgeHoleKind.dowel;
    final screw =
        fitting.kind == EdgeHoleKind.confirmat ||
        fitting.kind == EdgeHoleKind.woodScrew;
    if (wood || screw) {
      var id = firstId, drill = first;
      if (screw) {
        for (final entry in owners.entries) {
          for (final d in entry.value) {
            if (d.through) {
              id = entry.key;
              drill = d;
            }
          }
        }
      }
      final old = assembled.byId[id]!, current = scene.project.byId[id]!;
      var outer = drill.stop, inner = drill.entry;
      if (drill.through &&
          world(old, outer).distanceToSquared(fitting.position) <
              world(old, inner).distanceToSquared(fitting.position)) {
        outer = drill.entry;
        inner = drill.stop;
      }
      final start = world(current, outer),
          dir = (world(current, inner) - start).normalized();
      final length = owners.values
          .expand((v) => v)
          .fold(0.0, (n, d) => n + d.depth);
      final r = drill.diameter / 2;
      if (wood) {
        final inset = math.min(1.0, length * .08);
        final end = length - inset;
        final bevel = math.min(r * .28, length * .1);
        turn(
          start,
          dir,
          [
            (at: inset, radius: r * .76),
            (at: inset + bevel, radius: r),
            (at: end - bevel, radius: r),
            (at: end, radius: r * .76),
          ],
          _timber,
          fluted: true,
        );
      } else {
        screwBody(
          start,
          dir,
          length,
          r,
          drill.through ? drill.depth : length * .30,
          confirmat: fitting.kind == EdgeHoleKind.confirmat,
        );
      }
    } else if (fitting.isCam) {
      final id = fitting.camPart!;
      final part = scene.project.byId[id]!;
      final housing = owners[id]!.first, shaft = owners[id]!.last;
      final top = world(part, housing.entry),
          down = (world(part, housing.stop) - top).normalized();
      final r = housing.diameter / 2, h = housing.depth;
      turn(
        top,
        down,
        [
          (at: .15, radius: r * .93),
          (at: .6, radius: r),
          (at: h - .5, radius: r),
          (at: h, radius: r * .90),
        ],
        _zinc,
        drive: true,
      );
      final mate = owners.entries.where((e) => e.key != id).firstOrNull;
      final joint = world(part, shaft.entry), inside = world(part, shaft.stop);
      final dir = (inside - joint).normalized();
      final pinRadius = shaft.diameter * .33;
      final embedded = mate?.value.first.depth ?? 0;
      final shift = mate == null
          ? Vector3.zero()
          : scene.project.byId[mate.key]!.origin -
                assembled.byId[mate.key]!.origin -
                (part.origin - assembled.byId[id]!.origin);
      final length = embedded + shaft.depth;
      final anchor = joint + shift - dir * embedded;
      turn(anchor, dir, [
        (at: 0, radius: pinRadius * .62),
        (at: embedded * .15, radius: pinRadius),
        (at: embedded, radius: pinRadius),
        (at: embedded + .2, radius: pinRadius * .67),
        (at: length - pinRadius * 1.6, radius: pinRadius * .67),
        (at: length - pinRadius, radius: pinRadius * 1.25),
        (at: length, radius: pinRadius * 1.18),
      ], _steel);
    } else {
      for (final entry in owners.entries) {
        final part = scene.project.byId[entry.key]!;
        if (fitting.kind == EdgeHoleKind.pocket && entry.value.length >= 2) {
          final shoulder = world(part, entry.value.first.stop);
          final tip = world(part, entry.value.last.stop);
          final angle = (tip - shoulder).normalized();
          screwBody(
            shoulder,
            angle,
            tip.distanceTo(shoulder) + 12,
            entry.value.last.diameter * .63,
            5,
            confirmat: false,
          );
          continue;
        }
        for (final d in entry.value) {
          final p = world(part, d.entry), q = world(part, d.stop);
          turn(p, (q - p).normalized(), [
            (at: 0, radius: d.diameter * .48),
            (at: d.depth * .92, radius: d.diameter * .48),
            (at: d.depth, radius: d.diameter * .39),
          ], _zinc);
        }
      }
    }
  }

  static const _timber = Color(0xffbc884c),
      _zinc = Color(0xffa8b2b6),
      _steel = Color(0xff859198);
  final InstalledConnection fitting;
  final Scene scene;
  final Vector3? translation;
  final triangles = <_Triangle>[];
  Rect? bounds;
  Offset? labelAnchor;
  late final vertices = _vertices();
  static final _light = Vector3(-.35, -.52, .78).normalized();
  late final _eye = scene.camera.eye;
  late final _right = scene.camera.right;
  late final _up = scene.camera.up;
  late final _center = scene.size.center(Offset.zero) + scene.camera.pan;

  void screwBody(
    Vector3 head,
    Vector3 dir,
    double length,
    double radius,
    double smooth, {
    required bool confirmat,
  }) {
    if (length <= 0) return;
    final r = radius, headR = r * (confirmat ? 1.42 : 1.72);
    final neck = math.min(length * .13, r * .9);
    final threadStart = smooth
        .clamp(neck, math.max(neck, length * .70))
        .toDouble();
    final tip = math.min(r * 1.5, length * .12);
    final rings = <_Ring>[
      (at: 0, radius: headR * .94),
      (at: neck * .18, radius: headR),
      (at: neck, radius: r * .88),
      (at: threadStart, radius: r * .88),
    ];
    final pixels = scene.camera.scale * scene.camera.projectionFactor(head);
    final count = ((length - threadStart - tip) / math.max(r * .82, 2 / pixels))
        .round()
        .clamp(1, 40);
    final pitch = (length - threadStart - tip) / count;
    for (var i = 0; i < count; i++) {
      final t = threadStart + i * pitch;
      rings.addAll([
        (at: t + pitch * .07, radius: r * .70),
        (at: t + pitch * .48, radius: r),
        (at: t + pitch * .60, radius: r * .98),
      ]);
    }
    rings.addAll([
      (at: length - tip, radius: r * .74),
      (at: length, radius: r * (confirmat ? .22 : .035)),
    ]);
    turn(
      head,
      dir,
      rings,
      _steel,
      drive: true,
      threadStart: threadStart,
      pitch: pitch,
    );
  }

  void turn(
    Vector3 origin,
    Vector3 dir,
    List<_Ring> profile,
    Color material, {
    bool drive = false,
    bool fluted = false,
    double? threadStart,
    double pitch = 0,
  }) {
    if (dir.length2 < .99 || profile.length < 2) return;
    if (translation case final shift?) origin = origin + shift;
    final u = dir.cross(dir.z.abs() < .85 ? axis(2) : axis(1)).normalized(),
        v = dir.cross(u).normalized();
    final projectedRadius =
        profile.first.radius *
        scene.camera.scale *
        scene.camera.projectionFactor(origin);
    final n = projectedRadius < 3 ? (fluted ? 16 : 10) : (fluted ? 32 : 24);
    final radial = [
      for (var i = 0; i <= n; i++)
        u * math.cos(i * 2 * math.pi / n) + v * math.sin(i * 2 * math.pi / n),
    ];
    _Vertex vertex(Vector3 p, Vector3 normal, Color base) {
      final sun = normal.dot(_light);
      final delta = p - scene.camera.target;
      final depth = delta.dot(_eye);
      final reflected = normal.dot(
        scene.camera.perspective
            ? (_eye - delta / scene.camera.eyeDistance).normalized()
            : _eye,
      );
      final intensity =
          (.74 + sun * .33 + (fluted ? 0 : .14 * math.pow(reflected.abs(), 8)))
              .clamp(.38, 1.18);
      final scale =
          scene.camera.scale *
          (scene.camera.perspective ? scene.camera.projectionFactor(p) : 1);
      final at = _center + Offset(delta.dot(_right), -delta.dot(_up)) * scale;
      if (labelAnchor == null || at.dy < labelAnchor!.dy) labelAnchor = at;
      bounds = bounds?.expandToInclude(at & Size.zero) ?? at & Size.zero;
      return (
        at: at,
        depth: depth,
        color: Color.fromARGB(
          255,
          (base.r * 255 * intensity).round().clamp(0, 255),
          (base.g * 255 * intensity).round().clamp(0, 255),
          (base.b * 255 * intensity).round().clamp(0, 255),
        ),
      );
    }

    final points = [
      for (final (j, ring) in profile.indexed)
        [
          for (var i = 0; i <= n; i++)
            origin +
                dir *
                    (ring.at +
                        (threadStart != null &&
                                ring.at > threadStart &&
                                j < profile.length - 2
                            ? (i / n - .5) * pitch
                            : 0)) +
                radial[i] * (ring.radius * (fluted && i.isOdd ? .955 : 1)),
        ],
    ];
    void cap(int index, Vector3 normal) {
      final center = origin + dir * profile[index].at;
      if (normal.dot(scene.camera.towardEye(center)) <= 0) return;
      final c = vertex(center, normal, material);
      for (var i = 0; i < n; i++) {
        triangles.add((
          c,
          vertex(points[index][i], normal, material),
          vertex(points[index][i + 1], normal, material),
        ));
      }
      if (!drive || index != 0) return;
      final socket = center + normal * .035;
      final r = profile[0].radius;
      final ends = [
        for (var i = 0; i < 6; i++)
          socket +
              (u * math.cos(i * math.pi / 3) + v * math.sin(i * math.pi / 3)) *
                  r *
                  .45,
      ];
      if (fitting.isCam) {
        final half = u * r * .69, width = v * r * .105;
        ends
          ..clear()
          ..addAll([
            socket - half - width,
            socket + half - width,
            socket + half + width,
            socket - half + width,
          ]);
      }
      final dark = const Color(0xff3d4447);
      for (var i = 0; i < ends.length; i++) {
        triangles.add((
          vertex(socket, normal, dark),
          vertex(ends[i], normal, dark),
          vertex(ends[(i + 1) % ends.length], normal, dark),
        ));
      }
    }

    for (var j = 1; j < profile.length; j++) {
      final dz = profile[j].at - profile[j - 1].at,
          dr = profile[j].radius - profile[j - 1].radius;
      if (dz.abs() + dr.abs() < 1e-8) continue;
      for (var i = 0; i < n; i++) {
        final mid = (radial[i] + radial[i + 1]) * .5;
        final normal = (mid * dz - dir * dr).normalized();
        if (normal.dot(scene.camera.towardEye(points[j][i])) < -.02) continue;
        final col = fluted && i.isOdd
            ? Color.lerp(material, const Color(0xff765536), .20)!
            : material;
        final a = vertex(points[j - 1][i], normal, col),
            b = vertex(points[j - 1][i + 1], normal, col),
            c = vertex(points[j][i + 1], normal, col),
            d = vertex(points[j][i], normal, col);
        triangles.addAll([(a, b, c), (a, c, d)]);
      }
    }
    cap(0, -dir);
    cap(profile.length - 1, dir);
  }

  ui.Vertices _vertices() {
    double depth(_Triangle t) => t.$1.depth + t.$2.depth + t.$3.depth;
    triangles.sort((a, b) => depth(a).compareTo(depth(b)));
    final points = <Offset>[], colors = <Color>[];
    for (final (a, b, c) in triangles) {
      points.addAll([a.at, b.at, c.at]);
      colors.addAll([a.color, b.color, c.color]);
    }
    return ui.Vertices(ui.VertexMode.triangles, points, colors: colors);
  }
}
