part of 'model.dart';

class ConnectionRuler {
  const ConnectionRuler({this.first = 37, this.pitch = 32});
  final double first, pitch;

  factory ConnectionRuler.restore(double? first, double? pitch) {
    bool valid(double? value) =>
        value != null && value.isFinite && value >= .001 && value <= 1e8;
    return ConnectionRuler(
      first: valid(first) ? first! : 37,
      pitch: valid(pitch) ? pitch! : 32,
    );
  }

  double snap(double distance) =>
      first + math.max(0, ((distance - first) / pitch).round()) * pitch;
}

enum ConnectionKind {
  confirmat,
  dowel,
  minifix,
  pocket,
  woodScrew,
  saved;

  String get label => switch (this) {
    confirmat => editorStrings.confirmat,
    dowel => editorStrings.dowel,
    minifix => 'Minifix',
    pocket => 'Pocket Hole',
    saved => editorStrings.fittingLibrary,
    woodScrew => editorStrings.connectionWoodScrew,
  };
}

abstract interface class FittingChoice {
  ConnectionKind get kind;
  String get label;
  String get sizeLabel;
}

/// Dimensions are in millimetres. For a cam, length is the distance from the
/// joining edge to the housing centre, and diameter is the housing diameter.
enum ConnectionFitting implements FittingChoice {
  screw4x50(ConnectionKind.confirmat, 4, 50, pilot: 3),
  screw47x50(ConnectionKind.confirmat, 4.7, 50, pilot: 3.5),
  screw5x40(ConnectionKind.confirmat, 5, 40, pilot: 4),
  screw5x50(ConnectionKind.confirmat, 5, 50, pilot: 4),
  screw5x70(ConnectionKind.confirmat, 5, 70, pilot: 4),
  screw7x50(ConnectionKind.confirmat, 7, 50, pilot: 5),
  screw7x70(ConnectionKind.confirmat, 7, 70, pilot: 5),
  dowel20(ConnectionKind.dowel, 0, 20),
  dowel30(ConnectionKind.dowel, 0, 30),
  dowel40(ConnectionKind.dowel, 0, 40),
  dowel50(ConnectionKind.dowel, 0, 50),
  dowel60(ConnectionKind.dowel, 0, 60),
  mini24(ConnectionKind.minifix, 15, 24),
  mini34(ConnectionKind.minifix, 15, 34),
  maxi35(ConnectionKind.minifix, 35, 35),
  pocket(ConnectionKind.pocket, 9.525, 0),
  woodScrew(ConnectionKind.woodScrew, 4.5, 0, pilot: 3);

  const ConnectionFitting(
    this.kind,
    this.diameter,
    this.length, {
    this.pilot = 0,
  });
  @override
  final ConnectionKind kind;
  final double diameter, length, pilot;

  @override
  String get sizeLabel => switch (kind) {
    ConnectionKind.dowel => '${mm(length)} ${editorStrings.mm}',
    ConnectionKind.confirmat =>
      '${mm(diameter)} × ${mm(length)} ${editorStrings.mm}',
    ConnectionKind.minifix =>
      '${this == maxi35 ? 'Maxifix' : 'Minifix'} Ø${mm(diameter)} · ${mm(length)} ${editorStrings.mm}',
    _ => kind.label,
  };
  @override
  String get label => switch (kind) {
    ConnectionKind.dowel ||
    ConnectionKind.confirmat => '${kind.label} $sizeLabel',
    _ => sizeLabel,
  };
}

enum ConnectionClick {
  plain,
  alt,
  shift;

  String get label => switch (this) {
    plain => editorStrings.connectionClick,
    alt => editorStrings.connectionAltClick,
    shift => editorStrings.connectionShiftClick,
  };
}

const defaultFittings = {
  ConnectionClick.plain: ConnectionFitting.screw7x50,
  ConnectionClick.alt: ConnectionFitting.dowel40,
  ConnectionClick.shift: ConnectionFitting.mini34,
};

typedef DrillLayout = ({List<PanelHole> faces, List<EdgeHole> edges});

Beam withDrillLayout(Beam part, DrillLayout layout) => part.copy(
  drillGroups: part.drillGroups.assign(
    layoutRefs(layout, part.holes.length, part.edgeHoles.length),
  ),
  holes: [...part.holes, ...layout.faces],
  edgeHoles: [...part.edgeHoles, ...layout.edges],
);

String? layoutIssue(Beam part, DrillLayout additions) {
  final size = part.size;
  if (additions.faces.any((h) => !h.fits(size)) ||
      additions.edges.any((h) => !h.fits(size))) {
    return editorStrings.connectionDoesNotFit;
  }
  final occupied = [
    for (final h in part.holes) ...h.drills(size),
    for (final h in part.edgeHoles) ...h.drills(size),
  ];
  for (final group in [
    for (final h in additions.faces) h.drills(size),
    for (final h in additions.edges) h.drills(size),
  ]) {
    if (group.any((d) => occupied.any(d.intersects))) {
      return editorStrings.boreCollision;
    }
    occupied.addAll(group);
  }
  return null;
}

/// Template bores have a fixed axis even on profiled stock. Test their full
/// cylinders against the cut end planes and the open corners of each rabbet.
String? connectionLayoutIssue(Beam part, DrillLayout layout) {
  final issue = layoutIssue(part, layout);
  if (issue != null || !part.bevelled && part.rabbets.isEmpty) return issue;
  for (final drill in [
    for (final h in layout.faces) ...h.drills(part.size),
    for (final h in layout.edges) ...h.drills(part.size),
  ]) {
    final axis = (drill.stop - drill.entry).normalized();
    double radiusOn(Vector3 n) =>
        drill.diameter /
        2 *
        math.sqrt(math.max(0, n.length2 - math.pow(n.dot(axis), 2)));
    for (final end in [false, true]) {
      final cut = end ? part.endCut : part.startCut;
      final normal = Vector3(1, -cut.y / part.size.y, -cut.z / part.size.z);
      final offset = (end ? part.size.x : 0) - (cut.y + cut.z) / 2;
      final rim = radiusOn(normal);
      for (final p in [drill.entry, drill.stop]) {
        final inside = (p.dot(normal) - offset) * (end ? -1 : 1);
        if (inside + _contactTolerance < rim) {
          return editorStrings.connectionDoesNotFit;
        }
      }
    }
    for (final c in part.rabbets.entries) {
      double separation(int i, bool high, double extent) {
        final a = drill.entry[i], b = drill.stop[i];
        return (high ? part.size[i] - math.max(a, b) : math.min(a, b)) -
            extent -
            radiusOn(Vector3.zero()..[i] = 1);
      }

      if (separation(1, c.key.right, c.value.width) < -_contactTolerance &&
          separation(2, c.key.top, c.value.depth) < -_contactTolerance) {
        return editorStrings.connectionDoesNotFit;
      }
    }
  }
  return null;
}
