part of 'model.dart';

typedef _Line = ({Offset a, Offset b});
typedef _Bore = ({
  Vector3 pos,
  Vector3 dir,
  double diameter,
  double depth,
  int? owner,
});

({List<_Line> lines, List<PanelHole> circles})? _segments(BField? field) {
  final bytes = field?.value;
  if (bytes is! Uint8List || bytes.length < 4) return null;
  final data = ByteData.sublistView(bytes);
  final count = data.getUint32(0, Endian.little);
  final lines = <_Line>[], holes = <PanelHole>[];
  var pos = 4;
  double number() {
    if (pos + 8 > bytes.length) throw const FormatException('B3D contour');
    final n = data.getFloat64(pos, Endian.little);
    pos += 8;
    if (!n.isFinite || n.abs() > 1e9) {
      throw const FormatException('B3D contour');
    }
    return n;
  }

  for (var i = 0; i < count; i++) {
    if (pos >= bytes.length) throw const FormatException('B3D contour');
    switch (data.getUint8(pos++)) {
      case 16:
        lines.add((
          a: Offset(number(), number()),
          b: Offset(number(), number()),
        ));
      case 17 || 20:
        holes.add(PanelHole(number(), number(), number() * 2));
      default:
        return null;
    }
  }
  return (lines: lines, circles: holes);
}

const _epsilon = 0.0001;
bool _near(double a, double b) => (a - b).abs() < _epsilon;

({Project project, int omitted}) decodeBazis(
  Uint8List bytes, {
  required String filename,
}) {
  final file = readB3d(bytes);
  final model = file.document.field('Model');
  if (model == null) throw const FormatException('B3D Model');
  BField? findFrame(BField list) {
    for (final obj in list.named('Obj')) {
      if (obj.number('Type') == 1001) return obj;
      final children = obj.field('Objs');
      if (children != null) {
        final frame = findFrame(children);
        if (frame != null) return frame;
      }
    }
    return null;
  }

  final frame = findFrame(model);
  final room = frame == null
      ? null
      : Vector3(
          frame.number('Width'),
          frame.number('Depth'),
          frame.number('Height'),
        );
  if (room != null && room.storage.any((v) => v <= 0 || v > 1e9)) {
    throw const FormatException('B3D workspace');
  }
  final shift = Vector3(0, room?.y ?? 0, 0);
  final parts = <Beam>[], groups = <int, String>{}, bores = <_Bore>[];
  final panelIds = <int, int>{};
  final fittings = {
    for (final f in file.document.field('FurnList')?.children ?? _empty)
      f.number('FastID').toInt(): f,
  };
  var omitted = 0;

  void collectBore(BField h, Vector3 origin, Matrix3 rot, int? owner) {
    final p = Vector3(h.number('X'), h.number('Y'), h.number('Z'));
    final dir = Vector3(h.number('DirX'), h.number('DirY'), h.number('DirZ'));
    final diameter = h.number('Radius') * 2, depth = h.number('Depth');
    if (dir.length2 < .99 || diameter <= 0 || depth <= 0) {
      omitted++;
      return;
    }
    bores.add((
      pos: _fromBazis(origin + rot.transformed(p)) + shift,
      dir: _fromBazis(rot.transformed(dir.normalized())),
      diameter: diameter,
      depth: depth,
      owner: owner,
    ));
  }

  void visit(BField obj, Vector3 parent, Matrix3 axes, List<int> groupPath) {
    final t = obj.field('Trans');
    final q = Quaternion(
      t?.number('Rx') ?? 0,
      t?.number('Ry') ?? 0,
      t?.number('Rz') ?? 0,
      t?.number('Rw', 1) ?? 1,
    );
    if (q.length2 < _epsilon) throw const FormatException('B3D rotation');
    final rot = axes.multiplied(q.asRotationMatrix());
    final pos =
        parent +
        axes.transformed(
          Vector3(
            t?.number('X') ?? 0,
            t?.number('Y') ?? 0,
            t?.number('Z') ?? 0,
          ),
        );
    final type = obj.number('Type').toInt();
    switch (type) {
      case 1001:
        return;
      case 1002 || 1005:
        if (type == 1005) {
          final group = groups.length + 1;
          groups[group] = obj.string('Name');
          groupPath = [...groupPath, group];
        }
      case 4002:
        final panel = _readPanel(
          obj,
          parts.length + 1,
          groupPath,
          rot,
          pos,
          shift,
        );
        if (panel == null) {
          omitted++;
        } else {
          parts.add(panel.part);
          omitted += panel.omitted;
          panelIds[obj.number('ID').toInt()] = parts.length - 1;
        }
      case 3000:
        collectBore(obj, pos, rot, obj.field('NeProStoPanel')?.value as int?);
      case 3001:
        final fitting = fittings[obj.number('FastID').toInt()];
        final owner = obj.field('NeProStoPanel')?.value as int?;
        for (final h in fitting?.field('Holes')?.named('Hole') ?? _empty) {
          collectBore(h, pos, rot, owner);
        }
        if (fitting == null ||
            fitting.field('TriData') != null ||
            fitting.field('ParamType') != null ||
            fitting.field('Edges') != null) {
          omitted++;
        }
      default:
        omitted++;
    }
    for (final child in obj.field('Objs')?.named('Obj') ?? _empty) {
      visit(child, pos, rot, groupPath);
    }
  }

  for (final obj in model.named('Obj')) {
    visit(obj, Vector3.zero(), Matrix3.identity(), const []);
  }
  for (final hole in bores) {
    var matched = false;
    final owner = panelIds[hole.owner];
    for (final i
        in owner == null ? Iterable<int>.generate(parts.length) : [owner]) {
      final updated = _withDrill(parts[i], hole);
      if (updated != null) {
        parts[i] = updated;
        matched = true;
      }
    }
    if (!matched) omitted++;
  }
  if (parts.isEmpty && omitted > 0) {
    throw FormatException(editorStrings.bazisNoPanels);
  }
  final name = file.header.field('Article')?.string('Name') ?? '';
  return (
    project: Project(
      name.isEmpty ? filename : name,
      parts,
      const [],
      LengthUnit.millimeter,
      room,
      groups,
    ),
    omitted: omitted,
  );
}

