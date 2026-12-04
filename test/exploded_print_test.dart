import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/desktop.dart';
import 'package:neprosto/editor/exploded_annotations.dart';
import 'package:neprosto/editor/exploded_print.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/part_finish.dart';
import 'package:neprosto/editor/print_drilling.dart';
import 'package:neprosto/editor/project_templates.dart';
import 'package:neprosto/editor/step.dart';
import 'package:neprosto/l10n/strings.dart';
import 'package:neprosto/main.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart'
    show LayoutCallback, OutputType, Printer;
// The printing package exposes its platform interface in this library.
// ignore: implementation_imports
import 'package:printing/src/interface.dart';

class _PrintPreview extends PrintingPlatform {
  late Uint8List document;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<bool> layoutPdf(
    Printer? printer,
    LayoutCallback onLayout,
    String name,
    PdfPageFormat format,
    bool dynamicLayout,
    bool usePrinterSettings,
    OutputType outputType,
    bool forceCustomPrintPaper,
    bool windowsModernDialog,
  ) async {
    document = await onLayout(format);
    expect(identical(document, await onLayout(format)), isTrue);
    return false;
  }
}

Uint8List samplePng() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
);

int pageCount(Uint8List document) {
  final pdf = latin1.decode(document);
  expect(pdf, startsWith('%PDF-'));
  return RegExp(r'/Type\s*/Page\b').allMatches(pdf).length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('part codes continue after Z and sizes use the selected step', () {
    final beam = Project.bench().beams.first;
    final parts = explodedPartGroups(
      List.generate(
        28,
        (i) => beam.copy(id: 100 + i, size: beam.size + axis(0) * (.1 * i)),
      ),
      (unit: LengthUnit.centimeter, increment: .25),
    );
    expect(parts.first.ids, [100]);
    expect(parts.first.name, beam.name);
    expect(parts.first.dimensions, '120 × 8.5 × 3.5 см');
    expect(parts[1].dimensions, parts.first.dimensions);
    expect(parts[1].ids, [101]);
    expect(parts.skip(25).map((p) => p.code), ['Z', 'AA', 'AB']);
  });

  test(
    'a partial drawing keeps the letters and counts its visible instances',
    () {
      final bench = Project.bench();
      final groups = explodedPartGroups(
        bench.beams,
        EditStep().input(bench.unit),
      );
      expect(groups.map((g) => (g.code, g.name, g.ids.length)), [
        ('A', 'Планка сиденья', 4),
        ('B', 'Ножка', 4),
        ('C', 'Продольная царга', 2),
        ('D', 'Поперечная царга', 2),
      ]);
      final partial = explodedPartGroups(
        [for (final b in bench.beams) b.copy(hidden: b.id == 6)],
        EditStep().input(bench.unit),
        includedIds: {5, 6, 8, 11},
      );
      expect(partial.map((g) => g.code), ['B', 'D']);
      expect(partial.first.ids, [5, 8]);
      expect(partial.last.ids, [11]);
    },
  );

  test(
    'letters follow local machining, material and finish across placements',
    () {
      final panel = Project.bench().beams.first.copy(
        finish: FinishPreset.whiteBoard.finish,
      );
      final bored = panel.copy(
        id: 2,
        holes: [
          const PanelHole(10, 15, 6, depth: 8),
          const PanelHole(80, 15, 6),
        ],
      );
      final rotated = bored.copy(
        id: 3,
        name: 'Запасная',
        group: 7,
        locks: 3,
        origin: axis(0) * 100,
        along: axis(2),
        across: axis(0),
        holes: [
          const PanelHole(80, 15, 6),
          PanelHole(panel.size.x - 10, 15, 6, depth: 8, fromEnd: true),
        ],
      );
      final groups = explodedPartGroups([
        panel,
        bored,
        rotated,
        bored.copy(
          id: 4,
          holes: [
            const PanelHole(10, 15, 6, depth: 8, back: true),
            bored.holes.last,
          ],
        ),
        panel.copy(id: 5, finish: FinishPreset.aluminum.finish),
        panel.copy(
          id: 6,
          finish: (texture: panel.finish.texture, rgb: 0xdddddd),
        ),
        Beam.fromJson({...panel.toJson(), 'id': 7, 'materialName': 'HPL'}),
        panel.copy(
          id: 8,
          banding: EdgeBanding(edges: {PanelEdge.start}, rgb: 0, thickness: 1),
        ),
        panel.copy(id: 9, startCut: (y: 2, z: 0)),
        panel.copy(id: 10, rabbets: {RabbetEdge.topLeft: (width: 1, depth: 2)}),
      ], EditStep().input(LengthUnit.millimeter));
      expect(groups.map((g) => g.ids), [
        [1],
        [2, 3],
        [4],
        [5],
        [6],
        [7],
        [8],
        [9],
        [10],
      ]);
    },
  );

  test(
    'the hardware schedule counts installations on the complete project',
    () {
      final project = FurnitureTemplate.hoodCabinet.build(
        LengthUnit.millimeter,
      );
      final hidden = project.edit({
        project.beams.first.id,
      }, (b) => b.copy(hidden: true));
      final parts = DrawingParts(
        hidden,
        EditStep().input(project.unit),
        FittingLibrary(),
        editorStrings,
      );
      expect(
        parts.groups.expand((g) => g.ids),
        unorderedEquals(project.byId.keys),
      );
      expect(parts.hardware['Шкант 8 × 30 мм'], 32);
      expect(parts.hardware['Конфирмат 7 × 50 мм'], 32);
      expect(
        parts.hardware.values.reduce((a, b) => a + b),
        project.installedConnections.length,
      );
      expect(hidden.byId[project.beams.first.id]!.hidden, isTrue);
    },
  );

  test('a through screw is drilled from the outside of the mating panel', () {
    final shelf = Beam(
      1,
      'Полка',
      Vector3.zero(),
      Vector3(360, 210, 19),
      axis(0),
      axis(1),
      finish: FinishPreset.whiteBoard.finish,
    );
    final side = shelf.copy(
      id: 2,
      origin: Vector3(0, 210, 90),
      size: Vector3(360, 90, 19),
      across: -axis(2),
    );
    final joint = connectionContacts([shelf, side])
        .firstWhere((j) => j.part.id == 1);
    final drill = joint.bore(ConnectionFitting.screw7x50, joint.center);
    expect(drill.issue, isNull);
    final project = Project(
      'P',
      [shelf, side].map((b) => withDrillLayout(b, drill.layouts[b.id]!)),
    );
    final parts = DrawingParts(
      project,
      EditStep().input(project.unit),
      FittingLibrary(),
      editorStrings,
    );
    final mark = parts.variants(parts.groups.last).keys.single.single;
    expect((mark.face, mark.depth, mark.diameter), (5, null, 7));
  });

  test(
    'drilling sheets preserve the datum, entry face and transverse shaft',
    () {
      final part = Project.bench().beams.first.copy(
        size: Vector3(420, 180, 18),
        holes: [
          const PanelHole(20, 40, 5, datum: (u: 50, v: 30)),
          const PanelHole(
            30,
            50,
            15,
            fromEnd: true,
            fromFarEdge: true,
            depth: 12,
            back: true,
            anchorFace: 0,
            boringEdge: PanelEdge.end,
            boltBore: (diameter: 8, faceOffset: 6),
          ),
        ],
      );
      final other = part.copy(
        id: 2,
        holes: [const PanelHole(20, 40, 5), part.holes.last],
      );
      final parts = DrawingParts(
        Project('P', [part, other]),
        EditStep().input(LengthUnit.centimeter),
        FittingLibrary(),
        editorStrings,
      );
      final variants = parts.variants(parts.groups.single);
      expect(variants.values, [
        [1],
        [2],
      ]);
      final marks = variants.keys.first;
      final face = marks.singleWhere((m) => m.face == 4);
      expect(face.center - face.datum, const Offset(-30, 10));
      expect(face.depth, isNull);
      final back = marks.singleWhere((m) => m.face == 5);
      expect(back.datum, face.center);
      expect(back.center, const Offset(390, 130));
      final shaft = marks.singleWhere((m) => m.face == 1);
      expect(shaft.center, const Offset(130, 12));
      expect(shaft.datum, const Offset(180, 18));
      expect((shaft.diameter, shaft.depth), (8, 30));
      expect(parts.hardware, isEmpty);
    },
  );

  test('a dense drilling setup continues on full-sized drawings', () async {
    final beam = Project.bench().beams.first.copy(
      holes: [
        for (int i = 0; i < 12; i++) PanelHole(40.0 + 60 * i, 25, 5, depth: 12),
      ],
    );
    final project = Project('P', [beam]);
    for (final format in [PdfPageFormat.a4, PdfPageFormat.a4.landscape]) {
      final doc = await explodedDrawingPdf((
        image: samplePng(),
        project: project,
        input: EditStep().input(project.unit),
        anglePrecision: AnglePrecision.tenth,
        assembly: const {},
        templates: const [],
        strings: editorStrings,
        legend: [],
        dimensions: false,
        amount: 1,
      ), format);
      // Assembly, schedule, one part drawing and three drilling sheets.
      expect(pageCount(doc), 6);
      final boxes = RegExp(r'/MediaBox\s*\[0 0 ([\d.]+) ([\d.]+)\]')
          .allMatches(latin1.decode(doc));
      final landscape = boxes.map(
        (m) => double.parse(m[1]!) > double.parse(m[2]!),
      );
      expect(landscape, [true, false, true, true, true, true]);
    }
  });

  test('a long legend and specification continue across sheets', () async {
    final beam = Project.bench().beams.first;
    final project = Project(
      'Скамья',
      List.generate(
        100,
        (i) => beam.copy(id: i + 1, size: beam.size + axis(0) * i.toDouble()),
      ),
    );
    final parts = DrawingParts(
      project,
      EditStep().input(project.unit),
      FittingLibrary(),
      editorStrings,
    );
    final doc = await explodedDrawingPdf((
      image: samplePng(),
      project: project,
      input: EditStep().input(project.unit),
      anglePrecision: AnglePrecision.tenth,
      assembly: const {},
      templates: const [],
      strings: editorStrings,
      legend: parts.groups,
      dimensions: true,
      amount: 1,
    ), PdfPageFormat.a4);
    // Fifty paired overview pages follow the multipage legend and schedule.
    expect(pageCount(doc), inInclusiveRange(54, 99));
  });

  testWidgets(
    'drawing buttons toggle annotations and the right-hand legend independently',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 840);
      addTearDown(t.view.reset);
      final preview = _PrintPreview();
      final previous = PrintingPlatform.instance;
      PrintingPlatform.instance = preview;
      addTearDown(() => PrintingPlatform.instance = previous);
      const channel = MethodChannel('neprosto/print-drawing');
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'print');
          preview.document = call.arguments['document'] as Uint8List;
          return false; // Cancel the native sheet.
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }

      final editor = Editor(Project.bench())..explosionAmount = 1.15;
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.keyP);
      await t.pumpAndSettle();
      final layer = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is ExplodedAnnotations,
      );
      ExplodedAnnotations annotations() =>
          t.widget<CustomPaint>(layer).painter! as ExplodedAnnotations;
      final legend = find.byKey(const ValueKey('exploded-legend'));
      Finder icon(String title) => find.descendant(
        of: find.byType(DeskDialog),
        matching: find.byWidgetPredicate(
          (widget) => widget is DeskIcon && widget.tip == title,
        ),
      );
      DeskIcon button(String title) => t.widget<DeskIcon>(icon(title));
      expect(
        annotations().groups.expand((g) => g.ids),
        editor.project.beams.map((b) => b.id),
      );
      expect(legend, findsOneWidget);
      expect(
        t.getRect(legend).left,
        greaterThanOrEqualTo(t.getRect(layer).right),
      );
      expect(
        find.descendant(
          of: find.byType(DeskDialog),
          matching: find.byType(DeskSwitch),
        ),
        findsNothing,
      );
      expect(button('Размеры детали').active, isFalse);
      expect(button('Обозначения').active, isTrue);
      expect(button('Расшифровка').active, isTrue);
      final spacing = find.text('115%');
      for (final label in [
        'Размеры детали',
        'Обозначения',
        'Расшифровка',
        'Скрыть сборку',
        'Печать',
      ]) {
        expect(find.byTooltip(label), findsOneWidget);
        expect(find.text(label), findsNothing);
        expect(
          t.getTopLeft(icon(label)).dy,
          greaterThanOrEqualTo(t.getBottomLeft(layer).dy),
        );
        expect(t.getCenter(icon(label)).dy, t.getCenter(spacing).dy);
      }
      final first = find.descendant(of: legend, matching: find.text('A'));
      final second = find.descendant(of: legend, matching: find.text('B'));
      expect(t.getTopLeft(second).dx, t.getTopLeft(first).dx);
      expect(t.getTopLeft(second).dy, greaterThan(t.getBottomLeft(first).dy));
      expect(
        find.descendant(of: legend, matching: find.text('4 шт.')),
        findsNWidgets(2),
      );
      expect(
        find.descendant(of: legend, matching: find.text('2 шт.')),
        findsNWidgets(2),
      );
      await t.tap(icon('Размеры детали'));
      await t.pumpAndSettle();
      expect(annotations().dimensions, isTrue);
      expect(button('Размеры детали').active, isTrue);
      final initialYaw = annotations().scene.camera.yaw;
      await t.dragFrom(
        t.getCenter(layer),
        const Offset(-32, 14),
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      final yaw = annotations().scene.camera.yaw;
      expect(yaw, isNot(initialYaw));

      Future<int> printPages() async {
        final printButton = icon('Печать');
        final spinner = find.descendant(
          of: printButton,
          matching: find.byType(CupertinoActivityIndicator),
        );
        final start =
            t.widget<DeskIcon>(printButton).action! as Future<void> Function();
        final originalSize = t.getSize(printButton);
        await t.runAsync(() async {
          final printing = start();
          await t.pump();
          expect(spinner, findsOneWidget);
          expect(t.getSize(spinner), const Size.square(14));
          expect(t.widget<DeskIcon>(printButton).action, isNull);
          expect(t.getSize(printButton), originalSize);
          await printing.timeout(const Duration(seconds: 30));
        });
        await t.pumpAndSettle();
        expect(spinner, findsNothing);
        expect(t.widget<DeskIcon>(printButton).action, isNotNull);
        expect(
          RegExp(r'/Subtype\s*/Image\b')
              .allMatches(latin1.decode(preview.document))
              .length,
          greaterThanOrEqualTo(5),
        );
        return pageCount(preview.document);
      }

      expect(await printPages(), 5);
      expect(annotations().scene.camera.yaw, yaw);
      expect(editor.explosionAmount, 1.15);
      await t.tap(icon('Обозначения'));
      await t.pumpAndSettle();
      expect(annotations().codes, isFalse);
      expect(button('Обозначения').active, isFalse);
      expect(annotations().dimensions, isTrue);
      expect(legend, findsOneWidget);
      await t.tap(icon('Размеры детали'));
      await t.tap(icon('Расшифровка'));
      await t.pumpAndSettle();
      expect(layer, findsNothing);
      expect(legend, findsNothing);
      expect(await printPages(), 5);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
