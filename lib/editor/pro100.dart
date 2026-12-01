import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../l10n/strings.dart';
import 'model.dart';
import 'part_finish.dart';
import 'pro100_envelope.dart';

// PRO100 uses the same Version700 class stream in documents and library
// selections. PSTS carries a room, PSTO begins directly with a part count.
const _version = 'Version700';
// Registered Version700 class names for document and element properties.
const _propertyClass = '8D3556197C43';
const _edgeKey = '.neprosto.edges';
const _little = Endian.little;

class _Out {
  final bytes = BytesBuilder(copy: false);
  void byte(int n) => bytes.addByte(n);
  void zeros(int n) => bytes.add(Uint8List(n));
  void int32(int n) =>
      bytes.add((ByteData(4)..setInt32(0, n, _little)).buffer.asUint8List());
  void real(double n) =>
      bytes.add((ByteData(8)..setFloat64(0, n, _little)).buffer.asUint8List());
  void string(String s) {
    final data = utf8.encode(s);
    int32(data.length);
    bytes.add(data);
  }

  void matrix(List<double> values) => values.forEach(real);
}

class _In {
  _In(this.bytes) : data = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData data;
  int pos = 0;
  bool legacyShapes = false;
  Never invalid() => throw const FormatException('PRO100');
  int take(int n) {
    if (n < 0 || n > bytes.length - pos) invalid();
    final start = pos;
    pos += n;
    return start;
  }

  int byte() => data.getUint8(take(1));
  int int32() => data.getInt32(take(4), _little);
  double real() {
    final value = data.getFloat64(take(8), _little);
    if (!value.isFinite || value.abs() > 1e12) invalid();
    return value;
  }

  int count(int max) {
    final n = int32();
    if (n < 0 || n > max) invalid();
    return n;
  }

  String string() {
    final length = count(1024 * 1024);
    final raw = Uint8List.sublistView(bytes, take(length), pos);
    try {
      return utf8.decode(raw);
    } on FormatException {
      // Older Russian installations store short strings in the Windows code page.
      return String.fromCharCodes(
        raw.map(
          (b) => switch (b) {
            >= 0xc0 => 0x410 + b - 0xc0,
            0xa8 => 0x401,
            0xb8 => 0x451,
            _ => b,
          },
        ),
      );
    }
  }

  void expect(String value) {
    if (string() != value) invalid();
  }
}

const List<double> _identity = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];

void _properties(
  _Out w,
  String name,
  int kind,
  Map<String, String> properties,
  math.Random random,
) {
  w.string(name);
  w.byte(1);
  w.byte(kind);
  w.byte(1);
  w.int32(-1);
  w.zeros(26);
  for (var i = 0; i < 3; i++) {
    w.real(1e7);
  }
  w.zeros(11);
  // Native entity and revision identifiers.
  w.bytes.add(List.generate(32, (_) => random.nextInt(256)));
  w.zeros(24);
  w.string(_propertyClass);
  w.int32(properties.length);
  for (final entry in properties.entries) {
    w.string(entry.key);
    w.byte(1);
    w.string(entry.value);
    w.byte(1);
  }
  w.byte(0);
  w.int32(-1);
}

({String name, Map<String, String> properties}) _readProperties(_In r) {
  final name = r.string();
  final hasName = r.byte() != 0;
  r.take(61);
  r.string(); // Optional path of the source library item.
  r.take(58);
  r.expect(_propertyClass);
  final count = r.count(65536);
  final props = <String, String>{};
  for (var i = 0; i < count; i++) {
    final key = r.string();
    r.byte();
    props[key] = r.string();
    r.byte();
  }
  r.take(r.legacyShapes ? 1 : 5);
  return (name: hasName ? name : '', properties: props);
}

Vector3 _toPro(Vector3 v) => Vector3(v.x, v.z, -v.y);
Vector3 _fromPro(Vector3 v) => Vector3(v.x, -v.z, v.y);

