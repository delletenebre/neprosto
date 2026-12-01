import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show EditableText, Size, TargetPlatform;
import 'package:neprosto/editor/desktop.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/part_finish.dart';
import 'package:neprosto/editor/pro100.dart';
import 'package:neprosto/editor/project_tabs.dart';
import 'package:neprosto/l10n/strings.dart';
import 'package:neprosto/main.dart';

void main() {
  testWidgets(
    'Opening library furniture asks for the thickness before creating the tab',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      const path = 'test/fixtures/pro100/group.meb';
      final data = File(path).readAsBytesSync();
      final messenger = t.binding.defaultBinaryMessenger;
      const picker = MethodChannel('plugins.flutter.io/file_selector');
      const files = MethodChannel('neprosto/project-files');
      messenger.setMockMethodCallHandler(picker, (call) async => [path]);
      messenger.setMockMethodCallHandler(files, (call) async {
        expect(call.method, 'read');
        expect(call.arguments['path'], path);
        return {'path': path, 'bytes': data};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
      addTearDown(() => messenger.setMockMethodCallHandler(files, null));
      final tabs = ProjectTabs.empty();
      await t.pumpWidget(NeprostoApp.withTabs(tabs));
      await t.pumpAndSettle();
      await t.tap(find.text(editorStrings.openProjectMenu));
      await t.pumpAndSettle();
      expect(tabs.items, isEmpty);
      final field = find.descendant(
        of: find.byType(DeskDialog),
        matching: find.byType(EditableText),
      );
      await t.enterText(field, '2,5');
      await t.pump();
      await t.tap(find.widgetWithText(DeskButton, editorStrings.open));
      await t.pumpAndSettle();
      final document = tabs.items.single;
      expect(document.file, isNull);
      expect(document.committed.beams.map((b) => b.name), [
        'Shelf',
        'Боковина',
      ]);
      expect(document.committed.beams.map((b) => b.banding.thickness), [
        2.5,
        2.5,
      ]);
      expect(document.committed.beams.first.banding.edges, {PanelEdge.far});
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  test(
    'The PRO100 library selection retains its two separately editable panels',
    () {
      final bytes = File('test/fixtures/pro100/group.meb').readAsBytesSync();
      final result = decodePro100(bytes, filename: 'Group');
      final panels = result.project.beams;
      expect(result.omitted, 0);
      expect(panels.map((b) => b.name), ['Shelf', 'Боковина']);
      expect(panels.first.group, isNotNull);
      expect(panels.last.group, panels.first.group);
      expect(panels.first.id, isNot(panels.last.id));
      expect(panels.first.size, Vector3(325, 650, 18));
      expect(panels.last.size, Vector3(315, 801, 16));
      expect(panels.first.banding.edges, {PanelEdge.far});
      expect(panels.last.banding.edges, {PanelEdge.start, PanelEdge.end});
      expect(result.project.partBounds!.low.length, lessThan(1e-8));
      expect(
        () => decodePro100(
          Uint8List.sublistView(bytes, 0, bytes.length - 1),
          filename: 'Cut',
        ),
        throwsFormatException,
      );
    },
  );

  test('Reads the panel and band counts written by PRO100 7.08', () {
    final native = File('test/fixtures/pro100/panel.sto').readAsBytesSync();
    final read = decodePro100(native, filename: 'Original');
    expect(read.omitted, 0);
    final b = read.project.beams.single;
    expect(b.name, 'npedge');
    expect((b.size - Vector3(800, 800, 18)).length, lessThan(1e-8));
    expect(b.origin, Vector3(2369, 4000, 1013));
    expect(b.banding.edges, {PanelEdge.near, PanelEdge.start, PanelEdge.end});
  });

  test('Furniture export writes the library record that PRO100 inserts', () {
    final group = decodePro100(
      File('test/fixtures/pro100/group.meb').readAsBytesSync(),
      filename: 'Group',
    ).project;
    final bytes = encodePro100(group, selection: true);
    final text = String.fromCharCodes(bytes);
    expect(text.startsWith('PSTO'), isTrue);
    expect(text.contains('TRoom'), isFalse);
    final start = text.indexOf('TClosedShape') + 'TClosedShape'.length + 4;
    final geometry = ByteData.sublistView(bytes);
    expect(geometry.getFloat64(start + 18 + 8, Endian.little), 325);
    expect(geometry.getFloat64(start + 2 * 18, Endian.little), 650);
    final imported = decodePro100(bytes, filename: 'Furniture');
    expect(imported.omitted, 0);
    expect(imported.project.beams, hasLength(2));
    for (final (i, panel) in imported.project.beams.indexed) {
      final original = group.beams[i];
      expect(panel.name, original.name);
      expect(panel.size, original.size);
      expect((panel.origin - original.origin).length, lessThan(1e-8));
      expect(panel.along, original.along);
      expect(panel.across, original.across);
      expect(panel.banding.edges, original.banding.edges);
    }
  });

  test('PRO100 scene preserves local sides, dimensions and orientation', () {
    final band = EdgeBanding(
      edges: {PanelEdge.far, PanelEdge.end},
      rgb: 0xffffff,
      thickness: 2,
    );
    final a = Beam(
      1,
      'Полка',
      Vector3(120, 100, 70),
      Vector3(650, 325, 18),
      axis(0),
      axis(1),
      finish: FinishPreset.whiteBoard.finish,
    ).copy(banding: band);
    final b = Beam(
      2,
      'Side',
      Vector3(100, 400, 20),
      Vector3(801, 315, 16),
      axis(2),
      axis(1),
    );
    final project = Project('Test', [
      a,
      b,
    ]).withWorkspace(Vector3(2400, 1600, 2800));
    final bytes = encodePro100(project);
    // PRO100 measures cutting-list length on the polygon's local Y axis.
    final polygon =
        String.fromCharCodes(bytes).indexOf('TClosedShape') +
        'TClosedShape'.length +
        4;
    final data = ByteData.sublistView(bytes);
    expect(data.getFloat64(polygon + 19 + 8, Endian.little), 650);
    expect(data.getFloat64(polygon + 2 * 19, Endian.little), 325);
    final read = decodePro100(bytes, filename: 'Test');
    expect(read.omitted, 0);
    expect(read.project.beams.map((b) => b.name), ['Полка', 'Side']);
    for (final (i, beam) in read.project.beams.indexed) {
      final orig = project.beams[i];
      expect((beam.size - orig.size).length, lessThan(1e-8));
      expect((beam.origin - orig.origin).length, lessThan(1e-8));
      expect(beam.along, orig.along);
      expect(beam.across, orig.across);
    }
    expect(read.project.beams.first.banding.edges, band.edges);
    expect(read.project.beams.last.banding.edges, isEmpty);
    expect(
      () => decodePro100(
        Uint8List.sublistView(bytes, 0, bytes.length ~/ 4),
        filename: 'cut',
      ),
      throwsFormatException,
    );
  });
}
