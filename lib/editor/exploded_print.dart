import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../l10n/app_localizations.dart';
import 'drawing_text.dart';
import 'exploded_annotations.dart';
import 'model.dart';
import 'part_finish.dart';
import 'parts_workbook.dart';
import 'print_drilling.dart';
import 'print_part_view.dart';

Future<Uint8List> explodedDrawingPdf({
  required PdfPageFormat format,
  required Uint8List image,
  required DrawingParts parts,
  required List<ExplodedPartGroup> legend,
  required bool dimensions,
  required double amount,
}) async {
  final font = pw.Font.ttf(await rootBundle.load(drawingFontAsset));
  final fallback = pw.Font.ttf(
    await rootBundle.load('assets/print/Roboto-Regular.ttf'),
  );
  final strings = parts.strings;
  final title = '${parts.project.name} · ${strings.explodedView}';
  final doc = pw.Document(
    title: title,
    theme: pw.ThemeData.withFont(
      base: font,
      fontFallback: [fallback],
    ).copyWith(defaultTextStyle: const pw.TextStyle(fontSize: 14)),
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
  _PartSheets(
    doc,
    parts,
    font,
    pw.PageTheme(pageFormat: format, margin: margins),
    width: width,
    height: format.height - margins.vertical,
  ).add();
  return doc.save();
}

class _PartSheets {
  _PartSheets(
    this.doc,
    this.parts,
    this.font,
    this.theme, {
    required this.width,
    required this.height,
  });
  final pw.Document doc;
  final DrawingParts parts;
  final pw.Font font;
  final pw.PageTheme theme;
  final double width, height;
  AppLocalizations get s => parts.strings;
  LengthUnit get unit => parts.unit;

  pw.Widget heading(String title, String trailing) => pw.Column(
    children: [
      pw.Row(
        children: [
          pw.Expanded(
            child: pw.Text(
              title,
              maxLines: 2,
              style: const pw.TextStyle(fontSize: 20),
            ),
          ),
          pw.SizedBox(width: 10),
          pw.Text(trailing, style: const pw.TextStyle(fontSize: 14)),
        ],
      ),
      pw.Divider(thickness: .7),
    ],
  );

  pw.Widget footer(pw.Context context) => pw.Column(
    children: [
      pw.Divider(color: PdfColors.grey500, thickness: .5),
      pw.Row(
        children: [
          pw.Expanded(child: pw.Text(parts.project.name, maxLines: 1)),
          pw.Text('${s.stockSheet} ${context.pageNumber}'),
        ],
      ),
    ],
  );

  pw.Table table(
    List<String> headings,
    List<List<pw.Widget>> rows,
    List<double> widths,
  ) {
    pw.TableRow row(List<pw.Widget> cells, {bool header = false}) =>
        pw.TableRow(
          repeat: header,
          decoration: pw.BoxDecoration(
            color: header ? PdfColors.grey200 : null,
            border: const pw.Border(
              bottom: pw.BorderSide(width: .4, color: PdfColors.grey500),
            ),
          ),
          children: [
            for (final cell in cells)
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 5,
                ),
                child: cell,
              ),
          ],
        );
    return pw.Table(
      defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
      columnWidths: {
        for (final (i, w) in widths.indexed) i: pw.FlexColumnWidth(w),
      },
      children: [
        row(headings.map((v) => pw.Text(v)).toList(), header: true),
        for (final cells in rows) row(cells),
      ],
    );
  }

  pw.Widget color(Beam b) => pw.Row(
    children: [
      pw.Container(
        width: 14,
        height: 12,
        decoration: pw.BoxDecoration(
          color: PdfColor.fromInt(0xff000000 | b.finish.rgb),
          border: pw.Border.all(width: .5, color: PdfColors.grey600),
        ),
      ),
      pw.SizedBox(width: 5),
      pw.Text(hexColor(b.finish.rgb)),
    ],
  );

  void add() {
    final hardware = parts.hardware.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final total = hardware.fold(0, (n, e) => n + e.value);
    doc.addPage(
      pw.MultiPage(
        pageTheme: theme,
        maxPages: parts.groups.length + hardware.length + 3,
        header: (_) =>
            heading(s.partsList, s.pieceCount(parts.project.beams.length)),
        footer: footer,
        build: (_) => [
          table(
            [
              s.drawingPartCode,
              s.partName,
              s.dimension,
              s.finishColor,
              s.quantityPcs,
            ],
            [
              for (final group in parts.groups)
                [
                  pw.Text(group.code),
                  pw.Text(group.name),
                  pw.Text(group.dimensions),
                  color(parts.project.byId[group.ids.first]!),
                  pw.Text('${group.ids.length}'),
                ],
            ],
            [1.1, 2.6, 2.3, 1.5, 1],
          ),
          pw.NewPage(freeSpace: 75),
          pw.SizedBox(height: 15),
          heading(
            s.drawingHardware,
            '${s.drawingTotal} · ${s.pieceCount(total)}',
          ),
          if (hardware.isNotEmpty)
            table(
              [s.fittingType, s.quantityPcs],
              [
                for (final entry in hardware)
                  [pw.Text(entry.key), pw.Text('${entry.value}')],
              ],
              [7.5, 1],
            ),
        ],
      ),
    );

    for (final group in parts.groups) {
      final part = parts.project.byId[group.ids.first]!;
      final variants = parts.variants(group);
      overview(group, part, variants.keys.first);
      for (final variant in variants.entries) {
        final ids = variant.value;
        final instance = parts.project.byId[ids.first]!;
        for (final entry in drillingSetups(variant.key).entries) {
          final marks = entry.value;
          // Bound the number of leaders and table rows, including on smaller paper.
          final perPage = ((height - 180) / 60).floor().clamp(1, 5);
          for (var i = 0; i < marks.length; i += perPage) {
            drillPage(
              group,
              instance,
              entry.key,
              marks.sublist(i, math.min(i + perPage, marks.length)),
              firstNumber: i + 1,
              ids: ids,
              showIds: variants.length > 1,
            );
          }
        }
      }
    }
  }

  String faceName(int face) => switch (face) {
    4 => s.faceA,
    5 => s.faceB,
    0 => s.startCut,
    1 => s.endCut,
    _ => '${s.fittingEdge} · ${s.widthInitial}${face == 2 ? '−' : '+'}',
  };

  void overview(ExplodedPartGroup group, Beam part, List<PrintBore> marks) {
    int count(int face) => marks.where((m) => m.face == face).length;
    int bestFace(List<int> order) =>
        order.reduce((a, b) => count(b) > count(a) ? b : a);
    final broad = bestFace([4, 5]);
    final edge = part.rabbets.isEmpty ? bestFace([1, 0, 2, 3]) : 1;
    doc.addPage(
      pw.Page(
        pageTheme: theme,
        build: (ctx) {
          pw.Widget view(int face) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Text(faceName(face), style: const pw.TextStyle(fontSize: 15)),
              pw.Expanded(
                child: printPartView(
                  part: part,
                  face: face,
                  font: font.getFont(ctx),
                  unit: unit,
                  bores: [
                    for (final m in marks)
                      if (m.face == face ||
                          m.depth == null && (m.face ^ 1) == face)
                        m,
                  ],
                ),
              ),
            ],
          );
          final dims = [s.length, s.width, s.thickness];
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              heading(
                '${group.code} · ${group.name}',
                s.pieceCount(group.ids.length),
              ),
              pw.Text(
                '${s.partDimensions} · ${group.dimensions}',
                style: const pw.TextStyle(fontSize: 16),
              ),
              pw.SizedBox(height: 12),
              pw.Expanded(
                child: width >= height
                    ? pw.Row(
                        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                        children: [
                          pw.Expanded(flex: 2, child: view(broad)),
                          pw.SizedBox(width: 18),
                          pw.Expanded(child: view(edge)),
                        ],
                      )
                    : pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                        children: [
                          pw.Expanded(child: view(broad)),
                          pw.Expanded(child: view(edge)),
                        ],
                      ),
              ),
              table(
                [...dims.map((v) => '$v, ${unit.symbol}'), s.finishColor],
                [
                  [
                    for (final d in [0, 1, 2])
                      pw.Text(unit.formatStockLength(part.size[d])),
                    color(part),
                  ],
                ],
                [1, 1, 1, 1.3],
              ),
              if (part.bevelled)
                pw.Text(
                  '${s.stockLength} · ${unit.formatStockLength(blankLength(part))} ${unit.symbol}     '
                  '${s.startCut} · ${stockCut(part, false)}     ${s.endCut} · ${stockCut(part, true)}',
                ),
              if (part.rabbets.isNotEmpty)
                pw.Text('${s.rabbetTitle} · ${stockRabbets(part, unit)}'),
              if (part.banding.edges.isNotEmpty)
                pw.Text('${s.edgeBanding} · ${stockBanding(part, unit)}'),
              footer(ctx),
            ],
          );
        },
      ),
    );
  }

  void drillPage(
    ExplodedPartGroup group,
    Beam part,
    BoreSetup setup,
    List<PrintBore> marks, {
    required int firstNumber,
    required List<int> ids,
    required bool showIds,
  }) {
    final face = setup.face, datum = setup.datum;
    final f = unit.format;
    doc.addPage(
      pw.Page(
        pageTheme: theme,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            heading('${group.code} · ${group.name}', s.pieceCount(ids.length)),
            pw.Text(
              [
                s.drawingBores,
                faceName(face),
                if (setup.fitting.isNotEmpty) setup.fitting,
              ].join(' · '),
              style: const pw.TextStyle(fontSize: 17),
            ),
            if (showIds)
              pw.Text('${s.drawingProjectParts} · ${ids.join(', ')}'),
            if (setup.note.isNotEmpty) pw.Text(setup.note),
            pw.Text(
              '${s.drawingUnits} ${unit.symbol} · U — ${face < 2 ? s.width : s.length} · '
              'V — ${face < 4 ? s.thickness : s.width}',
            ),
            pw.Expanded(
              child: printPartView(
                part: part,
                face: face,
                font: font.getFont(ctx),
                unit: unit,
                bores: marks,
                datum: datum,
                firstNumber: firstNumber,
              ),
            ),
            pw.Text(
              '${s.drawingDatumOrigin} · U = ${f(datum.dx)} · V = ${f(datum.dy)} ${unit.symbol}',
              style: const pw.TextStyle(fontSize: 14),
            ),
            pw.SizedBox(height: 5),
            table(
              [
                '№',
                '${s.measureDatum} U',
                '${s.measureDatum} V',
                s.holeDiameter,
                s.rabbetDepth,
              ],
              [
                for (final (i, mark) in marks.indexed)
                  [
                    pw.Text('${firstNumber + i}'),
                    pw.Text(f(mark.center.dx - datum.dx)),
                    pw.Text(f(mark.center.dy - datum.dy)),
                    pw.Text('Ø${f(mark.diameter)}'),
                    pw.Text(
                      mark.depth == null ? s.throughHole : f(mark.depth!),
                    ),
                  ],
              ],
              [.5, 1.5, 1.5, 1, 1.3],
            ),
            footer(ctx),
          ],
        ),
      ),
    );
  }
}