void _writePart(
  _Out w,
  Beam b,
  double depth,
  math.Random random, {
  required bool scene,
}) {
  w.string('TFlatShape');
  final edges = b.banding.edges;
  final mask = edges.fold(0, (n, e) => n | (1 << e.index));
  _properties(w, b.name, 4, {if (mask != 0) _edgeKey: mask.toString()}, random);
  if (scene) w.int32(0);
  // The cutting list measures length along the shape's local Y axis.
  final axes = [-_toPro(b.across), _toPro(b.along), _toPro(b.up)];
  final center =
      _toPro(
        b.origin +
            b.along * (b.size.x / 2) +
            b.across * (b.size.y / 2) +
            b.up * (b.size.z / 2),
      ) +
      Vector3(0, 0, depth);
  final extent = List.generate(
    3,
    (i) =>
        (axes[0][i].abs() * b.size.y +
            axes[1][i].abs() * b.size.x +
            axes[2][i].abs() * b.size.z) /
        2,
  );
  for (final sign in [-1, 1]) {
    for (var i = 0; i < 3; i++) {
      w.real((center[i] + sign * extent[i]) * 10);
    }
  }
  w.zeros(11);
  w.byte(1);
  w.zeros(14);
  w.int32(edges.where((e) => !e.alongWidth).length);
  w.int32(edges.where((e) => e.alongWidth).length);
  w.matrix(_identity);
  w.byte(0);
  for (var i = 0; i < 3; i++) {
    w.real(axes[0][i] * 5000);
    w.real(axes[1][i] * 5000);
    w.real(axes[2][i] * 10000);
    w.real(center[i] * 10);
  }
  w.matrix([0, 0, 0, 1]);
  w.zeros(2);
  w.string('CShape');
  w.int32(1);
  w.string('TClosedShape');
  w.int32(4);
  for (final p in [
    (0.0, 0.0),
    (0.0, b.size.x),
    (b.size.y, b.size.x),
    (b.size.y, 0.0),
  ]) {
    w.real(p.$1);
    w.real(p.$2);
    w.zeros(scene ? 3 : 2);
  }
  w.real(b.size.z / 1000);
}

void _room(_Out w, Vector3 size, int count) {
  w.zeros(24);
  for (final n in [size.x, size.z, size.y]) {
    w.real(n * 10);
  }
  w.string('TRoom');
  w.zeros(72);
  for (var i = 0; i < 6; i++) {
    w.matrix(_identity);
    w.zeros(2);
  }
  w.string('TProjectInfo');
  w.zeros(28);
  w.string('TPriceInfo');
  w.zeros(13);
  w.int32(0);
  w.int32(-1);
  w.zeros(4 * count);
  w.int32(0);
  w.int32(1);
  w.string('dimensions.layer');
  w.int32(7);
  for (final c in 'Layer 1'.codeUnits) {
    w.byte(c);
    w.byte(0);
  }
  w.int32(1);
  w.zeros(61);
}

Uint8List encodePro100(Project project, {bool selection = false}) {
  final w = _Out();
  final random = math.Random.secure();
  final size =
      project.workspaceSize ??
      project.partBounds?.high ??
      Vector3(3000, 3000, 2500);
  final room = Vector3(
    math.max(1, size.x),
    math.max(1, size.y),
    math.max(1, size.z),
  );
  w.bytes.add(ascii.encode(selection ? 'PSTO' : 'NENCPSTS'));
  w.string(_version);
  if (!selection) {
    w.zeros(5);
    w.string('__$_propertyClass');
    w.zeros(8);
    w.int32(-1);
    _properties(w, project.name, 0, {}, random);
    w.int32(0);
  }
  w.int32(project.beams.length);
  for (final beam in project.beams) {
    _writePart(w, beam, room.y, random, scene: !selection);
  }
  if (selection) {
    w.zeros(4 * project.beams.length);
  } else {
    _room(w, room, project.beams.length);
  }
  return w.bytes.takeBytes();
}

