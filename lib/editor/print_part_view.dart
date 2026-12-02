import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import 'model.dart';
import 'print_drilling.dart';
import 'step.dart';

/// An outside view of the actual machined profile. U always increases right.
bool printVUp(int face) => face == 1 || face == 2 || face == 5;

pw.Widget printPartView({
  required Beam part,
  required int face,
  required PdfFont font,
  required LengthInput input,
  required List<PrintBore> bores,
  Offset? datum,
  int firstNumber = 1,
}) {
  final u = face < 2 ? 1 : 0, v = face < 4 ? 2 : 1;
  final length = part.size[u], height = part.size[v];
  // Convert normalized profile coordinates to millimetres, including mitres.
  Offset project(Vector3 p) {
    final a = part.offsetAt(part.startCut, p.y, p.z);
    final b = part.size.x + part.offsetAt(part.endCut, p.y, p.z);
    final stock = Vector3(
      a + (b - a) * p.x,
      p.y * part.size.y,
      p.z * part.size.z,
    );
    return Offset(stock[u], stock[v]);
  }

  final outlines = [
    for (final surface in part.profileFaces)
      if (surface.face == face) surface.local.map(project).toList(),
  ];
  final points = [
    Offset.zero,
    Offset(length, height),
    ...outlines.expand((p) => p),
    ?datum,
    for (final b in bores) ...[b.center, ?b.pilotTip],
  ];
  final bounds = Rect.fromLTRB(
    points.map((p) => p.dx).reduce(math.min),
    points.map((p) => p.dy).reduce(math.min),
    points.map((p) => p.dx).reduce(math.max),
    points.map((p) => p.dy).reduce(math.max),
  );
  return pw.CustomPaint(
    painter: (canvas, size) {
      const ink = PdfColors.grey900, guide = PdfColors.grey600;
      const accent = PdfColor.fromInt(0xff28556b);
      final lanes = (bores.length + 1) ~/ 2;
      final gutter = datum == null ? 0.0 : 22.0 + 16 * lanes;
      final leftInset = datum == null ? 48.0 : gutter;
      final rightInset = datum == null ? 8.0 : gutter;
      final topInset = datum == null ? 6.0 : gutter;
      final bottomInset = datum == null ? 32.0 : gutter;
      final width = math.max(1.0, size.x - leftInset - rightInset);
      final available = math.max(1.0, size.y - topInset - bottomInset);
      final scale = math.min(width / bounds.width, available / bounds.height);
      final cx = leftInset + width / 2, cy = bottomInset + available / 2;
      Offset at(Offset p) => Offset(
        cx + (p.dx - bounds.center.dx) * scale,
        cy + (printVUp(face) ? 1 : -1) * (p.dy - bounds.center.dy) * scale,
      );
      void line(Offset a, Offset b) {
        canvas
          ..drawLine(a.dx, a.dy, b.dx, b.dy)
          ..strokePath();
      }

      void text(
        String value,
        Offset point, {
        double height = 13,
        PdfColor color = ink,
      }) {
        final w = font.stringMetrics(value).width * height;
        canvas
          ..setFillColor(color)
          ..drawString(font, height, value, point.dx - w / 2, point.dy);
      }

      final fill = PdfColor.fromInt(0xff000000 | part.finish.rgb);
      canvas
        ..setStrokeColor(ink)
        ..setLineWidth(1);
      for (final polygon in outlines) {
        final path = polygon.map(at).toList();
        canvas
          ..setFillColor(
            PdfColor(
              .83 + .17 * fill.red,
              .83 + .17 * fill.green,
              .83 + .17 * fill.blue,
            ),
          )
          ..moveTo(path.first.dx, path.first.dy);
        for (final p in path.skip(1)) {
          canvas.lineTo(p.dx, p.dy);
        }
        canvas.fillAndStrokePath(close: true);
      }

      if (datum == null) {
        final origin = at(Offset.zero), end = at(Offset(length, height));
        final bottom = cy - bounds.height * scale / 2;
        final left = cx - bounds.width * scale / 2;
        final dimY = bottom - 13, dimX = left - 13;
        canvas
          ..setStrokeColor(guide)
          ..setLineWidth(.55);
        for (final x in [origin.dx, end.dx]) {
          line(Offset(x, bottom - 2), Offset(x, dimY - 3));
          line(Offset(x - 2, dimY - 3), Offset(x + 2, dimY + 3));
        }
        line(Offset(origin.dx, dimY), Offset(end.dx, dimY));
        text(
          input.formatStockLength(length),
          Offset((origin.dx + end.dx) / 2, dimY - 14),
        );
        for (final y in [origin.dy, end.dy]) {
          line(Offset(left - 2, y), Offset(dimX - 3, y));
          line(Offset(dimX - 2, y - 3), Offset(dimX + 2, y + 3));
        }
        line(Offset(dimX, origin.dy), Offset(dimX, end.dy));
        final verticalValue = input.formatStockLength(height);
        text(
          verticalValue,
          Offset(
            dimX - 5 - font.stringMetrics(verticalValue).width * 6.5,
            (origin.dy + end.dy) / 2 - 4,
          ),
        );
      } else {
        _boreDimensions(
          canvas,
          font,
          input,
          bores,
          firstNumber,
          datum,
          at,
          Rect.fromCenter(
            center: Offset(cx, cy),
            width: bounds.width * scale,
            height: bounds.height * scale,
          ),
          size,
        );
      }
      for (final (i, bore) in bores.indexed) {
        final p = at(bore.center);
        final pilot = bore.pilotTip;
        final inclinedX =
            pilot != null && (pilot.dx - bore.center.dx).abs() > 1e-6;
        final radius = math.max(2.0, bore.diameter * scale / 2);
        final rx = inclinedX ? radius / math.sin(pocketAngle) : radius;
        final ry = pilot != null && !inclinedX
            ? radius / math.sin(pocketAngle)
            : radius;
        canvas
          ..setStrokeColor(
            datum == null ? ink : boreDimensionColor(firstNumber + i),
          )
          ..setFillColor(PdfColors.white)
          ..setLineWidth(.8)
          ..drawEllipse(p.dx, p.dy, rx, ry)
          ..fillAndStrokePath();
        line(p.translate(-rx - 2, 0), p.translate(rx + 2, 0));
        line(p.translate(0, -ry - 2), p.translate(0, ry + 2));
        if (pilot != null) {
          canvas
            ..setLineDashPattern([4, 2])
            ..setLineWidth(.8);
          line(p, at(pilot));
          canvas.setLineDashPattern();
        }
      }
      if (datum != null) {
        final p = at(datum);
        canvas
          ..setStrokeColor(accent)
          ..setLineWidth(1.4)
          ..drawEllipse(p.dx, p.dy, 5, 5)
          ..strokePath();
        // Axes point in the positive stock directions on both opposing faces.
        final up = printVUp(face) ? 1.0 : -1.0;
        line(p, p.translate(18, 0));
        line(p.translate(18, 0), p.translate(14, 2));
        line(p, p.translate(0, 18 * up));
        line(p.translate(0, 18 * up), p.translate(-2, 14 * up));
        text('0', p.translate(-7, 6), color: accent);
        text('U', p.translate(24, 3), height: 13, color: accent);
        text('V', p.translate(7, up > 0 ? 20 : -20), height: 13, color: accent);
      }
    },
  );
}

