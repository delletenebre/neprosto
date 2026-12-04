import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neprosto/editor/bazis/binary.dart';
import 'package:neprosto/editor/bazis/model.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/part_finish.dart';

void main() {
  test('rotated grouped panel retains its contour, material, banding, cuts and bores', () {
    final panel = Beam(
      7,
      'Боковина',
      Vector3(37, 145, 52),
      Vector3(450, 210, 18),
      axis(2),
      -axis(1),
      group: 3,
      materialName: 'ДСП бук',
      finish: FinishPreset.whiteBoard.finish,
      startCut: (y: 12, z: 0),
      endCut: (y: -8, z: 0),
      banding: EdgeBanding(
        edges: {PanelEdge.start, PanelEdge.far},
        rgb: 0xaabbcc,
        thickness: 1,
        width: 22,
      ),
      rabbets: {RabbetEdge.values.first: (width: 8, depth: 4)},
      holes: [PanelHole(20, 35, 6), PanelHole(70, 38, 9, depth: 6, back: true)],
      edgeHoles: [
        (
          edge: PanelEdge.near,
          kind: EdgeHoleKind.plain,
          pocketFaces: null,
          name: '',
          datum: null,
          fromEnd: false,
          back: false,
          offset: 30,
          height: 9,
          diameter: 5,
          depth: 13,
        ),
      ],
    );
    final project = Project(
      'Шкаф',
      [panel],
      const [],
      LengthUnit.millimeter,
      Vector3(700, 380, 600),
      {3: 'Корпус'},
    );
    final output = encodeBazis(project);
    expect(output.omitted, 0);
    expect(ascii.decode(output.bytes.sublist(0, 4)), 'BZ85');
    final result = decodeBazis(output.bytes, filename: 'fallback');
    expect(result.omitted, 0);
    final p = result.project, b = p.beams.single;
    expect(p.name, 'Шкаф');
    expect(p.workspaceSize, project.workspaceSize);
    expect(p.groupName(b.group!), 'Корпус');
    expect(b.materialName, 'ДСП бук');
    expect(Project.decode(p.encode()).beams.single.materialName, 'ДСП бук');
    for (var i = 0; i < 8; i++) {
      expect(b.corner(i).distanceTo(panel.corner(i)), lessThan(1e-6));
    }
    expect(b.banding.edges, panel.banding.edges);
    expect(b.banding.rgb, panel.banding.rgb);
    expect(b.rabbets, panel.rabbets);
    expect(b.holes.length, 2);
    expect(b.holes.last.back, true);
    expect(b.holes.last.depth, 6);
    expect(b.holes.last.x, closeTo(70, 1e-6));
    expect(b.edgeHoles.single.edge, PanelEdge.near);
    expect(b.edgeHoles.single.offset, closeTo(30, 1e-6));
    expect(b.edgeHoles.single.depth, 13);
    expect(maskBazisTags(output.bytes).count, 0);
  });

  test('Ungroup restores both assemblies after a BAZIS round trip', () {
    final panel = Beam(
      1,
      'Панель',
      Vector3.zero(),
      Vector3(400, 300, 18),
      axis(0),
      axis(1),
    );
    final project = Project('Шкаф', [
      for (final (index, path) in [
        [1, 2],
        [1, 2],
        [1, 3],
        [1, 3],
        [1],
      ].indexed)
        panel.copy(
          id: index + 1,
          origin: Vector3(0, 0, index * 100.0),
          groupPath: path,
        ),
    ]).copy(groupNames: {1: 'Шкаф', 2: 'Корпус', 3: 'Полки'});
    final imported = decodeBazis(encodeBazis(project).bytes, filename: 'Шкаф');
    expect(imported.omitted, 0);
    final editor = Editor(imported.project)..select(1);
    expect(editor.selection, {1, 2, 3, 4, 5});

    editor.ungroup();
    expect(editor.project.assembly(1), {1, 2});
    expect(editor.project.assembly(3), {3, 4});
    expect(editor.project.assembly(5), {5});
    expect(
      editor.project.groupNames.values,
      unorderedEquals(['Корпус', 'Полки']),
    );
  });

  test(
    'exact tag masking preserves payloads, nested fields, suffix and source',
    () {
      final wide = String.fromCharCodes(
        'HardwareKey'.codeUnits.expand((v) => [v, 0]),
      );
      final thumbnail = Uint8List.fromList([
        0x78,
        0x9c,
        ...ascii.encode('AppVersion'),
      ]);
      final frame = writeB3d(
        BField('Header', [
          BField('Thumbnail', thumbnail),
          const BField('AppVersion', 'keep this value'),
        ]),
        BField('Document', [
          BField(wide, 'HardwareKey'),
          const BField('DateTimeLastSaved', 44.5, 9),
          const BField('AppVersionExtra', true, 1, [BField('More', 27)]),
          const BField('Name', 'AppVersion'),
        ]),
      );
      final suffix = [1, 2, 3, 0x78, 0xda, 15];
      final bytes = Uint8List.fromList([...frame, ...suffix]);
      final original = Uint8List.fromList(bytes);
      final masked = maskBazisTags(bytes);
      expect(masked.count, 3);
      expect(bytes, original);
      expect(masked.bytes.sublist(masked.bytes.length - suffix.length), suffix);
      final contents = readB3d(masked.bytes);
      expect(contents.header.field('Thumbnail')!.value, thumbnail);
      expect(contents.header.field(' ' * 10)!.value, 'keep this value');
      expect(contents.document.field(' ' * 22)!.value, 'HardwareKey');
      expect(contents.document.field(' ' * 17)!.value, 44.5);
      expect(contents.document.field('AppVersionExtra')!.number('More'), 27);
      expect(contents.document.string('Name'), 'AppVersion');
      expect(maskBazisTags(masked.bytes).count, 0);
      final broken = Uint8List.fromList(frame);
      broken[broken.length - 1] ^= 0xff;
      expect(() => maskBazisTags(broken), throwsFormatException);
      expect(() => maskBazisTags(Uint8List(5)), throwsFormatException);
    },
  );
}
