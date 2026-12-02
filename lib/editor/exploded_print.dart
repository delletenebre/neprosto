import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../l10n/app_localizations.dart';
import '../l10n/strings.dart';
import 'drawing_text.dart';
import 'exploded_annotations.dart';
import 'model.dart';
import 'part_finish.dart';
import 'parts_workbook.dart';
import 'print_drilling.dart';
import 'print_part_view.dart';
import 'scene.dart' show ViewAngle;
import 'step.dart';

typedef DrawingPrintJob = ({
  Project project,
  LengthInput input,
  AnglePrecision anglePrecision,
  List<FittingTemplate> templates,
  AppLocalizations strings,
  Uint8List image,
  Map<ViewAngle, Uint8List> assembly,
  List<ExplodedPartGroup> legend,
  bool dimensions,
  double amount,
});

Future<Uint8List> explodedDrawingPdf(
  DrawingPrintJob job,
  PdfPageFormat format, {
  bool fixedPaperOrientation = false,
}) async {
  // Asset bundles belong to the UI isolate. Everything after this point can be
  // built from plain project data, including fittings and their drilling sheets.
  final (font, fallback) = await (
    rootBundle.load(drawingFontAsset),
    rootBundle.load('assets/print/Roboto-Regular.ttf'),
  ).wait;
  return compute(_renderDrawingPdf, (
    job: job,
    format: format,
    fixedPaperOrientation: fixedPaperOrientation,
    font: font,
    fallback: fallback,
  ), debugLabel: 'Drawing PDF');
}