({Beam part, int omitted})? _readPanel(
  BField obj,
  int id,
  List<int> groupPath,
  Matrix3 rot,
  Vector3 pos,
  Vector3 shift,
) {
  final contour = _segments(obj.field('Contour')), thick = obj.number('Thick');
  if (contour == null ||
      contour.lines.length != 4 ||
      thick <= 0 ||
      obj.field('BentTrajectory') != null) {
    return null;
  }
  final lines = contour.lines;
  final flat = lines.where((s) => _near(s.a.dy, s.b.dy)).toList()
    ..sort((a, b) => a.a.dy.compareTo(b.a.dy));
  if (flat.length != 2) return null;
  final low = flat.first, high = flat.last;
  final x0 = math.min(low.a.dx, low.b.dx), x1 = math.max(low.a.dx, low.b.dx);
  final x2 = math.min(high.a.dx, high.b.dx),
      x3 = math.max(high.a.dx, high.b.dx);
  final mid = (x0 + x2) / 2, width = high.a.dy - low.a.dy;
  if (width <= _epsilon || x1 - x0 <= _epsilon || x3 - x2 <= _epsilon) {
    return null;
  }
  final size = Vector3((x1 + x3) / 2 - mid, width, thick);
  final edgeMap = <PanelEdge>[];
  for (final s in lines) {
    if (s == low) {
      edgeMap.add(PanelEdge.near);
      continue;
    }
    if (s == high) {
      edgeMap.add(PanelEdge.far);
      continue;
    }
    final (lo, hi) = s.a.dy < s.b.dy ? (s.a, s.b) : (s.b, s.a);
    if (!_near(lo.dy, low.a.dy) || !_near(hi.dy, high.a.dy)) return null;
    if (_near(lo.dx, x0) && _near(hi.dx, x2)) {
      edgeMap.add(PanelEdge.start);
    } else if (_near(lo.dx, x1) && _near(hi.dx, x3)) {
      edgeMap.add(PanelEdge.end);
    } else {
      return null;
    }
  }
  if (edgeMap.toSet().length != 4) return null;
  var omitted = 0;
  final holes = <PanelHole>[];
  for (final h in contour.circles) {
    final hole = PanelHole(h.x - mid, h.y - low.a.dy, h.diameter);
    if (hole.fits(size)) {
      holes.add(hole);
    } else {
      omitted++;
    }
  }
  final mat = obj.string('Mat');
  final texture = PartTexture.values.asNameMap()[obj.string('NeProStoTexture')];
  final rgb = obj.field('NeProStoRGB')?.value;
  final finish = texture != null && rgb is int && rgb >= 0 && rgb <= 0xffffff
      ? (texture: texture, rgb: rgb)
      : FinishPreset.whiteBoard.finish;
  final edges = <PanelEdge>{};
  var bandThickness = 0.0, bandRgb = finish.rgb;
  double? bandWidth;
  for (final butt in obj.field('Butts')?.named('Butt') ?? _empty) {
    final i = butt.number('Elem').toInt(), t = butt.number('Thick');
    final width = butt.number('Width');
    final color = RegExp(r'#([0-9a-fA-F]{6})')
        .firstMatch(butt.string('Mat'))
        ?.group(1);
    final rgb = color == null ? finish.rgb : int.parse(color, radix: 16);
    if (i < 0 ||
        i >= 4 ||
        !EdgeBanding.validSize(t) ||
        width < 0 ||
        (edges.isNotEmpty &&
            (bandThickness != t ||
                bandRgb != rgb ||
                bandWidth != (width > 0 ? width : null)))) {
      omitted++;
      continue;
    }
    bandThickness = t;
    bandRgb = rgb;
    bandWidth = width > 0 ? width : null;
    edges.add(edgeMap[i]);
  }
  final rabbets = <RabbetEdge, Rabbet>{};
  for (final cut in obj.field('Cuts')?.named('Cut') ?? _empty) {
    final profile = _segments(cut.field('Contour')),
        path = _segments(cut.field('Trajectory'));
    final trajectory = path?.lines.singleOrNull;
    if (trajectory == null ||
        trajectory.a.dx > math.min(x0, x2) + _epsilon ||
        trajectory.b.dx < math.max(x1, x3) - _epsilon ||
        !_near(trajectory.a.dy, trajectory.b.dy) ||
        profile == null ||
        profile.lines.length != 4 ||
        profile.circles.isNotEmpty ||
        !profile.lines.every(
          (s) => _near(s.a.dx, s.b.dx) || _near(s.a.dy, s.b.dy),
        )) {
      omitted++;
      continue;
    }
    final points = profile.lines.expand((s) => [s.a, s.b]);
    final ys = points.map((p) => p.dx + trajectory.a.dy - low.a.dy),
        zs = points.map((p) => p.dy);
    final y = ys.reduce(math.min),
        z = zs.reduce(math.min),
        maxY = ys.reduce(math.max),
        maxZ = zs.reduce(math.max);
    final edge = RabbetEdge.values
        .where(
          (e) =>
              _near(e.right ? maxY : y, e.right ? width : 0) &&
              _near(e.top ? maxZ : z, e.top ? thick : 0),
        )
        .firstOrNull;
    if (edge == null ||
        maxY - y <= 0 ||
        maxZ - z <= 0 ||
        maxY - y >= width ||
        maxZ - z >= thick) {
      omitted++;
      continue;
    }
    rabbets[edge] = (width: maxY - y, depth: maxZ - z);
  }
  final part = Beam(
    id,
    obj.string('Name'),
    _fromBazis(pos + rot.transformed(Vector3(mid, low.a.dy, 0))) + shift,
    size,
    _fromBazis(rot.getColumn(0)),
    _fromBazis(rot.getColumn(1)),
    groupPath: groupPath,
    finish: finish,
    materialName: mat.isEmpty ? null : mat,
    startCut: (y: x2 - x0, z: 0),
    endCut: (y: x3 - x1, z: 0),
    holes: holes,
    rabbets: rabbets,
    banding: edges.isEmpty
        ? null
        : EdgeBanding(
            edges: edges,
            rgb: bandRgb,
            thickness: bandThickness,
            width: bandWidth,
          ),
  );
  if (!part.cutsFit) return null;
  return (part: part, omitted: omitted);
}

