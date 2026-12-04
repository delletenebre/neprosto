part of 'model.dart';

/// Drills belonging to one installation, in each part's own coordinates.
/// The same assembly can therefore be inspected in its assembled or exploded view.
class InstalledConnection {
  final drills = <int, List<PanelDrill>>{};
  final refs = <int, List<HoleRef>>{};
  late Vector3 position;
  int? camPart;
  String name = '';
  EdgeHoleKind? kind;

  bool get isCam => camPart != null;

  EdgeHole pocketHole(Project project) =>
      project.byId[refs.keys.first]!.edgeHoles[refs.values.first.first.$2];

  int pocketEntryFace(Project project) => pocketHole(project).entryFace;

  Vector3 pocketEntryPoint(Project project) {
    final part = project.byId[refs.keys.first]!;
    final p = drills[part.id]!.first.entry;
    return part.origin + part.along * p.x + part.across * p.y + part.up * p.z;
  }

  PartContact? contactIn(List<PartContact> contacts) {
    final through = drills.entries
        .where((e) => e.value.any((d) => d.through))
        .firstOrNull;
    final joint = contacts.where(
      (c) =>
          (position - c.center).dot(c.normal).abs() < _contactTolerance &&
          c.contains(position),
    );
    if (isCam) return joint.where((c) => c.part.id == camPart).firstOrNull;
    if (kind == EdgeHoleKind.pocket) {
      return joint.where((c) => c.part.id == refs.keys.first).firstOrNull;
    }
    if (through != null &&
        (kind == EdgeHoleKind.woodScrew || kind == EdgeHoleKind.confirmat)) {
      return joint.where((c) => c.mate.id == through.key).firstOrNull;
    }
    return joint.where((c) => c.face < 4).firstOrNull ?? joint.firstOrNull;
  }

  FittingChoice? choice(Project project, FittingLibrary library) {
    final bores = drills.values.expand((v) => v).toList();
    final total = bores.fold(0.0, (sum, b) => sum + b.depth);
    if (isCam) {
      final owner = project.byId[camPart!]!;
      final hole = owner.holes[refs[camPart!]!.first.$2];
      return ConnectionFitting.cam(
        hole.diameter,
        hole.boringEdge!.centerInset(hole, owner.size),
        maxifix: name.startsWith('Maxifix') || hole.boltBore!.diameter == 9,
      );
    }
    return switch (kind) {
      EdgeHoleKind.confirmat || EdgeHoleKind.woodScrew
          when bores.length == 2 && bores.where((d) => d.through).length == 1 =>
        (kind == EdgeHoleKind.woodScrew
            ? ConnectionFitting.screw
            : ConnectionFitting.confirmat)(
          bores.firstWhere((d) => d.through).diameter,
          total,
          bores.firstWhere((d) => !d.through).diameter,
        ),
      EdgeHoleKind.dowel when bores.length == 2 => ConnectionFitting.dowel(
        total - 2,
        diameter: bores.first.diameter,
      ),
      EdgeHoleKind.pocket => ConnectionFitting.pocket,
      EdgeHoleKind.savedFitting =>
        library.templates.where((t) => t.label == name).firstOrNull,
      _ => null,
    };
  }

  Project removeFrom(Project project) => project.edit(refs.keys.toSet(), (
    part,
  ) {
    final removed = refs[part.id]!;
    final faces = [...part.holes], edges = [...part.edgeHoles];
    var groups = part.drillGroups;
    for (final ref in removed.toList()..sort((a, b) => b.$2.compareTo(a.$2))) {
      groups = groups.remove(ref);
      if (ref.$1 == HoleKind.edge) {
        edges.removeAt(ref.$2);
      } else {
        faces.removeAt(ref.$2);
        for (final (i, h) in faces.indexed) {
          final anchor = h.anchorFace;
          if (anchor != null && anchor >= ref.$2) {
            faces[i] = h.reanchor(anchor == ref.$2 ? null : anchor - 1);
          }
        }
      }
    }
    return part.copy(holes: faces, edgeHoles: edges, drillGroups: groups);
  });