Beam? _readPart(_In r, int id, {required bool extended}) {
  final attrs = _readProperties(r);
  if (extended) r.take(4);
  r.take(6 * 8 + 26);
  final lengthEdges = r.count(2), widthEdges = r.count(2);
  if (!r.legacyShapes) r.take(129);
  final m = List.generate(16, (_) => r.real());
  var contours = 1;
  if (!r.legacyShapes) {
    r.take(2);
    r.expect('CShape');
    contours = r.count(65536);
  }
  var rectangle = contours == 1;
  final points = <(double, double)>[];
  for (var i = 0; i < contours; i++) {
    r.expect('TClosedShape');
    final n = r.count(1000000);
    rectangle = rectangle && n == 4;
    for (var j = 0; j < n; j++) {
      final x = r.real(), y = r.real();
      if (rectangle) points.add((x, y));
      final extraFlag = extended || r.legacyShapes;
      final flags = r.take(extraFlag ? 3 : 2);
      final segment = r.data.getUint8(r.pos - 1);
      switch (segment) {
        case 0: // Line.
          break;
        case 1: // Two Bezier control points.
          r.take(32);
        case 2: // Arc angle and direction.
          r.take(9);
        default:
          r.invalid();
      }
      if (segment != 0 || r.data.getUint16(flags, _little) != 0) {
        rectangle = false;
      }
    }
  }
  final thickness = r.real();
  if (!rectangle || points.length != 4) return null;
  final xs = points.map((p) => p.$1), ys = points.map((p) => p.$2);
  final left = xs.reduce(math.min), right = xs.reduce(math.max);
  final bottom = ys.reduce(math.min), top = ys.reduce(math.max);
  // Resizing in PRO100 can leave nominally coincident coordinates a few
  // floating-point units apart. Require four distinct, consecutive corners.
  const tolerance = 1e-7;
  if (right - left <= 2 * tolerance || top - bottom <= 2 * tolerance) {
    return null;
  }
  final corners = <int>[];
  for (final (x, y) in points) {
    if (math.min(x - left, right - x) > tolerance ||
        math.min(y - bottom, top - y) > tolerance) {
      return null;
    }
    corners.add(
      (right - x <= tolerance ? 1 : 0) | (top - y <= tolerance ? 2 : 0),
    );
  }
  if (corners.toSet().length != 4) return null;
  for (var i = 0; i < 4; i++) {
    if ((corners[i] ^ corners[(i + 1) % 4]) == 3) return null;
  }
  Vector3 column(int i) => _fromPro(Vector3(m[i], m[4 + i], m[8 + i]));
  final x = column(1), y = -column(0), z = column(2);
  final size = Vector3(
    (top - bottom) * x.length / 5000,
    (right - left) * y.length / 5000,
    thickness.abs() * z.length / 10,
  );
  if (size.storage.any((n) => !n.isFinite || n <= 0 || n > 1e9)) r.invalid();
  x.normalize();
  y.normalize();
  z.normalize();
  if (x.dot(y).abs() > 1e-5 || x.cross(y).dot(z).abs() < .99999) return null;
  final origin =
      column(3) / 10 -
      x * (size.x / 2) -
      y * (size.y / 2) -
      x.cross(y) * (size.z / 2);
  final mask = int.tryParse(attrs.properties[_edgeKey] ?? '');
  Iterable<PanelEdge> bandedPair(PanelEdge first, PanelEdge second, int count) {
    if (count == 0) return const [];
    if (count == 2) return [first, second];
    final secondOnly =
        mask != null &&
        (mask & (1 << first.index)) == 0 &&
        (mask & (1 << second.index)) != 0;
    return [secondOnly ? second : first];
  }

  final edges = {
    ...bandedPair(PanelEdge.near, PanelEdge.far, lengthEdges),
    ...bandedPair(PanelEdge.start, PanelEdge.end, widthEdges),
  };
  final name = attrs.name;
  final finish = FinishPreset.whiteBoard.finish;
  return Beam(
    id,
    name.isEmpty ? Beam.defaultName(id) : name,
    origin,
    size,
    x,
    y,
    finish: finish,
  ).copy(
    banding: edges.isEmpty
        ? const EdgeBanding.none()
        : EdgeBanding(edges: edges, rgb: finish.rgb, thickness: 1),
  );
}