Beam? _withDrill(Beam b, _Bore hole) {
  final basis = [b.along, b.across, b.up];
  final normal = basis.indexWhere((v) => v.dot(hole.dir).abs() > 1 - 1e-7);
  if (normal < 0) return null;
  final side = basis[normal].dot(hole.dir) < 0;
  final delta = hole.pos - b.origin;
  final p = Vector3(delta.dot(b.along), delta.dot(b.across), delta.dot(b.up));
  final outside = side ? p[normal] - b.size[normal] : -p[normal];
  if (outside < -_epsilon || outside >= hole.depth - _epsilon) return null;
  final length = hole.depth - math.max(0.0, outside);
  final depth = length >= b.size[normal] - _epsilon ? null : length;
  if (normal == 2) {
    final h = PanelHole(p.x, p.y, hole.diameter, depth: depth, back: side);
    if (!h.fits(b.size)) return null;
    return b.copy(holes: [...b.holes, h]);
  }
  final edge = normal == 0
      ? (side ? PanelEdge.end : PanelEdge.start)
      : (side ? PanelEdge.far : PanelEdge.near);
  final EdgeHole h = (
    pocketFaces: null,
    edge: edge,
    kind: EdgeHoleKind.plain,
    name: '',
    datum: null,
    fromEnd: false,
    back: false,
    offset: p[1 - normal],
    height: p.z,
    diameter: hole.diameter,
    depth: depth,
  );
  return h.fits(b.size) ? b.copy(edgeHoles: [...b.edgeHoles, h]) : null;
}
