import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../l10n/app_localizations.dart';
import 'drawing_text.dart';
import 'exploded_annotations.dart';

Future<Uint8List> explodedDrawingPdf({
  required PdfPageFormat format,
  required Uint8List image,
  required String projectName,
  required AppLocalizations strings,
  required List<ExplodedPartGroup> legend,
  required bool dimensions,
  required double amount,
}) async {
  final font = pw.Font.ttf(await rootBundle.load(drawingFontAsset));
  final fallback = pw.Font.ttf(
    await rootBundle.load('assets/print/Roboto-Regular.ttf'),
  );
  final title = '$projectName · ${strings.explodedView}';
  final doc = pw.Document(
    title: title,
    theme: pw.ThemeData.withFont(base: font, fontFallback: [fallback]),
  );
  final margins = pw.EdgeInsets.fromLTRB(
    math.max(24, format.marginLeft),
    math.max(24, format.marginTop),
    math.max(24, format.marginRight),
    math.max(24, format.marginBottom),
  );
  final width = format.width - margins.horizontal;
  final listWidth = legend.isEmpty ? 0.0 : math.min(210.0, width * .36);
  final drawingWidth = width - listWidth - (legend.isEmpty ? 0 : 14);
  const headerHeight = 40.0;
  final drawing = pw.MemoryImage(image);
  // Keep the same view beside the list on every sheet when rows continue.
  doc.addPage(
    pw.MultiPage(
      maxPages: legend.length + 2,
      pageTheme: pw.PageTheme(
        pageFormat: format,
        margin: margins,
        buildBackground: (_) => pw.Align(
          alignment: pw.Alignment.centerLeft,
          child: pw.Padding(
            padding: const pw.EdgeInsets.only(top: headerHeight),
            child: pw.SizedBox(
              width: drawingWidth,
              child: pw.Center(
                child: pw.Image(drawing, fit: pw.BoxFit.contain),
              ),
            ),
          ),
        ),
      ),
      header: (_) => pw.SizedBox(
        height: headerHeight,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Text(
                    title,
                    maxLines: 1,
                    style: const pw.TextStyle(fontSize: 18),
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Text(
                  '${strings.explosionSpacing} · ${(amount * 100).round()}%',
                  style: const pw.TextStyle(fontSize: 12),
                ),
              ],
            ),
            pw.Divider(color: PdfColors.grey600, thickness: .6),
          ],
        ),
      ),
      build: (_) => [
        if (legend.isEmpty) pw.SizedBox(height: 1),
        for (final group in legend)
          pw.Padding(
            padding: pw.EdgeInsets.only(left: width - listWidth),
            child: pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 4),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(color: PdfColors.grey400, width: .4),
                ),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Container(
                    constraints: const pw.BoxConstraints(minWidth: 16),
                    child: pw.Text(group.code),
                  ),
                  pw.SizedBox(width: 4),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(group.name),
                        if (dimensions)
                          pw.Text(
                            group.dimensions,
                            style: const pw.TextStyle(
                              fontSize: 10,
                              color: PdfColors.grey700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 5),
                  pw.Text(strings.pieceCount(group.ids.length)),
                ],
              ),
            ),
          ),
      ],
    ),
  );
  return doc.save();
}