({Project project, int omitted}) decodePro100(
  Uint8List bytes, {
  required String filename,
}) {
  final native = hasPro100Envelope(bytes);
  final r = _In(native ? unpackPro100Envelope(bytes) : bytes);
  String signature() =>
      latin1.decode(Uint8List.sublistView(r.bytes, r.take(4), r.pos));
  var header = signature();
  if (header == 'NENC') header = signature();
  if (header != 'PSTS' && header != 'PSTO') r.invalid();
  final version = r.string();
  r.legacyShapes = version == 'Version600';
  if (!r.legacyShapes && version != _version) r.invalid();
  final library = header == 'PSTO';
  final extended = !library && !native && !r.legacyShapes;
  if (!library) {
    r.take(5);
    r.expect('__$_propertyClass');
    r.take(12);
    _readProperties(r);
    if (extended) r.take(4);
  }
  const maxEntities = 100000;
  final n = r.count(maxEntities);
  final parts = <Beam>[];
  final groups = <int, String>{};
  var nextId = 0, nextGroup = 0, omitted = 0;
  void readEntity(int? group, int depth) {
    if (depth > 64 || ++nextId > maxEntities) r.invalid();
    final type = r.string();
    if (type == 'TGroup') {
      final attrs = _readProperties(r);
      // NeProSto keeps one group per part. Preserve the outer assembly on nesting.
      final groupId = group ?? ++nextGroup;
      if (group == null && attrs.name.isNotEmpty) groups[groupId] = attrs.name;
      final children = r.count(maxEntities - nextId);
      for (var i = 0; i < children; i++) {
        readEntity(groupId, depth + 1);
      }
      return;
    }
    if (type == 'TMeshedShape' && r.legacyShapes) {
      _readProperties(r);
      r.take(6 * 8 + 34 + 16 * 8);
      r.expect('TMesh');
      if (r.int32() != 0) r.invalid();
      r.expect('TMeshData');
      final vertices = r.count(r.bytes.length ~/ 32);
      final triangles = r.count(r.bytes.length ~/ 12);
      if (r.int32() != 0) r.invalid();
      final subsets = r.count(r.bytes.length ~/ 32);
      r.take(vertices * 32 + triangles * 12 + subsets * 32);
      omitted++;
      return;
    }
    if (type != 'TFlatShape') r.invalid();
    final part = _readPart(r, nextId, extended: extended);
    if (part == null) {
      omitted++;
    } else {
      parts.add(group == null ? part : part.copy(group: group));
    }
  }

  for (var i = 0; i < n; i++) {
    readEntity(null, 0);
  }
  Vector3? room;
  if (library) {
    r.take(nextId * 4);
    // Clipboard selections carry world coordinates but omit the room depth.
    if (parts.isNotEmpty) {
      final low = Bounds3.points(parts.expand((b) => b.corners)).low;
      for (var i = 0; i < parts.length; i++) {
        parts[i] = parts[i].copy(origin: parts[i].origin - low);
      }
    }
  } else {
    r.take(24);
    final width = r.real() / 10, height = r.real() / 10, depth = r.real() / 10;
    r.expect('TRoom');
    // Wall records and room settings precede the optional project metadata.
    r.take(72 + 6 * 130);
    if ([width, height, depth].any((v) => v <= 0 || v > 1e9)) r.invalid();
    room = Vector3(width, depth, height);
    for (var i = 0; i < parts.length; i++) {
      parts[i] = parts[i].copy(origin: parts[i].origin + Vector3(0, depth, 0));
    }
  }
  if (omitted > 0 && parts.isEmpty) {
    throw FormatException(editorStrings.bazisNoPanels);
  }
  return (
    project: Project(filename, parts, [], LengthUnit.millimeter, room, groups),
    omitted: omitted,
  );
}
