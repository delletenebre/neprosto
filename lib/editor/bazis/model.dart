import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:vector_math/vector_math_64.dart' show Matrix3, Quaternion;

import '../../l10n/strings.dart';
import '../model.dart';
import '../part_finish.dart';
import 'binary.dart';

part 'import.dart';

Vector3 _toBazis(Vector3 v) => Vector3(v.x, v.z, -v.y);
Vector3 _fromBazis(Vector3 v) => Vector3(v.x, -v.z, v.y);

BField _transform(Vector3 position, Matrix3 rotation) {
  final q = Quaternion.fromRotation(rotation);
  return BField('Trans', [
    BField('X', position.x),
    BField('Y', position.y),
    BField('Z', position.z),
    BField('Rx', q.x),
    BField('Ry', q.y),
    BField('Rz', q.z),
    BField('Rw', q.w),
  ]);
}

Uint8List _contour(List<Offset> vertices, {bool closed = true}) {
  final count = closed ? vertices.length : vertices.length - 1;
  final data = ByteData(4 + count * 33)..setUint32(0, count, Endian.little);
  for (var i = 0; i < count; i++) {
    final a = vertices[i], b = vertices[(i + 1) % vertices.length];
    var p = 4 + i * 33;
    data.setUint8(p++, 16);
    for (final coord in [a.dx, a.dy, b.dx, b.dy]) {
      data.setFloat64(p, coord, Endian.little);
      p += 8;
    }
  }
  return data.buffer.asUint8List();
}

const _edgeOrder = [
  PanelEdge.near,
  PanelEdge.end,
  PanelEdge.far,
  PanelEdge.start,
];
const _byte = 3;
const _empty = <BField>[];

