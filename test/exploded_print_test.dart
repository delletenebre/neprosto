import 'dart:convert';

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
  ) async {
    document = await onLayout(format);
    return false;
  }
}

int pageCount(Uint8List document) {
  final pdf = latin1.decode(document);
  expect(pdf, startsWith('%PDF-'));
  return RegExp(r'/Type\s*/Page\b').allMatches(pdf).length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('part codes continue after Z and sizes use the project units', () {
    final beam = Project.bench().beams.first;
    final parts = explodedPartGroups(
      List.generate(
        28,
        (i) => beam.copy(id: 100 + i, size: beam.size + axis(0) * i.toDouble()),
      ),
      LengthUnit.centimeter,
    );
    expect(parts.first.ids, [100]);
    expect(parts.first.name, beam.name);
    expect(parts.first.dimensions, '120 × 8.4 × 3.6 см');
    expect(parts.skip(25).map((p) => p.code), ['Z', 'AA', 'AB']);
  });

  test(
    'a partial drawing keeps the letters and counts its visible instances',
    () {
      final bench = Project.bench();
      final groups = explodedPartGroups(bench.beams, bench.unit);
      expect(groups.map((g) => (g.code, g.name, g.ids.length)), [
        ('A', 'Планка сиденья', 4),
        ('B', 'Ножка', 4),
        ('C', 'Продольная царга', 2),
        ('D', 'Поперечная царга', 2),
      ]);
      final partial = explodedPartGroups(
        [for (final b in bench.beams) b.copy(hidden: b.id == 6)],
        bench.unit,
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
      ], LengthUnit.millimeter);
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

  test('a long legend continues across sheets', () async {
    final beam = Project.bench().beams.first;
    final parts = explodedPartGroups(
      List.generate(
        100,
        (i) => beam.copy(id: i + 1, size: beam.size + axis(0) * i.toDouble()),
      ),
      LengthUnit.millimeter,
    );
    final doc = await explodedDrawingPdf(
      format: PdfPageFormat.a4,
      image: base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
      ),
      projectName: 'Скамья',
      strings: editorStrings,
      legend: parts,
      dimensions: true,
      amount: 1,
    );
    expect(pageCount(doc), greaterThan(2));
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
      DeskButton button(String title) =>
          t.widget<DeskButton>(find.widgetWithText(DeskButton, title));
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
      await t.tap(find.text('Размеры детали'));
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
        final button = t.widget<DeskButton>(
          find.widgetWithText(DeskButton, 'Печать'),
        );
        await t.runAsync(() async {
          final printing = (button.onPressed! as Future<void> Function())();
          await t.pump();
          await printing.timeout(const Duration(seconds: 30));
        });
        await t.pumpAndSettle();
        return pageCount(preview.document);
      }

      expect(await printPages(), 1);
      expect(annotations().scene.camera.yaw, yaw);
      expect(editor.explosionAmount, 1.15);
      await t.tap(find.text('Обозначения'));
      await t.pumpAndSettle();
      expect(annotations().codes, isFalse);
      expect(button('Обозначения').active, isFalse);
      expect(annotations().dimensions, isTrue);
      expect(legend, findsOneWidget);
      await t.tap(find.text('Размеры детали'));
      await t.tap(find.text('Расшифровка'));
      await t.pumpAndSettle();
      expect(layer, findsNothing);
      expect(legend, findsNothing);
      expect(await printPages(), 1);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