  String get label {
    final all = drills.values.expand((part) => part);
    final first = all.first;
    final d = LengthUnit.millimeter.format;
    if (drills.length == 2 && all.length == 2) {
      final diameter = all.map((b) => b.diameter).reduce(math.max);
      final total = all.fold(0.0, (sum, bore) => sum + bore.depth);
      if (kind == EdgeHoleKind.confirmat ||
          kind == EdgeHoleKind.dowel ||
          kind == EdgeHoleKind.woodScrew) {
        final length = kind == EdgeHoleKind.dowel ? total - 2 : total;
        return '${kind!.label} · Ø${d(diameter)} × ${d(length)} ${editorStrings.mm}';
      }
    }
    final title = name.isNotEmpty
        ? name
        : (kind == EdgeHoleKind.savedFitting
              ? editorStrings.savedFitting
              : kind?.label ?? editorStrings.connectionsTool);
    if (title.startsWith('Minifix Ø') || title.startsWith('Maxifix Ø')) {
      return title;
    }
    return '$title · Ø${d(first.diameter)} ${editorStrings.mm}';
  }
}

/// A translation keeps the original drilling references and group membership.
class FittingMove {
  FittingMove(this.document, this.fitting, this.joint, this.point) {
    result = _evaluate();
  }
  final Project document;
  final InstalledConnection fitting;
  final PartContact joint;
  final Vector3 point;
  late final delta = point - fitting.position;
  final collisions = <int, List<PanelDrill>>{};
  String? issue;
  late final Project? result;

  Project? _evaluate() {
    if (!joint.contains(point) ||
        (point - joint.center).dot(joint.normal).abs() > _contactTolerance) {
      issue = editorStrings.connectionDoesNotFit;
      return null;
    }
    final next = document.edit(fitting.refs.keys.toSet(), (part) {
      final refs = fitting.refs[part.id]!.toSet();
      final dx = delta.dot(part.along),
          dy = delta.dot(part.across),
          dz = delta.dot(part.up);
      final shift = [dx, dy, dz];
      final moved = (faces: <PanelHole>[], edges: <EdgeHole>[]);
      final faces = [...part.holes], edges = [...part.edgeHoles];
      for (final (kind, i) in refs) {
        if (kind == HoleKind.edge) {
          final h = edges[i];
          moved.edges.add(
            edges[i] = h.translate(shift[h.rowAxis], shift[h.heightAxis]),
          );
        } else {
          moved.faces.add(faces[i] = faces[i].translate(dx, dy));
        }
      }
      final other = part.copy(
        holes: [
          for (final (i, h) in part.holes.indexed)
            if (!refs.contains((HoleKind.face, i))) h,
        ],
        edgeHoles: [
          for (final (i, h) in part.edgeHoles.indexed)
            if (!refs.contains((HoleKind.edge, i))) h,
        ],
      );
      final problem = connectionLayoutIssue(other, moved);
      if (problem != null) {
        issue ??= problem;
        collisions[part.id] = collidingDrills(other, moved).toList();
      }
      return part.copy(holes: faces, edgeHoles: edges);
    });
    return issue == null ? next : null;
  }
}

typedef _MatingPoint = ({
  Vector3 at,
  Vector3 normal,
  bool datum,
  int part,
  InstalledConnection fitting,
});