Future<Uint8List> _renderDrawingPdf(
  ({
    DrawingPrintJob job,
    PdfPageFormat format,
    bool fixedPaperOrientation,
    ByteData font,
    ByteData fallback,
  })
  input,
) async {
  final job = input.job, format = input.format.landscape;
  final strings = job.strings, legend = job.legend;
  if (!kIsWeb) editorStrings = strings;
  final parts = DrawingParts(
    job.project,
    job.input,
    FittingLibrary(templates: job.templates),
    strings,
  );
  final font = pw.Font.ttf(input.font);
  final fallback = pw.Font.ttf(input.fallback);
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
  pw.PageTheme pageTheme(
    PdfPageFormat layout, {
    pw.BuildCallback? background,
  }) => pw.PageTheme(
    pageFormat: input.fixedPaperOrientation ? input.format : layout,
    orientation: layout.width > layout.height
        ? pw.PageOrientation.landscape
        : pw.PageOrientation.portrait,
    margin: margins,
    buildBackground: background,
  );
  final width = format.width - margins.horizontal;
  final listWidth = legend.isEmpty ? 0.0 : math.min(210.0, width * .36);
  final drawingWidth = width - listWidth - (legend.isEmpty ? 0 : 14);
  const headerHeight = 40.0;
  final drawing = pw.MemoryImage(job.image);
  // Keep the same view beside the list on every sheet when rows continue.
  doc.addPage(
    pw.MultiPage(
      maxPages: legend.length + 2,
      pageTheme: pageTheme(
        format,
        background: (_) => pw.Align(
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
                  '${strings.explosionSpacing} · ${(job.amount * 100).round()}%',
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
                        if (job.dimensions)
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
  final sheets = _PartSheets(
    doc,
    parts,
    font,
    format,
    margins,
    pageTheme,
    job.anglePrecision,
  );
  if (job.assembly.isNotEmpty) {
    sheets.addAssembly(job.assembly, job.project.visibleGeometry);
  }
  await sheets.add();
  return doc.save(enableEventLoopBalancing: kIsWeb);
}

typedef _PartView = ({
  ExplodedPartGroup group,
  Beam part,
  List<PrintBore> marks,
});

class _PartSheets {
  _PartSheets(
    this.doc,
    this.parts,
    this.font,
    this.paper,
    this.margins,
    this.theme,
    this.anglePrecision,
  );
  final pw.Document doc;
  final DrawingParts parts;
  final pw.Font font;
  final PdfPageFormat paper;
  final pw.EdgeInsets margins;
  final pw.PageTheme Function(PdfPageFormat format) theme;
  final AnglePrecision anglePrecision;
  AppLocalizations get s => parts.strings;
  LengthUnit get unit => parts.input.unit;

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
        row(
          headings
              .map((v) => pw.Text(v, style: const pw.TextStyle(fontSize: 13)))
              .toList(),
          header: true,
        ),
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

  void addAssembly(Map<ViewAngle, Uint8List> views, Project model) {
    doc.addPage(
      pw.Page(
        pageTheme: theme(paper.landscape),
        build: (ctx) {
          pw.Widget projection(ViewAngle view) => pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Text(
                  view == ViewAngle.iso ? s.drawingIsometric : view.label,
                ),
                pw.Expanded(
                  child: pw.Center(
                    child: pw.Image(
                      pw.MemoryImage(views[view]!),
                      fit: pw.BoxFit.contain,
                    ),
                  ),
                ),
              ],
            ),
          );
          pw.Widget row(ViewAngle left, ViewAngle right) => pw.Expanded(
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                projection(left),
                pw.SizedBox(width: 18),
                projection(right),
              ],
            ),
          );
          final bounds = model.partBounds;
          final size = bounds == null ? null : bounds.high - bounds.low;
          final length = parts.input.formatStockLength;
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              heading(
                s.drawingAssembledModel,
                s.pieceCount(model.beams.length),
              ),
              if (size != null)
                pw.Text(
                  '${s.assemblyDimensions} · ${length(size.x)} × ${length(size.y)} × ${length(size.z)} ${unit.symbol}',
                ),
              pw.SizedBox(height: 12),
              row(ViewAngle.iso, ViewAngle.top),
              pw.Divider(color: PdfColors.grey300, thickness: .5),
              row(ViewAngle.front, ViewAngle.right),
              footer(ctx),
            ],
          );
        },
      ),
    );
  }

  Future<void> add() async {
    final hardware = parts.hardware.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final total = hardware.fold(0, (n, e) => n + e.value);
    doc.addPage(
      pw.MultiPage(
        pageTheme: theme(paper.portrait),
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
            [1.4, 2.35, 2.2, 1.55, 1.35],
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
              [7.5, 1.35],
            ),
        ],
      ),
    );

    _PartView? pending;
    final slice = Stopwatch()..start();
    for (final group in parts.groups) {
      if (kIsWeb && slice.elapsedMilliseconds >= 8) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
      final part = parts.project.byId[group.ids.first]!;
      final variants = parts.variants(group);
      final view = (group: group, part: part, marks: variants.keys.first);
      if (fitsHalfSheet(view)) {
        if (pending == null) {
          pending = view;
        } else {
          overview([pending, view], paper.portrait);
          pending = null;
        }
        continue;
      }
      if (pending != null) {
        overview([pending], paper.portrait);
        pending = null;
      }
      overview([
        view,
      ], part.size.x > 1.6 * part.size.y ? paper.landscape : paper.portrait);
      for (final variant in variants.entries) {
        final ids = variant.value;
        final instance = parts.project.byId[ids.first]!;
        for (final entry in drillingSetups(variant.key).entries) {
          final marks = entry.value;
          for (var i = 0; i < marks.length;) {
            final n = math.min(5, marks.length - i);
            final format = drillingFormat(instance, entry.key.face, n);
            final height = format.height - margins.vertical;
            final perPage = ((height - 180) / 60).floor().clamp(1, n);
            drillPage(
              format,
              group,
              instance,
              entry.key,
              marks.sublist(i, i + perPage),
              firstNumber: i + 1,
              ids: ids,
              showIds: variants.length > 1,
            );
            i += perPage;
          }
        }
      }
    }
    if (pending != null) overview([pending], paper.portrait);
  }

  bool fitsHalfSheet(_PartView view) {
    final part = view.part;
    if (view.marks.isNotEmpty ||
        part.bevelled ||
        part.rabbets.isNotEmpty ||
        part.banding.edges.isNotEmpty) {
      return false;
    }
    final width = paper.portrait.width - margins.horizontal;
    final height = paper.portrait.height - margins.vertical;
    // Two labelled projections plus the size table, at 1:15 or larger.
    final broadWidth = (width - 14) * 2 / 3 - 56;
    final endWidth = (width - 14) / 3 - 56;
    final viewHeight = (height - 42) / 2 - 165;
    const scale = PdfPageFormat.mm / 15;
    return part.size.x * scale <= broadWidth &&
        part.size.y * scale <= math.min(viewHeight, endWidth) &&
        part.size.z * scale <= viewHeight;
  }

  PdfPageFormat drillingFormat(Beam part, int face, int count) {
    final u = part.size[face < 2 ? 1 : 0];
    final v = part.size[face < 4 ? 2 : 1];
    double scale(PdfPageFormat format) {
      final gutters = 2 * (22 + 16 * ((count + 1) ~/ 2));
      final w = format.width - margins.horizontal - gutters;
      final h = format.height - margins.vertical - 155 - 26 * count - gutters;
      return math.min(w / u, h / v);
    }

    return scale(paper.landscape) > scale(paper.portrait) * 1.05
        ? paper.landscape
        : paper.portrait;
  }

  String faceName(int face) => switch (face) {
    4 => s.faceA,
    5 => s.faceB,
    0 => s.startCut,
    1 => s.endCut,
    _ => '${s.fittingEdge} · ${s.widthInitial}${face == 2 ? '−' : '+'}',
  };

  void overview(List<_PartView> views, PdfPageFormat format) {
    doc.addPage(
      pw.Page(
        pageTheme: theme(format),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            for (final (i, view) in views.indexed) ...[
              if (i > 0) pw.SizedBox(height: 14),
              pw.Expanded(
                child: overviewPart(
                  ctx,
                  view,
                  sideBySide: views.length > 1 || format.width >= format.height,
                ),
              ),
            ],
            footer(ctx),
          ],
        ),
      ),
    );
  }

  pw.Widget overviewPart(
    pw.Context ctx,
    _PartView entry, {
    required bool sideBySide,
  }) {
    final (:group, :part, :marks) = entry;
    int count(int face) => marks.where((m) => m.face == face).length;
    int bestFace(List<int> order) =>
        order.reduce((a, b) => count(b) > count(a) ? b : a);
    final broad = bestFace([4, 5]);
    final edge = part.rabbets.isEmpty ? bestFace([1, 0, 2, 3]) : 1;
    pw.Widget view(int face) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Text(faceName(face), style: const pw.TextStyle(fontSize: 15)),
        pw.Expanded(
          child: printPartView(
            part: part,
            face: face,
            font: font.getFont(ctx),
            input: parts.input,
            bores: [
              for (final m in marks)
                if (m.face == face || m.depth == null && (m.face ^ 1) == face)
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
          child: sideBySide
              ? pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    pw.Expanded(flex: 2, child: view(broad)),
                    pw.SizedBox(width: 14),
                    pw.Expanded(child: view(edge)),
                  ],
                )
              : pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    pw.Expanded(flex: 2, child: view(broad)),
                    pw.Expanded(child: view(edge)),
                  ],
                ),
        ),
        table(
          [...dims.map((v) => '$v, ${unit.symbol}'), s.finishColor],
          [
            [
              for (final d in [0, 1, 2])
                pw.Text(parts.input.formatStockLength(part.size[d])),
              color(part),
            ],
          ],
          [1, 1, 1, 1.3],
        ),
        if (part.bevelled)
          pw.Text(
            '${s.stockLength} · ${parts.input.formatStockLength(blankLength(part))} ${unit.symbol}     '
            '${s.startCut} · ${stockCut(part, false, precision: anglePrecision)}     '
            '${s.endCut} · ${stockCut(part, true, precision: anglePrecision)}',
          ),
        if (part.rabbets.isNotEmpty)
          pw.Text(
            '${s.rabbetTitle} · ${stockRabbets(part, unit, formatLength: parts.input.formatDimension)}',
          ),
        if (part.banding.edges.isNotEmpty)
          pw.Text(
            '${s.edgeBanding} · ${stockBanding(part, unit, formatLength: parts.input.formatDimension)}',
          ),
      ],
    );
  }

  void drillPage(
    PdfPageFormat format,
    ExplodedPartGroup group,
    Beam part,
    BoreSetup setup,
    List<PrintBore> marks, {
    required int firstNumber,
    required List<int> ids,
    required bool showIds,
  }) {
    final face = setup.face, datum = setup.datum;
    final f = parts.input.formatDimension;
    final faceSize = parts.input.formatStockLength;
    doc.addPage(
      pw.Page(
        pageTheme: theme(format),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            heading('${group.code} · ${group.name}', s.pieceCount(ids.length)),
            pw.Text(
              [
                s.drawingBores,
                faceName(face),
                '${faceSize(part.size[face < 2 ? 1 : 0])} × '
                    '${faceSize(part.size[face < 4 ? 2 : 1])} ${unit.symbol}',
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
                input: parts.input,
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
                    pw.Text(
                      '${firstNumber + i}',
                      style: pw.TextStyle(
                        color: boreDimensionColor(firstNumber + i),
                      ),
                    ),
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
