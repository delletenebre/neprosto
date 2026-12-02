import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'drawing_text.dart';
import 'model.dart';
import 'palette.dart';
import 'parts_workbook.dart' show StockRow, stockShape;
import 'scene.dart';
import 'step.dart';

typedef ExplodedPartGroup = ({
  List<int> ids,
  String code,
  String name,
  String dimensions,
});

List<ExplodedPartGroup> explodedPartGroups(
  Iterable<Beam> parts,
  LengthInput input, {
  Set<int>? includedIds,
}) {
  String code(int index) {
    var result = '';
    for (var n = index + 1; n > 0; n = (n - 1) ~/ 26) {
      result = String.fromCharCode(65 + (n - 1) % 26) + result;
    }
    return result;
  }

  final groups = <Record, List<Beam>>{};
  for (final part in parts) {
    final key = (stockShape(part), part.finish, part.materialName);
    final members = groups.putIfAbsent(key, () => []);
    // Reserve the project-wide letter even when this view omits the part.
    if (!part.hidden &&
        (includedIds == null || includedIds.contains(part.id))) {
      members.add(part);
    }
  }
  final legend = <ExplodedPartGroup>[];
  for (final (index, members) in groups.values.indexed) {
    if (members.isEmpty) continue;
    final first = members.first;
    legend.add((
      ids: [for (final part in members) part.id],
      code: code(index),
      name: members.every((part) => part.name == first.name)
          ? first.name
          : StockRow(members).name,
      dimensions:
          '${[first.size.x, first.size.y, first.size.z].map(input.formatStockLength).join(' × ')} ${input.unit.symbol}',
    ));
  }
  return legend;
}

class ExplodedAnnotations extends CustomPainter {
  const ExplodedAnnotations(
    this.scene,
    this.groups,
    this.colors, {
    required this.codes,
    required this.dimensions,
  });

  final Scene scene;
  final List<ExplodedPartGroup> groups;
  final EditorPalette colors;
  final bool codes, dimensions;

  @override
  void paint(Canvas canvas, Size size) {
    final anchors = <int, ({Offset point, double area})>{};
    final viewport = Offset.zero & size;
    final byId = {
      for (final group in groups)
        for (final id in group.ids) id: group,
    };
    // A broad visible face gives a clearer attachment point than a narrow end.
    for (final face in scene.faces.reversed) {
      final id = face.beam.id;
      if (!byId.containsKey(id)) continue;
      final rect = face.bounds.intersect(viewport);
      final area = rect.width * rect.height;
      if (rect.isEmpty || area <= (anchors[id]?.area ?? 0)) continue;
      if (scene.hit(rect.center)?.beam.id == id) {
        anchors[id] = (point: rect.center, area: area);
      }
    }
    final notes = <({Rect rect, TextPainter text})>[];
    final leader = Paint()
      ..color = colors.muted
      ..strokeWidth = 1;
    for (final entry in byId.entries) {
      final group = entry.value;
      final beam = scene.project.byId[entry.key]!;
      final anchor =
          anchors[entry.key]?.point ??
          scene.camera.project(beam.pointAt(Vector3.all(.5)), size);
      if (!viewport.contains(anchor)) continue;
      final text = TextPainter(
        text: TextSpan(
          style: drawingLettering.copyWith(color: colors.ink, fontSize: 15),
          text: [
            if (codes) group.code,
            if (dimensions) group.dimensions,
          ].join(' · '),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(1, size.width - 16));
      final width = text.width + 10, height = text.height + 4;
      Rect place(Offset p) => Rect.fromLTWH(
        (p.dx - width / 2).clamp(2.0, math.max(2, size.width - width - 2)),
        (p.dy - height / 2).clamp(2.0, math.max(2, size.height - height - 2)),
        width,
        height,
      );
      var rect = place(anchor);
      // Try neighbouring rows and columns before allowing callouts to overlap.
      search:
      for (var ring = 0; ring <= 5; ring++) {
        for (final step in const [
          Offset(0, -1),
          Offset(0, 1),
          Offset(-1, 0),
          Offset(1, 0),
          Offset(-1, -1),
          Offset(1, -1),
          Offset(-1, 1),
          Offset(1, 1),
        ]) {
          final candidate = place(
            anchor +
                Offset(step.dx * (width + 3), step.dy * (height + 3)) *
                    ring.toDouble(),
          );
          if (!notes.any((n) => n.rect.inflate(1).overlaps(candidate))) {
            rect = candidate;
            break search;
          }
          if (ring == 0) break;
        }
      }
      if (!rect.contains(anchor)) {
        canvas.drawLine(anchor, rect.center, leader);
        canvas.drawCircle(anchor, 1.7, leader);
      }
      notes.add((rect: rect, text: text));
    }
    final fill = Paint()..color = colors.paper.withValues(alpha: .95);
    final border = Paint()
      ..color = colors.muted
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7;
    for (final note in notes) {
      final box = RRect.fromRectAndRadius(note.rect, const Radius.circular(4));
      canvas.drawRRect(box, fill);
      canvas.drawRRect(box, border);
      note.text.paint(canvas, note.rect.topLeft + const Offset(5, 2));
      note.text.dispose();
    }
  }

  @override
  bool shouldRepaint(ExplodedAnnotations old) =>
      old.scene != scene ||
      old.groups != groups ||
      old.colors != colors ||
      old.codes != codes ||
      old.dimensions != dimensions;
}
