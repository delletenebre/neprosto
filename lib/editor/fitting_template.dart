part of 'model.dart';

enum MountSurface {
  face,
  edge;

  String get label =>
      this == face ? editorStrings.fittingFace : editorStrings.fittingEdge;
  static MountSurface of(int faceIndex) => faceIndex < 4 ? edge : face;
}

class FittingBore {
  const FittingBore(
    this.surface,
    this.x,
    this.y,
    this.diameter, {
    this.depth,
    this.through = false,
  });
  final MountSurface surface;
  final double x, y, diameter;
  // A blind bore with no override inherits the template's common depth.
  final double? depth;
  final bool through;
  Map<String, Object> toJson() => {
    'surface': surface.name,
    'x': x,
    'y': y,
    'diameter': diameter,
    'depth': ?depth,
    if (through) 'through': true,
  };
  factory FittingBore.fromJson(Map j) => FittingBore(
    MountSurface.values.byName(j['surface'] as String),
    (j['x'] as num).toDouble(),
    (j['y'] as num).toDouble(),
    (j['diameter'] as num).toDouble(),
    depth: (j['depth'] as num?)?.toDouble(),
    through: j['through'] == true,
  );
}

class FittingTemplate implements FittingChoice {
  const FittingTemplate(
    this.id,
    this.label,
    this.width,
    this.height,
    this.bores, {
    this.depth,
  });
  final String id;
  @override
  final String label;
  final double width, height;
  final double? depth;
  final List<FittingBore> bores;
  @override
  ConnectionKind get kind => ConnectionKind.saved;
  @override
  String get sizeLabel => label;
  Set<MountSurface> get surfaces => bores.map((h) => h.surface).toSet();
  bool get needsDepth =>
      depth == null && bores.any((h) => !h.through && h.depth == null);

  String? get issue {
    bool positive(double v) => v.isFinite && v >= .001 && v <= 1e8;
    if (label.trim().isEmpty ||
        !positive(width) ||
        !positive(height) ||
        depth != null && !positive(depth!) ||
        bores.isEmpty) {
      return editorStrings.fittingInvalid;
    }
    for (final (i, h) in bores.indexed) {
      if (!h.x.isFinite ||
          !h.y.isFinite ||
          h.x.abs() > 1e8 ||
          h.y.abs() > 1e8 ||
          !positive(h.diameter) ||
          h.depth != null && !positive(h.depth!)) {
        return editorStrings.fittingInvalid;
      }
      for (final other in bores.take(i).where((b) => b.surface == h.surface)) {
        final dx = other.x - h.x,
            dy = other.y - h.y,
            r = (other.diameter + h.diameter) / 2;
        if (dx * dx + dy * dy < r * r) return editorStrings.boreCollision;
      }
    }
    return null;
  }

  // Camar 807 02 Z1 IN, catalogue drawing 347. The 10.5 mm dimension
  // describes the projecting pin. The user specifies the blind drilling depth.
  static const camar = FittingTemplate(
    'camar-807-02-in',
    'Camar 807.02 Z1 IN',
    60,
    80,
    [
      FittingBore(MountSurface.face, 20, 8, 10),
      FittingBore(MountSurface.face, 52, 8, 10),
      FittingBore(MountSurface.face, 20, 72, 10),
      FittingBore(MountSurface.face, 52, 72, 10),
    ],
  );

  Map<String, Object> toJson() => {
    'id': id,
    'name': label,
    'width': width,
    'height': height,
    'depth': ?depth,
    'bores': [for (final b in bores) b.toJson()],
  };
  factory FittingTemplate.fromJson(Map j) => FittingTemplate(
    j['id'] as String,
    j['name'] as String,
    (j['width'] as num).toDouble(),
    (j['height'] as num).toDouble(),
    List.unmodifiable(
      (j['bores'] as List).map((b) => FittingBore.fromJson(b as Map)),
    ),
    depth: (j['depth'] as num?)?.toDouble(),
  );

  DrillLayout layout(
    Beam b,
    int side,
    Vector3 origin,
    Vector3 horizontal,
    Vector3 vertical,
  ) {
    if (needsDepth) throw StateError(editorStrings.fittingDepthNeeded);
    final result = (faces: <PanelHole>[], edges: <EdgeHole>[]);
    final p = _stockPoint(b, origin);
    final datum = side >= 4
        ? (u: p.x, v: p.y)
        : (u: side < 2 ? p.y : p.x, v: p.z);
    for (final hole in bores.where((h) => h.surface == MountSurface.of(side))) {
      _addBore(
        result,
        b,
        side,
        origin + horizontal * hole.x + vertical * hole.y,
        hole.diameter,
        hole.through ? null : hole.depth ?? depth,
        EdgeHoleKind.savedFitting,
        name: label,
        datum: datum,
      );
    }
    return result;
  }
}

class FittingLibrary {
  FittingLibrary({
    this.persist,
    List<FittingTemplate> templates = const [FittingTemplate.camar],
  }) : templates = List.unmodifiable(templates);
  static const storageKey = 'fitting-library-v1';
  final Future<void> Function(String value)? persist;
  List<FittingTemplate> templates;
  static List<FittingTemplate> decode(String? value) {
    if (value == null) return const [FittingTemplate.camar];
    final result = <FittingTemplate>[];
    for (final j in jsonDecode(value) as List) {
      final t = FittingTemplate.fromJson(j as Map);
      if (t.id.isEmpty ||
          t.issue != null ||
          result.any((old) => old.id == t.id)) {
        throw FormatException(editorStrings.fittingInvalid);
      }
      result.add(t);
    }
    return result;
  }

  Future<void> replace(List<FittingTemplate> next) async {
    final snapshot = List<FittingTemplate>.unmodifiable(next);
    await persist?.call(jsonEncode([for (final t in snapshot) t.toJson()]));
    templates = snapshot;
  }
}
