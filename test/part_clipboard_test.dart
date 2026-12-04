import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neprosto/editor/contact.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/project_tabs.dart';
import 'package:neprosto/main.dart';

Beam panel(int id) => Beam(
  id,
  'Shelf',
  Vector3(10, 20, 30),
  Vector3(420, 220, 18),
  axis(0),
  axis(1),
  materialName: 'Oak',
  holes: const [PanelHole(25, 32, 5, depth: 10)],
);

Future<void> shortcut(WidgetTester t, LogicalKeyboardKey key) async {
  final modifier = defaultTargetPlatform == TargetPlatform.macOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await t.sendKeyDownEvent(modifier);
  await t.sendKeyEvent(key);
  await t.sendKeyUpEvent(modifier);
  await t.pump();
}

void mockClipboard(WidgetTester t) {
  String? text;
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          text = call.arguments['text'] as String;
        case 'Clipboard.getData':
          return text == null ? null : {'text': text};
        case 'Clipboard.hasStrings':
          return {'value': text?.isNotEmpty == true};
      }
      return null;
    },
  );
}

void main() {
  final platforms = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.windows,
  });
  testWidgets('Copy, cut and repeatedly paste a part across projects', (
    t,
  ) async {
    mockClipboard(t);
    final board = panel(1);
    final source = Editor(Project('Source', [board]))..select(1);
    final tabs = ProjectTabs(source);
    await t.pumpWidget(NeprostoApp.withTabs(tabs));
    await t.pumpAndSettle();
    await shortcut(t, LogicalKeyboardKey.keyC);
    expect(source.canUndo, isFalse);
    await shortcut(t, LogicalKeyboardKey.keyV);
    expect(source.project.beams, hasLength(2));
    expect(source.project.overlaps, isEmpty);
    final copy = source.single!;
    expect(copy.id, isNot(board.id));
    expect(
      copy.toJson(),
      board.copy(id: copy.id, origin: copy.origin).toJson(),
    );

    await shortcut(t, LogicalKeyboardKey.keyX);
    expect(source.project.beams, [board]);
    final oldTab = tabs.value!;
    final targetBoard = panel(1).copy(origin: Vector3(900, 0, 0));
    tabs.open(Project('Target', [targetBoard], [], LengthUnit.inch));
    await t.pumpAndSettle();
    final target = tabs.editor;
    await shortcut(t, LogicalKeyboardKey.keyV);
    expect(target.single!.toJson(), copy.toJson());
    expect(target.project.unit, LengthUnit.inch);
    expect(target.project.byId[1], same(targetBoard));
    await shortcut(t, LogicalKeyboardKey.keyZ);
    expect(target.project.beams, [targetBoard]);
    expect(source.project.beams, [board]);
    tabs.select(oldTab);
    await t.pumpAndSettle();
    await shortcut(t, LogicalKeyboardKey.keyZ);
    expect(source.project.beams, [board, copy]);
    tabs.close(oldTab);
    await t.pumpAndSettle();
    await shortcut(t, LogicalKeyboardKey.keyV);
    await shortcut(t, LogicalKeyboardKey.keyV);
    expect(target.selection, {3});
    expect(target.project.overlaps, isEmpty);

    await Clipboard.setData(const ClipboardData(text: 'plain text'));
    await shortcut(t, LogicalKeyboardKey.keyV);
    expect(target.project.beams, hasLength(3));
  }, variant: platforms);

  testWidgets('Clipboard shortcuts in the inspector edit the selected text', (
    t,
  ) async {
    mockClipboard(t);
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final editor = Editor(Project('Source', [panel(1)]))..select(1);
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const ValueKey('size-1-1')),
      matching: find.byType(EditableText),
    );
    await t.tap(field);
    await t.pumpAndSettle();
    final controller = t.widget<EditableText>(field).controller;
    final width = controller.text;
    expect(width, isNotEmpty);
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: width.length,
    );
    await shortcut(t, LogicalKeyboardKey.keyX);
    expect(controller.text, isEmpty);
    expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, width);
    await shortcut(t, LogicalKeyboardKey.keyV);
    expect(controller.text, width);
    expect(editor.project.beams, hasLength(1));
  }, variant: platforms);

  testWidgets('A failed clipboard write keeps the cut selection intact', (
    t,
  ) async {
    final editor = Editor(Project('Source', [panel(1)]))..select(1);
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();
    final write = Completer<void>();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') await write.future;
        return null;
      },
    );
    await shortcut(t, LogicalKeyboardKey.keyX);
    expect(editor.selection, {1});
    write.completeError(PlatformException(code: 'clipboard_unavailable'));
    await t.pump();
    expect(editor.selection, {1});
    expect(editor.canUndo, isFalse);
    expect(editor.project.beams, hasLength(1));
    expect(editor.message, isNotEmpty);
  });

  test(
    'Pasting a hinged group remaps hidden parts and internal dimensions',
    () {
      final face = panel(1).copy(group: 1),
          rail = panel(2)
              .copy(group: 1, hidden: true, origin: Vector3(10, 20, 48));
      final other = panel(3).copy(origin: Vector3(900, 0, 0));
      Dimension span(Beam b) => Dimension(
        Anchor(face.corner(0), face.id),
        Anchor(b.corner(1), b.id, 1),
        name: b.name,
      );
      final door = GroupDoor(DoorHinge.left, axis(0), axis(2), angle: 110);
      final source = Editor(
        Project(
          'Source',
          [face, rail, other],
          [span(rail), span(other)],
        ).copy(groupNames: {1: 'Front'}, groupDoors: {1: door}),
      )..select(face.id);
      final target = Editor(
        Project('Target', [
          other.copy(group: 1),
        ]).copy(groupNames: {1: 'Frame'}),
      );
      target.pasteParts(Project.decode(source.selectedParts().encode()));
      expect(target.selection, {4});
      expect(target.project.assembly(4), {4, 5});
      expect(target.project.byId[5]!.hidden, isTrue);
      expect(target.project.groupNames, {1: 'Frame', 2: 'Front'});
      expect(target.project.groupDoors[2]!.toJson(), door.toJson());
      final dimension = target.project.dimensions.single;
      expect([dimension.a.beam, dimension.b.beam], [4, 5]);
      expect(
        dimension.length(target.project),
        span(rail).length(source.project),
      );
    },
  );

  test('A copied outer assembly can be ungrouped in the target project', () {
    final source =
        Editor(
            Project('Source', [
              panel(1).copy(group: 1),
              panel(2)
                  .copy(group: 1, hidden: true, origin: Vector3(10, 20, 48)),
              panel(3).copy(origin: Vector3(900, 0, 0)),
            ]).copy(
              groupNames: {1: 'Front'},
              groupDoors: {1: GroupDoor(DoorHinge.left, axis(0), axis(2))},
            ),
          )
          ..selectAll()
          ..group();
    final target = Editor(Project('Target', [panel(1).copy(group: 1)]));
    target.pasteParts(Project.decode(source.selectedParts().encode()));
    expect(target.project.assembly(2), {2, 3, 4});
    target.ungroup();
    expect(target.project.assembly(2), {2, 3});
    expect(target.project.byId[3]!.hidden, isTrue);
    expect(target.project.byId[4]!.group, isNull);
    final front = target.project.byId[2]!.group!;
    expect(front, isNot(1));
    expect(target.project.groupNames[front], 'Front');
    expect(target.project.groupDoors[front]!.hinge, DoorHinge.left);
  });

  test('An individually selected group member pastes as a standalone part', () {
    final board = panel(1).copy(group: 1);
    final source = Editor(
      Project('Cabinet', [
        board,
        board.copy(id: 2, origin: Vector3(500, 0, 0)),
      ]),
    )..select(1, individual: true);
    final target = Editor(
      Project('Small room', []).withWorkspace(Vector3(450, 225, 25)),
    );
    target.pasteParts(source.selectedParts());
    expect(target.single!.group, isNull);
    expect(target.single!.origin, Vector3(10, 5, 7));
    expect(target.single!.size, board.size);
  });
}