/// Fields and transforms match model files saved by BAZIS 2022.12.21.
({Uint8List bytes, int omitted}) encodeBazis(
  Project project, {
  Uint8List? thumbnail,
}) {
  var nextId = 106;
  var omitted = project.dimensions.length + project.groupDoors.length;
  final room = project.workspaceSize;
  final shift = Vector3(0, 0, room?.y ?? 0);
  final rootObjects = <BField>[];
  final groups = <int, List<BField>>{};
  final drillDefinitions = <BField>[];
  for (final b in project.beams) {
    var objects = rootObjects;
    for (final group in b.groupPath) {
      final parent = objects;
      objects = groups.putIfAbsent(group, () {
        final children = <BField>[];
        parent.add(
          BField('Obj', [
            const BField('Type', 1005),
            BField('ID', nextId++),
            BField('Name', project.groupName(group)),
            _transform(Vector3.zero(), Matrix3.identity()),
            BField('Objs', children),
          ]),
        );
        return children;
      });
    }
    final position = _toBazis(b.origin) + shift;
    final rotation = Matrix3.columns(
      _toBazis(b.along),
      _toBazis(b.across),
      _toBazis(b.up),
    );
    final material =
        b.materialName ?? '${b.finish.texture.label} ${hexColor(b.finish.rgb)}';
    final a = b.startCut.y / 2, e = b.endCut.y / 2, l = b.size.x, w = b.size.y;
    final tape = b.banding;
    final panelId = nextId++;
    objects.add(
      BField('Obj', [
        const BField('Type', 4002),
        BField('Name', b.name),
        BField('ID', panelId),
        _transform(position, rotation),
        BField('Mat', material), BField('Thick', b.size.z),
        const BField('TexDir', 1, _byte),
        BField(
          'Contour',
          _contour([
            Offset(-a, 0),
            Offset(l - e, 0),
            Offset(l + e, w),
            Offset(a, w),
          ]),
        ),
        if (tape.edges.isNotEmpty)
          BField('Butts', [
            for (final edge in tape.edges)
              BField('Butt', [
                BField(
                  'Mat',
                  '${editorStrings.edgeBanding} ${hexColor(tape.rgb)}',
                ),
                BField('Thick', tape.thickness),
                BField('Width', tape.width ?? b.size.z),
                BField('Elem', _edgeOrder.indexOf(edge), _byte),
                BField('Sign', mm(tape.thickness)),
                const BField('Overhung', 0.0),
                const BField('Allowance', 0.0),
                const BField('Clip', false),
              ]),
          ]),
        if (b.rabbets.isNotEmpty)
          BField('Cuts', [
            for (final item in b.rabbets.entries)
              _rabbetCut(b, item.key, item.value),
          ]),
        // Non-native finish categories are kept alongside the editable material.
        BField('NeProStoTexture', b.finish.texture.name),
        BField('NeProStoRGB', b.finish.rgb),
      ]),
    );
    if (b.startCut.z != 0 || b.endCut.z != 0) omitted++;
    if (b.hinge != null) omitted++;
    final drills = [
      for (final hole in b.holes) ...hole.drills(b.size),
      for (final hole in b.edgeHoles) ...hole.drills(b.size),
    ];
    if (drills.isNotEmpty) {
      // BAZIS applies drilling from the Holes collection of a fastener.
      // Each definition uses the axes of its panel and has no hardware mesh.
      final fastId = nextId++;
      final holes = <BField>[];
      for (final drill in drills) {
        final dir = (drill.stop - drill.entry).normalized();
        holes.add(
          BField('Hole', [
            BField('X', drill.entry.x),
            BField('Y', drill.entry.y),
            BField('Z', drill.entry.z),
            BField('DirX', dir.x),
            BField('DirY', dir.y),
            BField('DirZ', dir.z),
            BField('Radius', drill.diameter / 2),
            BField('Depth', drill.depth),
            BField('DrillMode', drill.through ? 1 : 2, _byte),
          ]),
        );
      }
      drillDefinitions.add(
        BField('F$fastId', [
          BField('Name', editorStrings.customDrill),
          BField('FastID', fastId),
          const BField('DatumMode', 1, _byte),
          const BField('ParamOffset', 0.0),
          const BField('ParData', _empty),
          const BField('Color', 0, _byte),
          const BField('MinX', 0.0),
          const BField('MinY', 0.0),
          const BField('MinZ', 0.0),
          BField('MaxX', b.size.x),
          BField('MaxY', b.size.y),
          BField('MaxZ', b.size.z),
          BField('Holes', holes),
        ]),
      );
      objects.add(
        BField('Obj', [
          const BField('Type', 3001),
          BField('Name', editorStrings.customDrill),
          BField('ID', nextId++),
          _transform(position, rotation),
          const BField('Params', _empty),
          BField('FastID', fastId),
          const BField('SalonType', 0, _byte),
          BField('NeProStoPanel', panelId),
        ]),
      );
    }
  }
  final model = BField('Model', [
    if (room != null)
      BField('Obj', [
        const BField('Type', 1001),
        const BField('ID', 105),
        const BField('Name', 'Габаритная рамка'),
        const BField('Color', 65280),
        BField('Width', room.x),
        BField('Height', room.z),
        BField('Depth', room.y),
        const BField('GridSize', 0.0),
        const BField('LDistance', 200.0),
      ]),
    ...rootObjects,
  ]);
  final header = BField('Header', [
    const BField('Version', 14, _byte),
    if (thumbnail != null) BField('Thumbnail', thumbnail),
    BField('Article', [
      BField('Name', project.name),
      const BField('ID', 5, _byte),
      const BField('Furniture', true),
      const BField('FileType', 1, _byte),
      const BField('ExtraInfo', _empty),
      const BField('RotationList', _empty),
    ]),
  ]);
  final document = BField('Document', [
    const BField('VersionMajor', 11, _byte),
    const BField('VersionMinor', 14, _byte),
    BField('FurnList', drillDefinitions),
    model,
    BField('ModelParams', [BField('Name', project.name)]),
    const BField('Camera', [BField('AngleX', 20.0), BField('AngleY', -30.0)]),
  ]);
  return (bytes: writeB3d(header, document), omitted: omitted);
}

BField _rabbetCut(Beam b, RabbetEdge edge, Rabbet cut) {
  final y = edge.right ? b.size.y - cut.width : 0.0;
  final z = edge.top ? b.size.z - cut.depth : 0.0;
  final reach = b.startCut.y.abs() + b.endCut.y.abs() + 1;
  return BField('Cut', [
    BField('Name', edge.label),
    const BField('Elem', -1),
    const BField('Thickness', 0.0),
    BField(
      'Contour',
      _contour([
        Offset(y, z),
        Offset(y + cut.width, z),
        Offset(y + cut.width, z + cut.depth),
        Offset(y, z + cut.depth),
      ]),
    ),
    BField(
      'Trajectory',
      _contour([Offset(-reach, 0), Offset(b.size.x + reach, 0)], closed: false),
    ),
    const BField('Front', false),
  ]);
}
