import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show EditableText, Size, TargetPlatform;
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/desktop.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/part_finish.dart';
import 'package:neprosto/editor/pro100.dart';
import 'package:neprosto/editor/project_tabs.dart';
import 'package:neprosto/editor/storage.dart';
import 'package:neprosto/l10n/strings.dart';
import 'package:neprosto/main.dart';

void main() {
  testWidgets(
    'An unreadable STO shows its filename and reason above the workspace',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1100, 760));
      addTearDown(() => t.binding.setSurfaceSize(null));
      const path = '/projects/cabinet.sto';
      final messenger = t.binding.defaultBinaryMessenger;
      const picker = MethodChannel('plugins.flutter.io/file_selector');
      const files = MethodChannel('neprosto/project-files');
      late Uint8List bytes;
      messenger.setMockMethodCallHandler(picker, (_) async => [path]);
      messenger.setMockMethodCallHandler(
        files,
        (_) async => {'path': path, 'bytes': bytes},
      );
      addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
      addTearDown(() => messenger.setMockMethodCallHandler(files, null));
      final tabs = ProjectTabs.empty();
      await t.pumpWidget(NeprostoApp.withTabs(tabs));
      await t.pumpAndSettle();
      for (final invalid in [
        [0x2a, 0x44, 0x3f, 0x03],
        [1, 2, 3],
      ]) {
        bytes = Uint8List.fromList(invalid);
        await t.tap(find.text(editorStrings.openProjectMenu));
        await t.pumpAndSettle();
        final dialog = find.byType(DeskDialog);
        expect(
          find.descendant(of: dialog, matching: find.text('cabinet.sto')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: dialog,
            matching: find.text(editorStrings.pro100Unsupported),
          ),
          findsOneWidget,
        );
        await t.tap(find.widgetWithText(DeskButton, editorStrings.close));
        await t.pumpAndSettle();
        expect(tabs.items, isEmpty);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Opening native library furniture asks for thickness before creating the tab',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      const path = 'test/fixtures/pro100/native-furniture.meb';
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

  testWidgets(
    'A selected STO remains editable and recent when macOS cannot bookmark it',
    (t) async {
      const path = 'test/fixtures/pro100/native-panel.sto';
      const files = MethodChannel('neprosto/project-files');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(files, (_) async {
        throw PlatformException(code: 'project_file');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(files, null));
      final result = await t.runAsync(
        () => readProjectFile(const ProjectFile(path)),
      );
      final tabs = ProjectTabs.empty();
      tabs.openDocument(result!.project, source: result.file);
      expect(tabs.items.single.committed.beams, hasLength(1));
      final recent = tabs.recent.single;
      expect(recent.id, path);
      expect(recent.file, isNull);
      expect(recent.snapshot!.beams, hasLength(1));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  test('Legacy furniture can mix a curved contour and a rectangular board', () {
    final bytes = File('test/fixtures/pro100/legacy-panels.meb')
        .readAsBytesSync();
    final result = decodePro100(bytes, filename: 'Furniture');
    expect(result.omitted, 1);
    final board = result.project.beams.single;
    expect(board.name, 'Боковина');
    expect(board.size, Vector3(315, 801, 16));
    expect(board.banding.edges, {PanelEdge.start, PanelEdge.end});
  });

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

  test(
    'Ungroup restores the nested assembly inside a PRO100 library group',
    () {
      final bytes = File('test/fixtures/pro100/group.meb').readAsBytesSync();
      final text = String.fromCharCodes(bytes);
      final group = text.indexOf('TGroup') - 4;
      final firstChild = text.indexOf('TFlatShape') - 4;
      final nested = Uint8List.fromList([
        ...bytes.sublist(0, firstChild - 4),
        1, 0, 0, 0, // The new outer group has one child group.
        ...bytes.sublist(group),
        0, 0, 0, 0, // The extra entity has a library index entry.
      ]);
      final imported = decodePro100(nested, filename: 'Nested').project;
      final ids = imported.byId.keys.toSet();
      final editor = Editor(imported)..select(ids.first);
      expect(imported.beams.map((part) => part.groupPath.length), [2, 2]);

      editor.ungroup();
      expect(editor.project.assembly(ids.first), ids);
      expect(editor.project.beams.map((part) => part.groupPath.length), [1, 1]);

      editor.ungroup();
      expect(editor.project.beams.every((part) => part.group == null), isTrue);
    },
  );

  test('Reads the panel and band counts written by PRO100', () {
    final native = File('test/fixtures/pro100/panel.sto').readAsBytesSync();
    final read = decodePro100(native, filename: 'Original');
    expect(read.omitted, 0);
    final b = read.project.beams.single;
    expect(b.name, 'npedge');
    expect((b.size - Vector3(800, 800, 18)).length, lessThan(1e-8));
    expect(b.origin, Vector3(2369, 4000, 1013));
    expect(b.banding.edges, {PanelEdge.near, PanelEdge.start, PanelEdge.end});
  });

  test('Opens a natively saved project with its room and panel placement', () {
    final bytes = File('test/fixtures/pro100/native-panel.sto')
        .readAsBytesSync();
    final result = decodePro100(bytes, filename: 'Project');
    final panel = result.project.beams.single;
    expect(result.omitted, 0);
    expect(result.project.workspaceSize, Vector3(6000, 4000, 3000));
    expect((panel.size - Vector3(800, 800, 18)).length, lessThan(1e-8));
    expect((panel.origin - Vector3(2369, 4000, 1013)).length, lessThan(1e-8));
    expect(panel.banding.edges, isEmpty);
  });

  test(
    'Imported rectangles tolerate rounding while tapered panels are omitted',
    () {
      final bytes = File('test/fixtures/pro100/group.meb').readAsBytesSync();
      final vertex =
          String.fromCharCodes(bytes).indexOf('TClosedShape') +
          'TClosedShape'.length +
          4;
      final data = ByteData.sublistView(bytes);
      final x = data.getFloat64(vertex, Endian.little);
      data.setFloat64(vertex, x + 1e-12, Endian.little);
      final panels = decodePro100(bytes, filename: 'Shelf');
      expect(panels.omitted, 0);
      expect(
        (panels.project.beams.first.size - Vector3(325, 650, 18)).length,
        lessThan(1e-8),
      );
      data.setFloat64(vertex, x + 2, Endian.little);
      final tapered = decodePro100(bytes, filename: 'Shelf');
      expect(tapered.omitted, 1);
      expect(tapered.project.beams.single.name, 'Боковина');
    },
  );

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