List<InstalledConnection> _installedConnections(List<Beam> parts) {
  final fittings = <InstalledConnection>[];
  final points = <_MatingPoint>[];
  for (final part in parts.where((p) => !p.hidden)) {
    final groups = <int, InstalledConnection>{};
    void add(
      HoleRef ref,
      Iterable<PanelDrill> bores,
      String name,
      EdgeHoleKind? kind, {
      DrillDatum? datum,
      required int side,
    }) {
      final group = kind == EdgeHoleKind.savedFitting
          ? part.drillGroups.members[ref]
          : null;
      final fitting = group == null
          ? InstalledConnection()
          : groups.putIfAbsent(group, InstalledConnection.new);
      if (fitting.drills.isEmpty) fittings.add(fitting);
      (fitting.refs[part.id] ??= []).add(ref);
      if (ref.$1 == HoleKind.face &&
          part.holes[ref.$2].boltBore != null &&
          part.holes[ref.$2].boringEdge != null) {
        fitting.camPart = part.id;
      }
      final local = bores.toList();
      (fitting.drills[part.id] ??= []).addAll(local);
      if (name.isNotEmpty) fitting.name = name;
      fitting.kind = kind;
      Vector3 world(Vector3 p) =>
          part.origin + part.along * p.x + part.across * p.y + part.up * p.z;
      if (fitting.refs[part.id]!.length == 1) {
        fitting.position = world(local.first.entry);
      }
      void anchor(Vector3 p, int face, {bool isDatum = false}) {
        if (isDatum) fitting.position = world(p);
        points.add((
          at:
              part.origin +
              part.along * p.x +
              part.across * p.y +
              part.up * p.z,
          normal: part.faceNormal(face),
          datum: isDatum,
          part: part.id,
          fitting: fitting,
        ));
      }

      if (kind == EdgeHoleKind.savedFitting) {
        if (datum != null && fitting.drills[part.id]!.length == local.length) {
          final p = Vector3.zero()
            ..[side ~/ 2] = side.isOdd ? part.size[side ~/ 2] : 0
            ..[side < 2 ? 1 : 0] = datum.u
            ..[side >= 4 ? 1 : 2] = datum.v;
          anchor(p, side, isDatum: true);
        }
      } else if (kind == EdgeHoleKind.pocket) {
        fitting.position = world(part.edgeHoles[ref.$2].drill(part.size).entry);
      } else {
        // On a cam, only the edge shaft meets the mating part.
        final bore = local.last;
        if (fitting.isCam) fitting.position = world(bore.entry);
        anchor(bore.entry, bore.face);
        if (bore.through) anchor(bore.stop, bore.face ^ 1);
      }
    }

    for (final (i, h) in part.holes.indexed) {
      if (!h.connection && !h.savedFitting) continue;
      final kind = h.savedFitting
          ? EdgeHoleKind.savedFitting
          : _legacyFaceFittings[h.name];
      add(
        (HoleKind.face, i),
        h.drills(part.size),
        h.name,
        kind,
        datum: h.datum,
        side: h.back ? 5 : 4,
      );
    }
    for (final (i, h) in part.edgeHoles.indexed) {
      if (h.kind.isConnection) {
        add(
          (HoleKind.edge, i),
          h.drills(part.size),
          h.name,
          h.kind,
          datum: h.datum,
          side: h.joiningFace,
        );
      }
    }
  }

  // Match coincident, opposing physical entries in the original assembly.
  // Sorting bounds the search to one thin slice and tolerates rotated parts.
  points.sort((a, b) => a.at.x.compareTo(b.at.x));
  final paired = <InstalledConnection>{};
  for (final (index, a) in points.indexed) {
    if (paired.contains(a.fitting)) continue;
    for (var j = index + 1; j < points.length; j++) {
      final b = points[j];
      if (b.at.x - a.at.x > _contactTolerance) break;
      if (a.part == b.part ||
          a.datum != b.datum ||
          (a.datum && a.fitting.name != b.fitting.name) ||
          paired.contains(b.fitting) ||
          (a.fitting.kind != null &&
              b.fitting.kind != null &&
              a.fitting.kind != b.fitting.kind) ||
          a.at.distanceToSquared(b.at) >
              _contactTolerance * _contactTolerance ||
          a.normal.dot(b.normal) > -.999999) {
        continue;
      }
      a.fitting.position = a.at;
      a.fitting.camPart ??= b.fitting.camPart;
      a.fitting.refs.addAll(b.fitting.refs);
      a.fitting.drills.addAll(b.fitting.drills);
      if (a.fitting.name.isEmpty) a.fitting.name = b.fitting.name;
      a.fitting.kind ??= b.fitting.kind;
      paired.addAll([a.fitting, b.fitting]);
      break;
    }
  }
  return fittings
      .where((f) => !paired.contains(f) || f.drills.length > 1)
      .toList();
}
