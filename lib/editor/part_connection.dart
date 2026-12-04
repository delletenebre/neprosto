part of 'model.dart';

const _contactTolerance = 1e-6;

List<PartContact> connectionContacts(List<Beam> selected) {
  if (selected.length != 2 || selected.any((b) => b.hidden)) return const [];
  final [a, b] = selected;
  final contacts = <PartContact>[];
  for (var face = 0; face < 6; face++) {
    for (var other = 0; other < 6; other++) {
      final gap = _faceGap(a, face, b, other);
      if (gap == null || gap.from.distanceTo(gap.to) >= _contactTolerance) {
        continue;
      }
      contacts.addAll([
        PartContact(a, face, b, other, gap.polygon, gap.from, gap.area),
        PartContact(b, other, a, face, gap.polygon, gap.from, gap.area),
      ]);
    }
  }
  return contacts;
}

/// Contacts oriented from each stationary support toward a selected part.
List<PartContact> supportFaces(Project project, Set<int> ids) {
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

class PartContact {
  PartContact(
    this.part,
    this.face,
    this.mate,
    this.mateFace,
    this.overlap,
    this.center,
    this.area,
  );

  final Beam part, mate;
  final int face, mateFace;
  final List<Vector3> overlap;
  final Vector3 center;
  final double area;

  double retainedContact(Vector3 mateOffset) {
    if (mateOffset.dot(normal).abs() > _contactTolerance) return 0;
    final moved = mate.copy(origin: mate.origin + mateOffset);
    final gap = _faceGap(part, face, moved, mateFace);
    if (gap == null || gap.from.distanceTo(gap.to) >= _contactTolerance) {
      return 0;
    }
    return math.min(1, gap.area / area);
  }

  bool get cabinet => [part, mate].any(
    (b) => switch (b.finish.texture) {
      PartTexture.laminate || PartTexture.woodLaminate => true,
      _ => false,
    },
  );

  bool get isSurface => face >= 4 && mateFace >= 4;
  bool get timberJoint =>
      part.material == PartMaterial.wood && mate.material == PartMaterial.wood;
  bool usesBothAxes(FittingChoice choice) =>
      choice.kind != ConnectionKind.pocket &&
      (isSurface ||
          timberJoint &&
              (choice.kind == ConnectionKind.dowel ||
                  choice.kind == ConnectionKind.woodScrew));
  Vector3 defaultBase(FittingChoice choice, bool back) {
    if (usesBothAxes(choice)) {
      return overlap.reduce((a, b) => (a - b).dot(along + across) <= 0 ? a : b);
    }
    final row = rowCenter(choice, back);
    return row + along * (limits(row, along)?.$1 ?? 0);
  }

  late final Vector3 normal = part.faceNormal(face);
  late final Vector3 along = face < 2 ? part.across : part.along;
  late final Vector3 across = face < 4 ? part.up : part.across;
  late final _boundaries = [
    for (var i = 0; i < overlap.length; i++)
      if (overlap[i].distanceToSquared(overlap[(i + 1) % overlap.length]) >
          1e-12)
        _boundary(overlap[i], overlap[(i + 1) % overlap.length]),
  ];

  (Vector3, Vector3) _boundary(Vector3 a, Vector3 b) {
    final inward = normal.cross(b - a).normalized();
    return (a, (center - a).dot(inward) < 0 ? -inward : inward);
  }

  bool contains(Vector3 p, [double radius = 0]) => _boundaries.every(
    (edge) => (p - edge.$1).dot(edge.$2) >= radius - _contactTolerance,
  );

  // Signed distances to the two ends of the polygon along a line through p.
  (double, double)? limits(Vector3 p, Vector3 direction) {
    var low = double.negativeInfinity, high = double.infinity;
    for (final (a, inward) in _boundaries) {
      final slope = direction.dot(inward);
      final bound = (a - p).dot(inward);
      if (slope.abs() < _contactTolerance) {
        if (bound > _contactTolerance) return null;
      } else if (slope > 0) {
        low = math.max(low, bound / slope);
      } else {
        high = math.min(high, bound / slope);
      }
    }
    return low <= high && low.isFinite && high.isFinite ? (low, high) : null;
  }

  double get dowelDiameter {
    final thickness = math.min(part.size.z, mate.size.z);
    return thickness <= 14
        ? 6
        : thickness <= 18
        ? 8
        : 10;
  }

  double _camAxis(ConnectionFitting f) => f.maxifix
      ? 9.5
      : part.size.z >= 18
      ? 9
      : part.size.z >= 16
      ? 8
      : 7.5;

  Vector3 stockAxis(int index) => [part.along, part.across, part.up][index];

  Vector3 pocketAxis(int entry) => stockAxis(3 - face ~/ 2 - entry ~/ 2);

  Vector3 pocketRow(int entry) {
    final axis = stockAxis(entry ~/ 2);
    return center +
        axis * (part.size[entry ~/ 2] / 2 - (center - part.origin).dot(axis));
  }

  Vector3 pocketBase(int entry) {
    final row = pocketRow(entry), along = pocketAxis(entry);
    return row + along * (limits(row, along)?.$1 ?? 0);
  }

  EdgeHole _pocketHole(int entry, Vector3 point, double diameter) {
    final thickness = part.size[entry ~/ 2];
    final p = _stockPoint(part, point);
    return (
      datum: null,
      kind: EdgeHoleKind.pocket,
      name: '',
      edge: PanelEdge.values[face < 4 ? face : entry],
      pocketFaces: face < 4 && entry >= 4 ? null : (joint: face, entry: entry),
      fromEnd: false,
      offset: p[3 - face ~/ 2 - entry ~/ 2],
      height: entry.isOdd ? thickness - p[entry ~/ 2] : p[entry ~/ 2],
      diameter: diameter,
      back: entry.isOdd,
      depth: thickness / (2 * math.sin(pocketAngle)) - 12,
    );
  }

  Vector3 pocketEntryOffset(int entry) {
    final height = part.size[entry ~/ 2] / 2;
    return part.faceNormal(entry) * height -
        normal * (height / math.tan(pocketAngle));
  }

  List<Vector3> pocketEntryEnds(int entry) {
    final row = pocketRow(entry), along = pocketAxis(entry);
    final range = limits(row, along);
    if (range == null) return const [];
    final origin = row + pocketEntryOffset(entry);
    return [origin + along * range.$1, origin + along * range.$2];
  }

  late final List<int> pocketEntryFaces = [
    if (_drillableFaces &&
        !cabinet &&
        (part.finish.texture == PartTexture.wood ||
            part.finish.texture == PartTexture.plywood))
      for (var entry = 0; entry < 6; entry++)
        if (entry ~/ 2 != face ~/ 2 &&
            part.faceNormal(entry).dot(stockAxis(entry ~/ 2)).abs() >
                1 - _contactTolerance &&
            _pocketFaceFits(entry))
          entry,
  ];

  bool _pocketFaceFits(int entry) {
    final row = pocketRow(entry), axis = pocketAxis(entry);
    final range = limits(row, axis);
    if (range == null) return false;
    final midpoint = row + axis * ((range.$1 + range.$2) / 2);
    final f = ConnectionFitting.pocket;
    return contains(midpoint, f.diameter / 2) &&
        _pocketHole(entry, midpoint, f.diameter).fits(part.size) &&
        _pocketTipFits(entry, midpoint);
  }

  bool _pocketTipFits(int entry, Vector3 point) {
    final direction =
        normal * math.cos(pocketAngle) -
        part.faceNormal(entry) * math.sin(pocketAngle);
    final tip = _stockPoint(mate, point + direction * 12);
    return [0, 1, 2].every((i) => tip[i] >= 2 && tip[i] <= mate.size[i] - 2);
  }

  Vector3 rowCenter(FittingChoice f, bool back) {
    final height = switch (f.kind) {
      ConnectionKind.minifix => _camAxis(f as ConnectionFitting),
      ConnectionKind.pocket => part.size.z / 2,
      _ => null,
    };
    final offset = height != null && back ? part.size.z - height : height;
    return offset == null
        ? center
        : center + part.up * (offset - (center - part.origin).dot(part.up));
  }

  late final bool _drillableFaces = _hasDrillableFaces();

  bool _hasDrillableFaces() {
    // Edge and face bores are stored on the nominal stock axes. A sloping
    // or recessed mating face needs a different entry plane.
    bool outer(Beam b, int side) {
      final i = side ~/ 2;
      final axis = [b.along, b.across, b.up][i];
      return b.material != PartMaterial.metal &&
          b.faceNormal(side).dot(axis).abs() > 1 - _contactTolerance &&
          ((center - b.origin).dot(axis) - (side.isOdd ? b.size[i] : 0)).abs() <
              _contactTolerance;
    }

    return outer(part, face) && outer(mate, mateFace);
  }

  bool allowsCustomSize(ConnectionKind kind) =>
      _drillableFaces &&
      switch (kind) {
        ConnectionKind.confirmat => face < 4 && mateFace >= 4,
        ConnectionKind.dowel => true,
        ConnectionKind.woodScrew => true,
        ConnectionKind.minifix =>
          face < 4 && mateFace >= 4 && part.size.z >= 15 && mate.size.z >= 12,
        _ => false,
      };

  double diameterFor(ConnectionFitting fitting) =>
      fitting.kind == ConnectionKind.dowel && fitting.diameter == 0
      ? dowelDiameter
      : fitting.diameter;

  bool supports(FittingChoice choice) {
    if (!_drillableFaces) return false;
    if (choice is FittingTemplate) {
      return {
        MountSurface.of(face),
        MountSurface.of(mateFace),
      }.containsAll(choice.surfaces);
    }
    final f = choice as ConnectionFitting;
    final depth = part.size[face ~/ 2], otherDepth = mate.size[mateFace ~/ 2];
    final diameter = diameterFor(f);
    if (!diameter.isFinite || diameter <= 0 || !f.length.isFinite) return false;
    return switch (f.kind) {
      ConnectionKind.confirmat =>
        allowsCustomSize(f.kind) &&
            f.pilot.isFinite &&
            f.pilot > 0 &&
            f.pilot < diameter &&
            diameter <= part.size.z &&
            f.length - otherDepth >= f.diameter &&
            f.length - otherDepth < depth,
      ConnectionKind.dowel =>
        f.length > 0 &&
            f.length + 2 >= 2 * diameter &&
            (face >= 4 || diameter <= part.size.z) &&
            (mateFace >= 4 || diameter <= mate.size.z) &&
            math.min(depth, otherDepth) - 2 >= diameter &&
            depth + otherDepth - 4 >= f.length + 2,
      ConnectionKind.minifix =>
        allowsCustomSize(f.kind) &&
            (!f.maxifix || part.size.z >= 19) &&
            f.length >= diameter / 2 &&
            f.length + diameter / 2 <= depth &&
            diameter <= (face < 2 ? part.size.y : part.size.x),
      ConnectionKind.pocket => pocketEntryFaces.isNotEmpty,
      ConnectionKind.saved => false,
      ConnectionKind.woodScrew =>
        f.pilot.isFinite &&
            f.pilot > 0 &&
            f.pilot < diameter &&
            f.length - otherDepth >= diameter &&
            f.length - otherDepth <= depth - 2,
    };
  }

  /// Physical centres on the shared face, recovered from both parts so the
  /// ruler also measures joints opened from disk or restored by undo.
  late final List<Vector3> marks = _existingMarks();

  List<Vector3> _existingMarks() {
    Vector3 world(Beam b, Vector3 p) =>
        b.origin + b.along * p.x + b.across * p.y + b.up * p.z;
    Iterable<Vector3> entries(Beam b, int side) sync* {
      for (final drill in [
        for (final h in b.holes)
          if (!h.savedFitting) ...h.drills(b.size),
        for (final h in b.edgeHoles)
          if (h.kind != EdgeHoleKind.pocket &&
              h.kind != EdgeHoleKind.savedFitting)
            h.drill(b.size),
      ]) {
        final p = drill.face == side
            ? drill.entry
            : drill.through && (drill.face ^ 1) == side
            ? drill.stop
            : null;
        if (p != null) yield world(b, p);
      }
    }

    Iterable<Vector3> savedOrigins(Beam b, int side) sync* {
      final datums = side >= 4
          ? b.holes
                .where((h) => h.savedFitting && h.back == side.isOdd)
                .map((h) => h.datum)
          : b.edgeHoles
                .where(
                  (h) =>
                      h.kind == EdgeHoleKind.savedFitting &&
                      h.edge.faceIndex == side,
                )
                .map((h) => h.datum);
      for (final d in datums.nonNulls.toSet()) {
        final p = Vector3.zero()
          ..[side ~/ 2] = side.isOdd ? b.size[side ~/ 2] : 0;
        p[side < 2 ? 1 : 0] = d.u;
        p[side >= 4 ? 1 : 2] = d.v;
        yield world(b, p);
      }
    }

    final opposite = entries(mate, mateFace).toList();
    final marks = [
      for (final p in entries(part, face))
        if (opposite.any((q) => q.distanceToSquared(p) < 1e-8)) p,
      for (final h in part.edgeHoles)
        if (h.kind == EdgeHoleKind.pocket && h.joiningFace == face)
          world(part, h.drill(part.size).entry),
      ...savedOrigins(part, face),
      ...savedOrigins(mate, mateFace),
    ];
    return marks.where((p) => contains(p)).toSet().toList();
  }

  ({Map<int, DrillLayout> layouts, String? issue}) bore(
    FittingChoice choice,
    Vector3 point, {
    bool back = false,
    int? pocketFace,
  }) {
    final first = (faces: <PanelHole>[], edges: <EdgeHole>[]);
    final second = (faces: <PanelHole>[], edges: <EdgeHole>[]);
    final layouts = {part.id: first, mate.id: second};
    if (choice is FittingTemplate) {
      if (choice.needsDepth ||
          !supports(choice) ||
          !contains(point) ||
          (point - center).dot(normal).abs() > _contactTolerance) {
        return (
          layouts: layouts,
          issue: choice.needsDepth
              ? editorStrings.fittingDepthNeeded
              : editorStrings.connectionDoesNotFit,
        );
      }
      for (final surface in choice.surfaces) {
        final primary = MountSurface.of(face) == surface;
        final b = primary ? part : mate, side = primary ? face : mateFace;
        // Keep X along the seam. The face pattern extends toward the larger
        // panel interior, while on an edge Y measures across its thickness.
        var vertical = normal.cross(along).normalized();
        if (surface == MountSurface.edge) {
          if (vertical.dot(b.up) < 0) vertical = -vertical;
        } else if (vertical.dot(b.pointAt(Vector3.all(.5)) - center) < 0) {
          vertical = -vertical;
        }
        final layout = choice.layout(b, side, point, along, vertical);
        layouts[b.id] = layout;
        final issue = connectionLayoutIssue(b, layout);
        if (issue != null) return (layouts: layouts, issue: issue);
      }
      return (layouts: layouts, issue: null);
    }
    final f = choice as ConnectionFitting;
    final diameter = diameterFor(f);
    final radius = f.kind == ConnectionKind.minifix
        ? (f.maxifix ? 4.5 : 4.0)
        : diameter / 2;
    if (!supports(f) ||
        !contains(point, radius) ||
        (point - center).dot(normal).abs() > _contactTolerance) {
      return (layouts: layouts, issue: editorStrings.connectionDoesNotFit);
    }

    final depth = part.size[face ~/ 2], otherDepth = mate.size[mateFace ~/ 2];
    final p = _stockPoint(part, point);
    final edge = face < 4 ? PanelEdge.values[face] : null;
    switch (f.kind) {
      case ConnectionKind.saved:
        throw StateError('Expected a built-in fitting');
      case ConnectionKind.dowel:
        final total = f.length + 2; // Allow 1 mm of glue space at either end.
        final firstDepth = (total / 2)
            .clamp(
              math.max(diameter, total - otherDepth + 2),
              math.min(depth - 2, total - diameter),
            )
            .toDouble();
        _addBore(
          first,
          part,
          face,
          point,
          diameter,
          firstDepth,
          EdgeHoleKind.dowel,
        );
        _addBore(
          second,
          mate,
          mateFace,
          point,
          diameter,
          total - firstDepth,
          EdgeHoleKind.dowel,
        );
      case ConnectionKind.confirmat:
      case ConnectionKind.woodScrew:
        final screw = f.kind == ConnectionKind.woodScrew;
        final bit = screw ? EdgeHoleKind.woodScrew : EdgeHoleKind.confirmat;
        _addBore(first, part, face, point, f.pilot, f.length - otherDepth, bit);
        _addBore(second, mate, mateFace ^ 1, point, f.diameter, null, bit);
      case ConnectionKind.minifix:
        final maxi = f.maxifix;
        final height = _camAxis(f);
        if ((p.z - (back ? part.size.z - height : height)).abs() >
            _contactTolerance) {
          return (layouts: layouts, issue: editorStrings.connectionDoesNotFit);
        }
        first.faces.add(
          PanelHole(
            edge!.alongWidth ? f.length : p.x,
            edge.alongWidth ? p.y : f.length,
            f.diameter,
            fromEnd: edge.alongWidth && edge.atMax,
            fromFarEdge: !edge.alongWidth && edge.atMax,
            back: back,
            depth: maxi ? 15.5 : height + 4.5,
            connection: true,
            boringEdge: edge,
            boltBore: (faceOffset: height, diameter: maxi ? 9.0 : 8.0),
            name: f.sizeLabel,
          ),
        );
        _addBore(
          second,
          mate,
          mateFace,
          point,
          maxi ? 8 : 5,
          math.min(11.0, otherDepth - 2),
          EdgeHoleKind.plain,
          name: f.sizeLabel,
        );
      case ConnectionKind.pocket:
        final entry = pocketFace ?? (back ? 5 : 4);
        if (!pocketEntryFaces.contains(entry) ||
            !_pocketTipFits(entry, point)) {
          return (layouts: layouts, issue: editorStrings.connectionDoesNotFit);
        }
        first.edges.add(_pocketHole(entry, point, f.diameter));
    }
    return (
      layouts: layouts,
      issue:
          connectionLayoutIssue(part, first) ??
          connectionLayoutIssue(mate, second),
    );
  }
}

Vector3 _stockPoint(Beam b, Vector3 world) {
  final d = world - b.origin;
  return Vector3(d.dot(b.along), d.dot(b.across), d.dot(b.up));
}

void _addBore(
  DrillLayout layout,
  Beam b,
  int face,
  Vector3 world,
  double diameter,
  double? depth,
  EdgeHoleKind kind, {
  String? name,
  DrillDatum? datum,
}) {
  final p = _stockPoint(b, world);
  if (face >= 4) {
    layout.faces.add(
      PanelHole(
        p.x,
        p.y,
        diameter,
        depth: depth,
        back: face.isOdd && (depth != null || datum != null),
        datum: datum,
        connection: kind != EdgeHoleKind.savedFitting,
        savedFitting: kind == EdgeHoleKind.savedFitting,
        name: name ?? kind.label,
      ),
    );
    return;
  }
  final edge = PanelEdge.values[face];
  final position = p[edge.alongWidth ? 1 : 0];
  layout.edges.add((
    pocketFaces: null,
    edge: edge,
    kind: kind,
    name: name ?? '',
    datum: datum,
    fromEnd: false,
    back: false,
    offset: position,
    height: p.z,
    diameter: diameter,
    depth: depth,
  ));
}