const _boreColors = [
  PdfColor.fromInt(0xff215d82),
  PdfColor.fromInt(0xff9a4b24),
  PdfColor.fromInt(0xff30725a),
  PdfColor.fromInt(0xff724771),
  PdfColor.fromInt(0xff735e20),
];

PdfColor boreDimensionColor(int number) =>
    _boreColors[(number - 1) % _boreColors.length];

// Work along each dimension axis in turn. In the V frame, the page is rotated
// 90 degrees so that text reads from the right edge of the sheet.
void _boreDimensions(
  PdfGraphics canvas,
  PdfFont font,
  LengthInput input,
  List<PrintBore> bores,
  int firstNumber,
  Offset datum,
  Offset Function(Offset) at,
  Rect stock,
  PdfPoint size,
) {
  for (final vertical in [false, true]) {
    Offset local(Offset p) => vertical ? Offset(p.dy, -p.dx) : p;
    final zero = local(at(datum));
    final centers = bores.map((b) => local(at(b.center))).toList();
    final box = Rect.fromPoints(local(stock.topLeft), local(stock.bottomRight));
    final bySide = List.generate(bores.length, (i) => i)
      ..sort((i, j) {
        final diff = centers[i].dy.compareTo(centers[j].dy);
        return diff != 0 ? diff : centers[i].dx.compareTo(centers[j].dx);
      });
    canvas.saveContext();
    if (vertical) canvas.setTransform(Matrix4.rotationZ(math.pi / 2));
    void line(double x0, double y0, double x1, double y1) {
      canvas
        ..drawLine(x0, y0, x1, y1)
        ..strokePath();
    }

    // Route each half to its nearest side. The shorter spans sit inside the
    // longer spans, and every label has its own lane even for coincident bores.
    final labels =
        <({String text, double x, double y, double width, PdfColor color})>[];
    final split = bySide.length ~/ 2;
    for (final upper in [false, true]) {
      final side = upper ? bySide.sublist(split) : bySide.sublist(0, split);
      if (side.isEmpty) continue;
      side.sort(
        (i, j) => (centers[i].dx - zero.dx).abs().compareTo(
          (centers[j].dx - zero.dx).abs(),
        ),
      );
      final sign = upper ? 1.0 : -1.0;
      final edge = upper ? box.bottom : box.top;
      double lane(int index) => edge + sign * (21 + 16 * index);
      canvas
        ..setStrokeColor(PdfColors.grey600)
        ..setLineWidth(.45)
        ..setLineDashPattern([2, 2]);
      line(zero.dx, zero.dy, zero.dx, lane(side.length - 1) + sign * 3);
      canvas.setLineDashPattern();
      for (final (index, i) in side.indexed) {
        final end = centers[i], y = lane(index);
        final number = firstNumber + i, color = boreDimensionColor(number);
        canvas
          ..setStrokeColor(color)
          ..setLineWidth(.45)
          ..setLineDashPattern([2, 2]);
        line(end.dx, end.dy, end.dx, y + sign * 3);
        canvas
          ..setLineDashPattern()
          ..setLineWidth(.75);
        line(zero.dx, y, end.dx, y);
        for (final x in {zero.dx, end.dx}) {
          line(x - 1.7, y - 2.7, x + 1.7, y + 2.7);
        }
        final offset = bores[i].center - datum;
        final distance = input.formatDimension(
          vertical ? offset.dy : offset.dx,
        );
        final label = '№$number  $distance';
        const fontSize = 12.0;
        final labelWidth = font.stringMetrics(label).width * fontSize;
        final extent = vertical ? size.y : size.x;
        final minX = box.width >= labelWidth + 6 ? box.left : 0.0;
        final maxX = box.width >= labelWidth + 6 ? box.right : extent;
        final start = math.min(end.dx, zero.dx),
            stop = math.max(end.dx, zero.dx);
        double x = (start + stop - labelWidth) / 2;
        if (stop - start < labelWidth + 6 && box.width > labelWidth + 6) {
          x = stop + 4 + labelWidth < maxX ? stop + 4 : start - 4 - labelWidth;
        }
        x = x
            .clamp(minX + 2, math.max(minX + 2, maxX - labelWidth - 2))
            .toDouble();
        if (x > stop) line(stop, y, x + labelWidth, y);
        if (x + labelWidth < start) line(x, y, start, y);
        labels.add((
          text: label,
          x: x,
          y: y + 3,
          width: labelWidth,
          color: color,
        ));
      }
    }
    // Witness lines from farther lanes may cross an earlier label.
    for (final label in labels) {
      canvas
        ..setFillColor(PdfColors.white)
        ..drawRect(label.x - 1, label.y - 1, label.width + 2, 11)
        ..fillPath()
        ..setFillColor(label.color)
        ..drawString(font, 12, label.text, label.x, label.y);
    }
    canvas.restoreContext();
  }
}
