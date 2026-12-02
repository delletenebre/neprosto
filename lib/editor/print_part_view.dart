import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'model.dart';
import 'print_drilling.dart';

/// An outside view of the actual machined profile. U always increases right.
bool printVUp(int face) => face == 1 || face == 2 || face == 5;

pw.Widget printPartView({
  required Beam part,
  required int face,
  required PdfFont font,
  required LengthUnit unit,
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
    for (final b in bores) b.center,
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
      final width = math.max(1.0, size.x - 112);
      final available = math.max(1.0, size.y - (datum == null ? 62 : 130));
      final scale = math.min(width / bounds.width, available / bounds.height);
      // Give thin edges room for centre marks and leaders on drilling sheets.
      final sx = datum == null
          ? scale
          : math.max(scale, width * .32 / bounds.width);
      final sy = datum == null
          ? scale
          : math.max(scale, available * .32 / bounds.height);
      final cx = size.x / 2 + 14, cy = size.y / 2 + (datum == null ? 5 : -12);
      Offset at(Offset p) => Offset(
        cx + (p.dx - bounds.center.dx) * sx,
        cy + (printVUp(face) ? 1 : -1) * (p.dy - bounds.center.dy) * sy,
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

      final origin = at(Offset.zero), end = at(Offset(length, height));
      final bottom = cy - bounds.height * sy / 2;
      final left = cx - bounds.width * sx / 2;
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
        unit.formatStockLength(length),
        Offset((origin.dx + end.dx) / 2, dimY - 14),
      );
      for (final y in [origin.dy, end.dy]) {
        line(Offset(left - 2, y), Offset(dimX - 3, y));
        line(Offset(dimX - 2, y - 3), Offset(dimX + 2, y + 3));
      }
      line(Offset(dimX, origin.dy), Offset(dimX, end.dy));
      final verticalValue = unit.formatStockLength(height);
      text(
        verticalValue,
        Offset(
          dimX - 5 - font.stringMetrics(verticalValue).width * 6.5,
          (origin.dy + end.dy) / 2 - 4,
        ),
      );

      if (datum != null) {
        final zero = at(datum);
        canvas
          ..setStrokeColor(guide)
          ..setLineWidth(.5)
          ..setLineDashPattern([3, 3]);
        for (final bore in bores) {
          final p = at(bore.center);
          line(zero, Offset(p.dx, zero.dy));
          line(Offset(p.dx, zero.dy), p);
        }
        canvas.setLineDashPattern();
      }
      for (final (i, bore) in bores.indexed) {
        final p = at(bore.center);
        final pilot = bore.pilotTip;
        final inclinedX =
            pilot != null && (pilot.dx - bore.center.dx).abs() > 1e-6;
        final rx = math.max(
          2.0,
          bore.diameter * sx / 2 / (inclinedX ? math.sin(pocketAngle) : 1),
        );
        final ry = math.max(
          2.0,
          bore.diameter *
              sy /
              2 /
              (pilot != null && !inclinedX ? math.sin(pocketAngle) : 1),
        );
        canvas
          ..setStrokeColor(ink)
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
        if (datum != null) {
          final callout = Offset(
            size.x / 2 + width * ((i + .5) / bores.length - .5),
            cy + bounds.height * sy / 2 + 24,
          );
          canvas
            ..setStrokeColor(guide)
            ..setLineWidth(.65);
          line(p.translate(0, ry), callout.translate(0, -9));
          canvas
            ..setStrokeColor(ink)
            ..setFillColor(PdfColors.white)
            ..drawEllipse(callout.dx, callout.dy, 9, 9)
            ..fillAndStrokePath();
          text('${firstNumber + i}', callout.translate(0, -4), height: 13);
          final delta = bore.center - datum;
          text('U ${unit.format(delta.dx)}', callout.translate(0, 27));
          text('V ${unit.format(delta.dy)}', callout.translate(0, 12));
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
