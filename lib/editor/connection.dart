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

enum PocketSpacing {
  automatic(null),
  close(25.4 * 9 / 16),
  middle(25.4 * 7 / 8),
  outer(25.4 * 23 / 16),
  custom(null);

  const PocketSpacing(this.millimeters);
  final double? millimeters;

  ({double inset, double farInset, double step, int count}) layout(
    double width,
    double diameter,
    double customStep, {
    required LengthUnit unit,
  }) {
    // Kreg K4/K5 guide pairs B–C, A–B and A–C. Center the pair across the stock.
    const inch = 25.4;
    final wholeMillimeters = unit == LengthUnit.millimeter;
    final narrow = width <= 4 * inch;
    final requestedGap = this == custom
        ? customStep
        : millimeters ??
              (width <= 2 * inch
                  ? close.millimeters!
                  : width <= 3 * inch
                  ? middle.millimeters!
                  : outer.millimeters!);
    final minimumInset = narrow
        ? math.max(diameter / 2, (inch - close.millimeters!) / 2)
        : 5 * inch / 8;
    final first = wholeMillimeters ? minimumInset.ceilToDouble() : minimumInset;
    final last = wholeMillimeters
        ? (width - minimumInset + _contactTolerance).floorToDouble()
        : width - minimumInset;
    final usable = last - first;
    final gap = wholeMillimeters
        ? math.max(diameter.ceilToDouble(), requestedGap.roundToDouble())
        : requestedGap;
    if (usable < 0) {
      return (inset: width / 2, farInset: width / 2, step: gap, count: 0);
    }

    final int intervals;
    final double step;
    if (this == automatic && !narrow) {
      final maxInset = 1.5 * inch, maxStep = 8 * inch;
      intervals = math.max(2, ((width - 2 * maxInset) / maxStep).ceil());
      final inset = math.max(minimumInset, (width - intervals * maxStep) / 2);
      final idealStep = (width - 2 * inset) / intervals;
      step = wholeMillimeters
          ? math.min(
              idealStep.roundToDouble(),
              (usable / intervals).floorToDouble(),
            )
          : idealStep;
    } else {
      final available = (usable / gap).floor();
      intervals = narrow ? math.min(1, available) : available;
      step = gap;
    }
    final length = intervals * step;
    final centered = (width - length) / 2;
    // An odd remainder needs two different edge distances on a 1 mm grid.
    final inset = wholeMillimeters
        ? centered.roundToDouble().clamp(first, last - length)
        : centered;
    return (
      inset: inset,
      farInset: width - inset - length,
      step: step,
      count: intervals + 1,
    );
  }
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
class ConnectionFitting implements FittingChoice {
  const ConnectionFitting._(
    this.kind,
    this.diameter,
    this.length, {
    this.pilot = 0,
    this.maxifix = false,
  });
  const ConnectionFitting.confirmat(
    double diameter,
    double length,
    double pilot,
  ) : this._(ConnectionKind.confirmat, diameter, length, pilot: pilot);
  const ConnectionFitting.screw(double diameter, double length, double pilot)
    : this._(ConnectionKind.woodScrew, diameter, length, pilot: pilot);
  const ConnectionFitting.dowel(double length, {double diameter = 0})
    : this._(ConnectionKind.dowel, diameter, length);
  const ConnectionFitting.cam(
    double diameter,
    double inset, {
    bool maxifix = false,
  }) : this._(ConnectionKind.minifix, diameter, inset, maxifix: maxifix);

  static const screw4x50 = ConnectionFitting.confirmat(4, 50, 3);
  static const screw47x50 = ConnectionFitting.confirmat(4.7, 50, 3.5);
  static const screw5x40 = ConnectionFitting.confirmat(5, 40, 4);
  static const screw5x50 = ConnectionFitting.confirmat(5, 50, 4);
  static const screw5x70 = ConnectionFitting.confirmat(5, 70, 4);
  static const screw7x50 = ConnectionFitting.confirmat(7, 50, 5);
  static const screw7x70 = ConnectionFitting.confirmat(7, 70, 5);
  static const dowel20 = ConnectionFitting.dowel(20);
  static const dowel30 = ConnectionFitting.dowel(30);
  static const dowel40 = ConnectionFitting.dowel(40);
  static const dowel50 = ConnectionFitting.dowel(50);
  static const dowel60 = ConnectionFitting.dowel(60);
  static const mini24 = ConnectionFitting.cam(15, 24);
  static const mini34 = ConnectionFitting.cam(15, 34);
  static const maxi35 = ConnectionFitting.cam(35, 35, maxifix: true);
  static const pocket = ConnectionFitting._(ConnectionKind.pocket, 9.525, 0);
  static const woodScrew = ConnectionFitting.screw(4.5, 50, 3);

  static const values = [
    screw4x50,
    screw47x50,
    screw5x40,
    screw5x50,
    screw5x70,
    screw7x50,
    screw7x70,
    dowel20,
    dowel30,
    dowel40,
    dowel50,
    dowel60,
    mini24,
    mini34,
    maxi35,
    pocket,
    ConnectionFitting.screw(3.5, 25, 2.5),
    ConnectionFitting.screw(4, 35, 3),
    woodScrew,
    ConnectionFitting.screw(5, 70, 3.5),
    ConnectionFitting.screw(5, 80, 3.5),
    ConnectionFitting.screw(6, 100, 4),
    ConnectionFitting.screw(6, 120, 4),
    ConnectionFitting.screw(6, 140, 4),
  ];
  @override
  final ConnectionKind kind;
  final double diameter, length, pilot;
  final bool maxifix;
  @override
  bool operator ==(Object other) =>
      other is ConnectionFitting &&
      other.kind == kind &&
      other.diameter == diameter &&
      other.length == length &&
      other.pilot == pilot &&
      other.maxifix == maxifix;
  @override
  int get hashCode => Object.hash(kind, diameter, length, pilot, maxifix);

  String get familyLabel => maxifix ? 'Maxifix' : kind.label;
  @override
  String get sizeLabel {
    final units = LengthUnit.millimeter;
    final d = units.format(diameter), l = units.format(length);
    return switch (kind) {
      ConnectionKind.dowel when diameter == 0 => '$l ${units.symbol}',
      ConnectionKind.dowel ||
      ConnectionKind.confirmat ||
      ConnectionKind.woodScrew => '$d × $l ${units.symbol}',
      ConnectionKind.minifix => '$familyLabel Ø$d · $l ${units.symbol}',
      _ => kind.label,
    };
  }

  @override
  String get label => switch (kind) {
    ConnectionKind.dowel ||
    ConnectionKind.confirmat ||
    ConnectionKind.woodScrew => '${kind.label} $sizeLabel',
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

Iterable<PanelDrill> collidingDrills(Beam part, DrillLayout additions) sync* {
  final incoming = [
    for (final h in additions.faces) ...h.drills(part.size),
    for (final h in additions.edges) ...h.drills(part.size),
  ];
  for (final existing in [
    for (final h in part.holes) ...h.drills(part.size),
    for (final h in part.edgeHoles) ...h.drills(part.size),
  ]) {
    if (incoming.any(existing.intersects)) yield existing;
  }
}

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
      if (drill.angled &&
          drill.face == (end ? 1 : 0) &&
          cut.y == 0 &&
          cut.z == 0) {
        continue;
      }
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
