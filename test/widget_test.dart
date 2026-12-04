import 'dart:ui' show Tristate;

import 'package:neprosto/editor/desk_text_field.dart';
import 'package:neprosto/editor/desktop.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neprosto/main.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/inspector.dart';
import 'package:neprosto/editor/hotkeys.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/scene.dart';
import 'package:neprosto/editor/drawing.dart';
import 'package:neprosto/editor/stock_axis.dart';
import 'package:neprosto/editor/step.dart';
import 'package:neprosto/editor/parts_list.dart';
import 'package:neprosto/editor/parts_panel.dart';
import 'package:neprosto/editor/part_finish.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart'
    show PhosphorIconsRegular;

import 'viewport_test_helpers.dart';

void main() {
  Offset screenCenter(Beam part, Camera camera, Size size) {
    final corners = part.corners.map((point) => camera.project(point, size));
    final bounds = corners
        .map((point) => Rect.fromPoints(point, point))
        .reduce((a, b) => a.expandToInclude(b));
    return bounds.center;
  }

  testWidgets(
    'Double-click centers a hidden row only when outlines are shown',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1200, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final project = Project.bench().edit({2}, (b) => b.copy(hidden: true));
      final editor = Editor(project)..select(1);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();

      final row = find.descendant(
        of: find.byType(PartsPanel),
        matching: find.text(project.byId[2]!.name),
      );
      final size = t.getSize(find.byKey(const Key('drawing')));
      final part = project.byId[2]!;
      final before = screenCenter(part, editor.camera, size);
      expect(before, isNot(size.center(Offset.zero)));
      for (final outlines in [false, true]) {
        editor.showHiddenOutlines = outlines;
        editor.refresh();
        await t.pumpAndSettle();
        await t.tap(row, kind: PointerDeviceKind.mouse);
        await t.pump(kDoubleTapMinTime);
        await t.tap(row, kind: PointerDeviceKind.mouse);
        await t.pumpAndSettle();
        final expected = outlines ? size.center(Offset.zero) : before;
        expect(
          (screenCenter(part, editor.camera, size) - expected).distance,
          lessThan(.001),
        );
        expect(editor.selection, {1});
        expect(editor.project, same(project));
        expect(find.byType(DeskDialog), findsNothing);
      }
    },
  );

  testWidgets(
    'Group titles select immediately, double-clicks frame, and arrows disclose',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1200, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final project = Project.bench()
          .edit({1, 2, 3}, (b) => b.copy(group: 1))
          .edit({1}, (b) => b.copy(origin: Vector3(2500, 0, 0), hidden: true))
          .edit({4}, (b) => b.copy(origin: Vector3(15000, 0, 0)));
      final editor = Editor(project)..select(4);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final size = t.getSize(find.byKey(const Key('drawing')));
      final initialCamera = editor.camera.copy();
      final header = find.byKey(const ValueKey('group-header-1'));
      final title = find.descendant(
        of: header,
        matching: find.text('Группа 1'),
      );
      final count = find.descendant(of: header, matching: find.text('3'));
      final member = find.byKey(const ValueKey(2));
      Finder arrow(IconData icon) =>
          find.descendant(of: header, matching: find.byIcon(icon));

      await t.tap(arrow(PhosphorIconsRegular.caretDown));
      await t.pump();
      expect(member, findsNothing);
      expect(editor.selection, {4});

      for (final collapsed in [true, false]) {
        editor.showHiddenOutlines = !collapsed;
        editor.select(4);
        await t.pumpAndSettle();
        final before = editor.camera.copy();
        await t.tap(title, kind: PointerDeviceKind.mouse);
        expect(editor.selection, {2, 3});
        await t.pump();
        expect(member, collapsed ? findsNothing : findsOneWidget);
        expect(editor.camera.scale, before.scale);
        expect(editor.camera.pan, before.pan);
        expect(editor.camera.target, before.target);
        if (!collapsed) {
          await t.tap(count, kind: PointerDeviceKind.mouse);
        }
        await t.pump(kDoubleTapMinTime);
        await t.tap(collapsed ? title : count, kind: PointerDeviceKind.mouse);
        await t.pumpAndSettle();
        expect(editor.selection, {2, 3});
        expect(member, collapsed ? findsNothing : findsOneWidget);
        final bounds =
            [
                  for (final b in project.beams)
                    if (b.group == 1 &&
                        (!b.hidden || editor.showHiddenOutlines))
                      for (final corner in b.corners)
                        editor.camera.project(corner, size),
                ]
                .map((p) => Rect.fromPoints(p, p))
                .reduce((a, b) => a.expandToInclude(b));
        expect(
          (bounds.center - size.center(Offset.zero)).distance,
          lessThan(.001),
        );
        expect((Offset.zero & size).contains(bounds.topLeft), isTrue);
        expect((Offset.zero & size).contains(bounds.bottomRight), isTrue);
        expect(editor.camera.scale, greaterThan(initialCamera.scale));
        expect(editor.project, same(project));

        if (collapsed) {
          final framed = editor.camera.copy();
          await t.tap(arrow(PhosphorIconsRegular.caretRight));
          await t.pump();
          expect(member, findsOneWidget);
          expect(editor.selection, {2, 3});
          expect(editor.camera.scale, framed.scale);
          expect(editor.camera.target, framed.target);
        }
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'Only user groups can be renamed and collapse by group ID',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1200, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final project = Project.bench().edit({1, 2}, (b) => b.copy(group: 1));
      final editor = Editor(Project.decode(project.encode()));
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final group = find.byKey(const ValueKey('group-header-1'));
      final ungrouped = find.byKey(const ValueKey('group-header-null'));
      final rename = find.byTooltip('Переименовать группу');
      expect(rename, findsNothing);
      expect(find.descendant(of: ungrouped, matching: rename), findsNothing);
      final title = find.text('Группа 1');
      final arrow = find.descendant(
        of: group,
        matching: find.byIcon(PhosphorIconsRegular.caretDown),
      );
      expect(t.getRect(title).left - t.getRect(arrow).right, greaterThan(4));
      await t.tap(arrow);
      await t.pumpAndSettle();
      final firstPart = find.text(project.byId[1]!.name);
      expect(firstPart, findsNothing);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(title));
      await t.pumpAndSettle();
      final pencil = find.descendant(of: group, matching: rename);
      final actions = find.descendant(
        of: group,
        matching: find.byType(DeskInlineIcon),
      );
      expect(actions, findsNWidgets(3));
      for (final action in actions.evaluate()) {
        final surface = find.descendant(
          of: find.byWidget(action.widget),
          matching: find.byType(Material),
        );
        expect(t.widget<Material>(surface).shape, isA<CircleBorder>());
        expect(t.widget<Material>(surface).color?.a ?? 0, 0);
        expect(t.getSize(surface), const Size.square(16));
      }
      final count = find.descendant(of: group, matching: find.text('2'));
      await mouse.moveTo(t.getCenter(count));
      await t.pumpAndSettle();
      expect(pencil.hitTestable(), findsOneWidget);
      expect(t.getCenter(pencil).dx, greaterThan(t.getRect(title).right));
      await mouse.moveTo(t.getCenter(pencil));
      await t.tap(pencil);
      await t.pumpAndSettle();
      final input = find.descendant(
        of: group,
        matching: find.byType(EditableText),
      );
      expect(find.byType(DeskDialog), findsNothing);
      expect(t.widget<EditableText>(input).focusNode.hasFocus, isTrue);
      await t.enterText(input, 'Черновик');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(input, findsNothing);
      expect(editor.canUndo, isFalse);
      await mouse.moveTo(t.getCenter(title));
      await t.pumpAndSettle();
      await t.tap(pencil);
      await t.pumpAndSettle();
      await t.enterText(input, '  Детали изделия  ');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('Детали изделия'), findsNWidgets(2));
      expect(firstPart, findsNothing);
      expect(Project.decode(editor.project.encode()).groupNames, {
        1: 'Детали изделия',
      });
      await t.tap(
        find.descendant(
          of: group,
          matching: find.byIcon(PhosphorIconsRegular.caretRight),
        ),
      );
      await t.pumpAndSettle();
      expect(firstPart, findsOneWidget);
      editor.undo();
      await t.pumpAndSettle();
      expect(title, findsOneWidget);
      expect(find.text('Детали изделия'), findsOneWidget);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('A collapsed group can reveal or hide its members in one edit', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1200, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final project = Project.bench()
        .edit({1, 2}, (b) => b.copy(group: 1, hidden: b.id == 1))
        .edit({3, 4}, (b) => b.copy(group: 2, hidden: true));
    final editor = Editor(project);
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();
    final header = find.byKey(const ValueKey('group-header-1'));
    Finder action(String tip) => find
        .descendant(of: header, matching: find.byTooltip(tip))
        .hitTestable();
    final show = action('Показать все детали группы');
    final hide = action('Скрыть все детали группы');
    final title = find.descendant(of: header, matching: find.text('Группа 1'));
    final count = find.descendant(of: header, matching: find.text('2'));
    final titleOrigin = t.getTopLeft(title);
    final countBounds = t.getRect(count);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final defaultHeader = find.byKey(const ValueKey('group-header-null'));
    final defaultHide = find
        .descendant(
          of: defaultHeader,
          matching: find.byTooltip('Скрыть все детали группы'),
        )
        .hitTestable();
    expect(defaultHide, findsNothing);
    await mouse.moveTo(t.getCenter(defaultHeader));
    await t.pumpAndSettle();
    expect(defaultHide, findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(defaultHide, findsNothing);
    expect(
      t.getRect(header).right - t.getRect(count).right,
      greaterThanOrEqualTo(12),
    );
    await t.tap(
      find.descendant(
        of: header,
        matching: find.byIcon(PhosphorIconsRegular.caretDown),
      ),
    );
    await t.pumpAndSettle();
    Set<int> hidden() => {
      for (final b in editor.project.beams)
        if (b.hidden) b.id,
    };
    expect(show, findsNothing);
    await mouse.moveTo(t.getCenter(title));
    await t.pumpAndSettle();
    expect(show, findsOneWidget);
    expect(t.getTopLeft(title), titleOrigin);
    expect(t.getRect(count), countBounds);
    await t.tap(show);
    await t.pumpAndSettle();
    expect(hidden(), {3, 4});
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(hide, findsNothing);
    editor.undo();
    await t.pumpAndSettle();
    expect(editor.project, same(project));
    editor.redo();
    await t.pumpAndSettle();

    await mouse.moveTo(t.getCenter(title));
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: hide,
        matching: find.byIcon(PhosphorIconsRegular.eyeSlash),
      ),
      findsOneWidget,
    );
    await t.tap(hide);
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: show,
        matching: find.byIcon(PhosphorIconsRegular.eye),
      ),
      findsOneWidget,
    );
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(hidden(), {1, 2, 3, 4});
    expect(show, findsNothing);
    await mouse.moveTo(t.getCenter(title));
    await t.pumpAndSettle();
    expect(show, findsOneWidget);
    await t.tap(show);
    await t.pumpAndSettle();
    expect(hidden(), {3, 4});
    expect(find.text(project.byId[1]!.name), findsNothing);
  });

  testWidgets('H hides the selection and the toolbar restores it', (t) async {
    await t.binding.setSurfaceSize(const Size(1200, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final e = Editor(Project.bench());
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final showAll = find.byTooltip('Показать все скрытые детали');
    expect(showAll, findsNothing);

    final original = e.project;
    e.select(1);
    e.select(2, multi: true);
    await t.sendKeyEvent(LogicalKeyboardKey.keyH);
    await t.pumpAndSettle();
    final hidden = e.project;
    expect(
      {
        for (final b in hidden.beams)
          if (b.hidden) b.id,
      },
      {1, 2},
    );
    expect(e.selection, isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.keyH);
    expect(e.project, same(hidden));
    await t.tap(showAll);
    await t.pumpAndSettle();
    expect(e.project.beams.where((b) => b.hidden), isEmpty);
    expect(showAll, findsNothing);

    e.undo();
    await t.pumpAndSettle();
    expect(e.project, same(hidden));
    expect(showAll, findsOneWidget);
    e.undo();
    expect(e.project, same(original));
  });

  testWidgets('Hidden parts can be outlined and restored from the parts tree', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1200, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final part = Project.bench().beams.first;
    final e = Editor(Project('Шкаф', [part]))..select(part.id);
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final tree = find.byType(PartsPanel);
    expect(
      find.descendant(of: tree, matching: find.text('Список деталей')),
      findsOneWidget,
    );
    DrawingPainter painter() =>
        t.widget<CustomPaint>(find.byKey(const Key('drawing'))).painter!
            as DrawingPainter;
    final hide = find.byTooltip('Скрыть деталь').hitTestable();
    final show = find.byTooltip('Показать деталь').hitTestable();
    final name = find.descendant(of: tree, matching: find.text(part.name));
    final namePosition = t.getRect(name);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    expect(hide, findsNothing);
    await mouse.moveTo(namePosition.center);
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: hide,
        matching: find.byIcon(PhosphorIconsRegular.eyeSlash),
      ),
      findsOneWidget,
    );
    expect(t.getRect(name), namePosition);
    final rowControl = find
        .ancestor(of: name, matching: find.byType(DeskControl))
        .first;
    expect(t.getRect(rowControl).contains(t.getCenter(hide)), isTrue);
    final buttonSurface = find.descendant(
      of: hide,
      matching: find.byType(Material),
    );
    expect(t.widget<Material>(buttonSurface).shape, isA<CircleBorder>());
    expect(t.getSize(buttonSurface), const Size.square(16));
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(hide, findsNothing);
    await mouse.moveTo(namePosition.center);
    await t.pumpAndSettle();
    final eyePosition = t.getCenter(hide);
    await mouse.moveTo(eyePosition);
    await mouse.down(eyePosition);
    await mouse.up();
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: show,
        matching: find.byIcon(PhosphorIconsRegular.eye),
      ),
      findsOneWidget,
    );
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: show,
        matching: find.byIcon(PhosphorIconsRegular.eyeClosed),
      ),
      findsOneWidget,
    );
    expect(e.selection, isEmpty);
    expect(painter().scene.faces, isEmpty);
    expect(painter().hiddenOutlines, isEmpty);
    expect(Project.decode(e.project.encode()).beams.single.hidden, isTrue);
    await t.tap(find.byTooltip('Настройки'));
    await t.pumpAndSettle();
    await t.tap(find.text('Чертёж').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Показать контуры'));
    await t.tap(find.text('Готово'));
    await t.pumpAndSettle();
    expect(painter().hiddenOutlines.single.id, part.id);
    final scene = painter().scene;
    final corner = e.camera.project(part.corner(0), scene.size);
    expect(scene.hit(corner), isNull);
    expect(scene.snap(corner), isNull);
    await t.tap(show);
    await t.pumpAndSettle();
    expect(hide, findsNothing);
    expect(painter().scene.faces, isNotEmpty);
    expect(painter().hiddenOutlines, isEmpty);
  });

  testWidgets('Shift+W previews a dimensioned part until a click places it', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1200, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final e = Editor(Project('Шкаф', [], [], LengthUnit.centimeter));
    e.setView(ViewAngle.front);
    final original = e.project;
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final drawing = find.byKey(const Key('drawing'));
    final pointer = t.getCenter(drawing) + const Offset(62, 43);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(pointer);
    await t.pump();
    Vector3 position(Offset point) => e.plane.quantize(
      e.camera.onPlane(
        point - t.getTopLeft(drawing),
        t.getSize(drawing),
        e.plane,
      )!,
      e.step.millimeters(e.project.unit),
    );
    Beam? preview() =>
        (t.widget<CustomPaint>(drawing).painter! as DrawingPainter).preview;
    Future<void> open() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyW);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      expect(find.text('Выбрать место'), findsOneWidget);
    }

    await open();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(e.project, same(original));
    expect(e.canUndo, isFalse);
    await open();
    await t.tap(find.text('Выбрать место'));
    await t.pumpAndSettle();
    await mouse.moveTo(pointer + const Offset(20, 10));
    await t.pump();
    expect(preview(), isNotNull);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(preview(), isNull);
    expect(e.tool, Tool.select);
    expect(e.project, same(original));
    expect(e.canUndo, isFalse);
    await open();
    for (final (i, value) in ['45+5', '7', '2'].indexed) {
      await t.enterText(
        find.descendant(
          of: find.byKey(ValueKey('dialog-size-$i')),
          matching: find.byType(EditableText),
        ),
        value,
      );
    }
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(e.project, same(original));
    await mouse.moveTo(pointer);
    await t.pump();
    expect(preview()!.origin, position(pointer));
    expect(preview()!.size, Vector3(500, 70, 20));
    await mouse.moveTo(t.getCenter(find.text('Список деталей')));
    await t.pump();
    expect(preview(), isNull);
    final destination = pointer + const Offset(-105, 60);
    await mouse.moveTo(destination);
    await t.pump();
    expect(preview()!.origin, position(destination));
    expect(e.project, same(original));
    expect(e.canUndo, isFalse);
    await mouse.down(destination);
    await mouse.up();
    await t.pumpAndSettle();
    expect(preview(), isNull);
    expect(e.project.beams, hasLength(1));
    expect(e.single!.size, Vector3(500, 70, 20));
    expect(e.single!.origin, position(destination));
    expect(e.single!.across, e.plane.v);
    e.undo();
    expect(e.project, same(original));
  });

  testWidgets('Q and Command-Q fit one part between the nearest supports', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1300, 820));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final part = Beam(
      1,
      'Стойка',
      Vector3(40, 0, 20),
      Vector3(30, 15, 10),
      axis(2),
      axis(0),
    );
    final project = Project('Рама', [
      part,
      part.copy(id: 2, origin: Vector3(0, 0, 20)),
      part.copy(id: 3, origin: Vector3(90, 0, 20)),
      part.copy(id: 4, origin: Vector3(110, 0, 20)),
      part.copy(id: 5, origin: Vector3(40, 0, -40)),
      part.copy(id: 6, origin: Vector3(40, 0, 80)),
    ]);
    final e = Editor(project)..select(1);
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.keyQ);
    final widened = e.project;
    expect(e.single!.origin, Vector3(15, 0, 20));
    expect(e.single!.size, Vector3(30, 75, 10));
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyQ);
    expect(e.single!.origin, Vector3(15, 0, -10));
    expect(e.single!.size, Vector3(90, 75, 10));
    expect(e.project.beams.skip(1), project.beams.skip(1));
    await t.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    expect(e.project, same(widened));
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    expect(e.project, same(project));
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  });

  testWidgets('The inspector and on-canvas editor respect dimension locks', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1320, 820));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final e = Editor(Project.bench())
      ..select(1)
      ..setView(ViewAngle.top);
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final drawing = find.byKey(const Key('drawing'));
    Future<Offset> doubleClickLabel(LogicalKeyboardKey mod) async {
      final painter = t.widget<CustomPaint>(drawing).painter! as DrawingPainter;
      final pointer =
          t.getTopLeft(drawing) +
          painter.stockLabels[StockAxis.thickness]!.center;
      await t.sendKeyDownEvent(mod);
      await t.tapAt(pointer);
      await t.pump(const Duration(milliseconds: 90));
      await t.tapAt(pointer);
      await t.sendKeyUpEvent(mod);
      await t.pumpAndSettle();
      return pointer;
    }

    final field = find.descendant(
      of: find.byKey(const Key('canvas-size-input')),
      matching: find.byType(DeskTextField),
    );
    final thickness = find.descendant(
      of: find.byKey(const Key('size-1-2')),
      matching: find.byType(DeskTextField),
    );
    final lock = find.byTooltip('Блокировать размер · Толщина');
    await t.ensureVisible(lock);
    await t.tap(lock);
    await t.pumpAndSettle();
    expect(t.widget<DeskTextField>(thickness).enabled, isFalse);
    await t.tap(thickness);
    await t.pumpAndSettle();
    expect(t.widget<DeskTextField>(thickness).focusNode!.hasFocus, isFalse);
    await doubleClickLabel(LogicalKeyboardKey.metaLeft);
    expect(field, findsNothing);
    expect(e.message, 'Размер заблокирован');

    await t.tap(find.byTooltip('Разблокировать размер · Толщина'));
    await t.pumpAndSettle();
    expect(t.widget<DeskTextField>(thickness).enabled, isTrue);
    await t.enterText(thickness, '44');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(e.single!.size.z, 44);
    final unlocked = e.project;
    for (final (mod, key) in [
      (LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.enter),
      (LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.escape),
    ]) {
      final pointer = await doubleClickLabel(mod);
      expect(field, findsOneWidget);
      expect((t.getCenter(field) - pointer).distance, lessThan(1));
      await t.enterText(field, '4*10+12');
      await t.pump();
      if (key == LogicalKeyboardKey.enter) {
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(t.widget<DeskTextField>(field).controller!.text, '52');
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        expect(e.single!.size.z, 52);
        e.undo();
        await t.pumpAndSettle();
      } else {
        await t.sendKeyEvent(key);
        await t.pumpAndSettle();
      }
      expect(field, findsNothing);
      expect(e.project, same(unlocked));
      expect(e.single!.id, 1);
    }
  });

  testWidgets(
    'Parts list shows exact names, stock dimensions and quantities in flat rows',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1320, 820));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final beam = Beam(
        1,
        'Полка 1',
        Vector3.zero(),
        Vector3(600, 80, 15),
        axis(0),
        axis(1),
      );
      final e = Editor(
        Project('Шкаф', [
          beam,
          beam.copy(id: 2, name: 'Полка 2', origin: Vector3(0, 0, 100)),
          beam.copy(id: 4, holes: [PanelHole(40, 20, 6)]),
          beam.copy(id: 5, size: Vector3(720, 80, 15)),
          beam.copy(
            id: 3,
            name: 'Скос',
            startCut: (y: 40, z: 0),
            origin: Vector3(0, 0, 200),
          ),
        ]),
      );
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      await t.tap(find.text('Список деталей'));
      await t.pumpAndSettle();
      Finder inside(String text) => find.descendant(
        of: find.byType(PartsList),
        matching: find.text(text),
      );
      Finder partRow(String name, String length) => find.ancestor(
        of: inside(name),
        matching: find.ancestor(of: inside(length), matching: find.byType(Row)),
      );
      final repeated = partRow('Полка 1', '600');
      expect(inside('Полка 1'), findsNWidgets(2));
      expect(partRow('Полка 1', '720'), findsOneWidget);
      expect(partRow('Полка 2', '600'), findsOneWidget);
      expect(partRow('Скос', '620'), findsOneWidget);
      expect(
        find.descendant(of: repeated, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: inside('Полка 1'), matching: find.byType(DeskButton)),
        findsNothing,
      );
      const channel = MethodChannel('plugins.flutter.io/file_selector');
      final messenger = t.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(inside('Для БАЗИС-Раскрой'), findsNothing);
      await t.tap(inside('Экспорт в Excel'));
      await t.pumpAndSettle();
      expect(
        calls.single.arguments['suggestedName'],
        'Шкаф — список деталей.xlsx',
      );
      expect(inside('Файл Excel сохранён'), findsNothing);
      final search = find.descendant(
        of: find.byType(DeskSearchField),
        matching: find.byType(EditableText),
      );
      await t.enterText(search, 'Полка 1');
      await t.pumpAndSettle();
      expect(find.textContaining('Найдено 3 из 5'), findsOneWidget);
      expect(inside('Полка 2'), findsNothing);
      await t.enterText(search, 'Несуществующая');
      await t.pumpAndSettle();
      final exportButton = find.ancestor(
        of: inside('Экспорт в Excel'),
        matching: find.byType(DeskButton),
      );
      expect(t.widget<DeskButton>(exportButton).onPressed, isNull);
    },
  );

  testWidgets('Timber totals combine swapped section sides in linear meters', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1320, 820));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final beam = Beam(
      1,
      'Рейка',
      Vector3.zero(),
      Vector3(1000, 30, 40),
      axis(0),
      axis(1),
    );
    final project = Project('Стеллаж', [
      beam,
      beam.copy(
        id: 2,
        name: 'Рейка со скосом',
        size: Vector3(900, 40, 30),
        startCut: (y: 40, z: 0),
      ),
      beam.copy(id: 3, size: Vector3(80, 40, 30), hidden: true),
      beam.copy(id: 4, name: 'Опора', size: Vector3(780, 40, 40)),
      beam.copy(id: 5, finish: FinishPreset.oakBoard.finish),
      beam.copy(id: 6, finish: FinishPreset.aluminum.finish),
    ]);
    await t.pumpWidget(NeprostoApp(editor: Editor(project)));
    await t.pumpAndSettle();
    await t.tap(find.text('Список деталей'));
    await t.pumpAndSettle();
    final dialog = find.byType(PartsList);
    Finder inside(String text) =>
        find.descendant(of: dialog, matching: find.text(text));
    await t.tap(inside('Погонаж дерева'));
    await t.pumpAndSettle();
    final section = inside('30 × 40 мм');
    final row = find.ancestor(of: section, matching: find.byType(Row)).first;
    expect(section, findsOneWidget);
    expect(inside('40 × 30 мм'), findsNothing);
    expect(find.descendant(of: row, matching: find.text('3')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('2')), findsOneWidget);
    expect(inside('40 × 40 мм'), findsOneWidget);
    expect(inside('0,78'), findsOneWidget);

    final search = find.descendant(
      of: find.byType(DeskSearchField),
      matching: find.byType(EditableText),
    );
    await t.enterText(search, 'скосом');
    await t.pumpAndSettle();
    expect(section, findsOneWidget);
    expect(inside('40 × 40 мм'), findsNothing);
    expect(inside('0,92'), findsOneWidget);
    expect(find.textContaining('Найдено 1 из 4'), findsOneWidget);
  });

  for (final snap in [true, false]) {
    testWidgets('Place by anchor moves between drawing points (snap $snap)', (
      t,
    ) async {
      await t.binding.setSurfaceSize(const Size(1320, 950));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final part = Beam(
        1,
        'Полка',
        Vector3(0, 0, 40),
        Vector3(220, 100, 30),
        axis(0),
        axis(1),
      );
      final support = part.copy(
        id: 2,
        name: 'Опора',
        origin: Vector3(340, 140, 100),
      );
      final project = Project('Стенд', [part, support]);
      final e = Editor(project)
        ..setView(ViewAngle.top)
        ..select(part.id)
        ..snap = snap
        ..snapMode = snap ? SnapMode.auto : SnapMode.surface;
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final inspector = find.byType(Inspector);
      final button = find.text('Поставить по опоре');
      await t.scrollUntilVisible(
        button.hitTestable(),
        200,
        scrollable: find
            .descendant(of: inspector, matching: find.byType(Scrollable))
            .first,
      );
      await t.tap(button);
      await t.pumpAndSettle();
      expect(e.tool, Tool.move);
      expect(
        find.descendant(of: inspector, matching: find.byType(EditableText)),
        findsNothing,
      );
      expect(
        find.descendant(of: inspector, matching: find.text('Повернуть')),
        findsNothing,
      );
      Finder step(int number) => find.descendant(
        of: inspector,
        matching: find.textContaining('$number из 2.'),
      );
      expect(step(1), findsOneWidget);
      final drawing = find.byKey(const Key('drawing'));
      Offset screen(Vector3 point) =>
          t.getTopLeft(drawing) + e.camera.project(point, t.getSize(drawing));
      final from = part.pointAt(Vector3(.26, .33, 1));
      final to = snap
          ? support.corner(7)
          : support.pointAt(Vector3(.32, .27, 1));
      final destination =
          screen(to) + (snap ? const Offset(-2, 2) : Offset.zero);
      await t.tapAt(screen(support.pointAt(Vector3.all(.5))));
      expect(e.first, isNull);
      await t.tapAt(screen(from));
      await t.pumpAndSettle();
      expect(e.first?.beam, part.id);
      expect(step(2), findsOneWidget);
      expect(e.project, same(project));
      expect(e.canUndo, isFalse);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(destination);
      await t.pump();
      final roundedFrom = Vector3(57, 33, 70);
      final roundedTo = snap ? to : Vector3(410, 167, 130);
      final expected = part.origin + (roundedTo - roundedFrom);
      expect(e.preview!.origin.distanceTo(expected), lessThan(.0001));
      await mouse.removePointer();
      await t.tapAt(destination);
      await t.pumpAndSettle();
      expect(e.tool, Tool.select);
      expect(
        find.descendant(of: inspector, matching: find.text('Размеры детали')),
        findsOneWidget,
      );
      expect(e.single!.origin.distanceTo(expected), lessThan(.0001));
      expect(e.project.byId[2], same(support));
      e.undo();
      expect(e.project, same(project));
    });
  }

  testWidgets(
    'Anchor placement responds to its assigned key and Esc restores the inspector',
    (t) async {
      await t.binding.setSurfaceSize(const Size(900, 650));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench());
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.keyM);
      await t.pumpAndSettle();
      final inspector = find.byType(Inspector);
      Finder inside(String text) =>
          find.descendant(of: inspector, matching: find.text(text));
      expect(inside('Поставить по опоре'), findsOneWidget);
      expect(inside('Работа с чертежом'), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(e.tool, Tool.select);
      e.hotkeys = e.hotkeys.assign(Command.move, (
        key: LogicalKeyboardKey.keyK,
        primary: false,
        shift: false,
        alt: false,
      ));
      e.select(1);
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        inside('Поставить по опоре').hitTestable(),
        180,
        scrollable: find
            .descendant(of: inspector, matching: find.byType(Scrollable))
            .first,
      );
      expect(inside('K'), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.pumpAndSettle();
      expect(inside('Отмена').hitTestable(), findsOneWidget);
      expect(inside(e.single!.name), findsOneWidget);
      await t.tap(inside('Отмена'));
      await t.pumpAndSettle();
      expect(e.tool, Tool.select);
      expect(e.canUndo, isFalse);
    },
  );

  testWidgets(
    'Offset fields measure from the reference plane to a part or group',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1320, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final project = Project.bench().rotate({9}, axis(2), 30);
      final e = Editor(project)
        ..select(9)
        ..setView(ViewAngle.top);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      DrawingPainter painter() =>
          t.widget<CustomPaint>(drawing).painter! as DrawingPainter;
      Finder field(int dim) => find.byKey(ValueKey('position-$dim'));
      expect(painter().positionGuide, isNull);
      await t.ensureVisible(field(0));
      await t.tap(field(0));
      await t.pumpAndSettle();
      final bounds = Bounds3.points(e.single!.corners);
      final origin = Vector3(bounds.low.x, bounds.high.y, bounds.low.z);
      final offsets = [origin.x, 360 - origin.y, origin.z];
      for (var dim = 0; dim < 3; dim++) {
        if (dim > 0) {
          await t.sendKeyEvent(LogicalKeyboardKey.tab);
          await t.pumpAndSettle();
        }
        final guide = painter().positionGuide!;
        expect(guide.axis, dim);
        expect(guide.to[dim], origin[dim]);
        expect(e.single!.corners, contains(guide.to));
        expect(guide.from[dim], closeTo(dim == 1 ? project.rearY : 0, .001));
        expect(guide.to - guide.from, offsetDirection(dim) * offsets[dim]);
        final input = find.descendant(
          of: field(dim),
          matching: find.byType(EditableText),
        );
        expect(
          t.widget<EditableText>(input).controller.text,
          e.displayUnit.format(offsets[dim]),
        );
        final start = painter().project(guide.from),
            end = painter().project(guide.to);
        final color = painter().colors.axisColor(dim).toARGB32();
        for (final (method, first, second) in [
          (#drawLine, start, end),
          (#drawCircle, start, 5.0),
          (#drawCircle, end, 3.0),
        ]) {
          expect(
            t.renderObject(drawing),
            paints..something(
              (call, args) =>
                  call == method &&
                  args[0] == first &&
                  args[1] == second &&
                  (args[2] as Paint).color.toARGB32() == color,
            ),
          );
        }
      }
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(painter().positionGuide, isNull);
      expect(e.canUndo, isFalse);
      e.select(5, multi: true);
      await t.pumpAndSettle();
      await t.ensureVisible(field(1));
      await t.tap(field(1));
      await t.pumpAndSettle();
      final group = Bounds3.points(e.selected.expand((b) => b.corners));
      final guide = painter().positionGuide!;
      expect(guide.axis, 1);
      expect(guide.from.y, project.rearY);
      expect(guide.to.y, group.high.y);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pumpAndSettle();
      final moved = painter().positionGuide!;
      expect(moved.axis, 1);
      final expected = guide.to - axis(1) * e.step.millimeters(e.displayUnit);
      expect(moved.to.distanceTo(expected), lessThan(.001));
    },
  );

  testWidgets(
    'Align to reference joins a corner and an edge midpoint in either order',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final part = Beam(
        1,
        'Полка',
        Vector3.zero(),
        Vector3(100, 36, 16),
        axis(0),
        axis(1),
      );
      final support = part.copy(
        id: 2,
        name: 'Опора',
        origin: Vector3(150, 60, 30),
      );
      final project = Project('Стенд', [part, support]);
      final e = Editor(project)
        ..select(1)
        ..setView(ViewAngle.top)
        ..fitRequested = false;
      e.camera.target = Vector3(125, 50, 0);
      e.camera.scale = 2;
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      DrawingPainter painter() =>
          t.widget<CustomPaint>(drawing).painter! as DrawingPainter;
      Offset screen(Vector3 p) => t.getTopLeft(drawing) + painter().project(p);
      final corner = part.corner(7),
          middle = support.pointAt(Vector3(.5, 0, 1));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      Future<void> hoverAnchor(Vector3 at, String label) async {
        await mouse.moveTo(screen(at) + const Offset(1, 1));
        await t.pump();
        final paint = painter();
        expect(paint.hover?.displayLabel, label);
        expect(paint.hover!.point.distanceTo(at), lessThan(.001));
        expect(
          t.renderObject(drawing),
          paints..something(
            (method, args) =>
                method == #drawCircle &&
                args[1] == 5 &&
                ((args[0] as Offset) - paint.project(at)).distance < .001,
          ),
        );
      }

      for (final supportFirst in [false, true]) {
        await t.tap(find.text('Выровнять по опоре…'));
        await t.pumpAndSettle();
        if (supportFirst) {
          await t.tap(find.text('На чертеже'));
          await t.pumpAndSettle();
        }
        final a = supportFirst ? middle : corner,
            b = supportFirst ? corner : middle;
        await hoverAnchor(a, supportFirst ? 'Середина ребра' : 'Угол');
        await t.tapAt(screen(a));
        await t.pump();
        expect(e.first?.point, a);
        expect(e.project, same(project));
        await t.tapAt(screen(Vector3(-18, -18, 0)));
        expect(e.first?.point, a);
        expect(e.canUndo, isFalse);
        await hoverAnchor(b, supportFirst ? 'Угол' : 'Середина ребра');
        expect(painter().alignmentSupport?.id, support.id);
        expect(painter().preview!.corner(7).distanceTo(middle), lessThan(.001));
        await t.tapAt(screen(b));
        await t.pumpAndSettle();
        expect(e.tool, Tool.select);
        expect(e.single!.corner(7).distanceTo(middle), lessThan(.001));
        expect(e.project.byId[2], same(support));
        e.undo();
        await t.pumpAndSettle();
        expect(e.project, same(project));
        expect(e.canUndo, isFalse);
      }
      await mouse.removePointer();
    },
  );

  testWidgets(
    'Holding the alignment modifier temporarily picks a support on the drawing',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1100, 760));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final project = Project.bench();
      final e = Editor(project)
        ..setView(ViewAngle.top)
        ..select(9)
        ..beginAlignment();
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final modifier = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      final drawing = find.byKey(const Key('drawing'));
      Offset board(int id) =>
          t.getTopLeft(drawing) +
          e.camera.project(
            project.byId[id]!.pointAt(Vector3(.5, .5, 1)),
            t.getSize(drawing),
          );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.text('На чертеже')));
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(modifier);
      await mouse.moveTo(board(2));
      await t.pumpAndSettle();
      expect(e.alignmentSupport?.id, 2);
      await t.tapAt(board(2));
      await t.sendKeyUpEvent(modifier);
      await t.pumpAndSettle();
      expect(e.referenceId, 2);
      expect(e.single?.id, 9);
      final field = find.byKey(const Key('placement-offset'));
      await t.enterText(field, '27');
      await t.pumpAndSettle();
      await mouse.moveTo(board(3));
      await t.sendKeyDownEvent(modifier);
      await t.pumpAndSettle();
      expect(e.alignmentSupport?.id, 3);
      expect(e.previewPlacement, isNull);
      await t.sendKeyUpEvent(modifier);
      await t.pumpAndSettle();
      expect(e.alignmentSupport?.id, 2);
      expect(e.previewPlacement, isNotNull);
      expect(e.manualOffset, 27);
      expect(e.project, same(project));
      expect(e.canUndo, isFalse);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(e.tool, Tool.select);
      expect(e.displayed, same(project));
      expect(find.text('На чертеже'), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'Aligning to a support waits for a reference, a placement and confirmation',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1320, 850));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench())..select(9);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final original = e.project;
      final drawing = find.byKey(const Key('drawing'));
      expect(find.text('Выравнивание'), findsNothing);
      expect(find.text('Перемещаемая деталь'), findsNothing);
      expect(find.text('Размеры детали'), findsOneWidget);
      final positionField = find.byKey(const Key('position-0'));
      final positionRect = t.getRect(positionField.hitTestable());
      await t.tap(find.text('Выровнять по опоре…'));
      await t.pumpAndSettle();
      expect(e.tool, Tool.align);
      expect(find.text('Выравнивание'), findsOneWidget);
      expect(find.text('Размеры детали'), findsOneWidget);
      expect(t.getRect(positionField), positionRect);
      expect(
        positionRect.top,
        greaterThan(t.getRect(find.text('Применить')).bottom),
      );
      expect(positionField.hitTestable(), findsNothing);
      final positionInput = find.descendant(
        of: positionField,
        matching: find.byType(EditableText),
      );
      expect(
        t.widget<EditableText>(positionInput).focusNode.canRequestFocus,
        isFalse,
      );
      final pickButton = find.ancestor(
        of: find.text('На чертеже'),
        matching: find.byType(DeskButton),
      );
      expect(
        find.descendant(of: pickButton, matching: find.byType(Text)),
        findsOneWidget,
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      final colors = <Color>{};
      for (final option in ['front', 'middle', 'back']) {
        await mouse.moveTo(t.getCenter(find.byKey(ValueKey('align-$option'))));
        await t.pumpAndSettle();
        final painter =
            t.widget<CustomPaint>(drawing).painter! as DrawingPainter;
        expect(painter.preview, isNotNull);
        expect(painter.alignmentSupport?.id, 5);
        colors.add(painter.previewColor);
        expect(painter.scene.project, same(original));
        expect(e.canUndo, false);
      }
      expect(colors, hasLength(3));
      await mouse.moveTo(Offset.zero);
      await mouse.removePointer();
      await t.pumpAndSettle();
      expect(
        (t.widget<CustomPaint>(drawing).painter! as DrawingPainter).preview,
        isNull,
      );
      expect(
        (t.widget<CustomPaint>(drawing).painter! as DrawingPainter)
            .alignmentSupport
            ?.id,
        5,
      );
      await t.tap(find.text('На чертеже'));
      await t.pumpAndSettle();
      expect(e.referenceId, isNull);
      expect(e.displayed, same(original));
      expect(e.canUndo, false);
      await t.tap(find.text('Ножка 1').first);
      await t.pumpAndSettle();
      expect(e.referenceId, 5);
      expect(e.displayed, same(original));
      expect(e.canUndo, false);
      await t.tap(find.byKey(const ValueKey('align-front')));
      await t.pumpAndSettle();
      expect(e.project, same(original));
      expect(e.displayed.byId[9]!.origin.y, 25);
      expect(e.canUndo, false);
      await t.tap(find.text('Отмена'));
      await t.pumpAndSettle();
      expect(e.displayed, same(original));
      expect(e.tool, Tool.select);
      expect(e.alignmentSupport, isNull);
      await t.tap(find.text('Выровнять по опоре…'));
      await t.pumpAndSettle();
      await t.tap(find.text('На чертеже'));
      await t.tap(find.text('Ножка 1').first);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('align-front')));
      await t.pumpAndSettle();
      await t.tap(find.text('Применить'));
      await t.pumpAndSettle();
      expect(e.project.byId[9]!.origin.y, 25);
      expect(e.tool, Tool.select);
      expect(find.text('Выравнивание'), findsNothing);
      e.undo();
      expect(e.project, same(original));
    },
  );

  testWidgets(
    'Closing the compact alignment panel discards the preview and returns to part properties',
    (t) async {
      await t.binding.setSurfaceSize(const Size(980, 350));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final original = Project.bench();
      final e = Editor(original)..select(9);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      await t.tap(find.text('Выровнять по опоре…'));
      await t.pumpAndSettle();
      final close = find.descendant(
        of: find.byType(Inspector),
        matching: find.byTooltip('Закрыть'),
      );
      final apply = find.text('Применить');
      final closePosition = t.getCenter(close);
      expect(
        closePosition.dx,
        greaterThan(t.getRect(find.text('Выравнивание')).right),
      );
      final applyPosition = t.getCenter(apply);
      final offset = find.byKey(const Key('placement-offset'));
      await t.ensureVisible(offset);
      await t.enterText(offset, '27');
      await t.pumpAndSettle();
      expect(e.displayed.byId[9]!.origin, isNot(original.byId[9]!.origin));
      expect(t.getCenter(close.hitTestable()), closePosition);
      expect(t.getCenter(apply.hitTestable()), applyPosition);
      await t.tap(close);
      await t.pumpAndSettle();
      expect(find.text('Выравнивание'), findsNothing);
      expect(find.text('Выровнять по опоре…'), findsOneWidget);
      expect(e.tool, Tool.select);
      expect(e.single?.id, 9);
      expect(e.displayed, same(original));
      expect(e.canUndo, isFalse);
    },
  );

  testWidgets('Alignment previews offsets and moves only the selected part', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1320, 850));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final e = Editor(Project.bench())..select(9);
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final before = e.project;
    await t.tap(find.text('Выровнять по опоре…'));
    await t.pumpAndSettle();
    expect(find.text('Перемещаемая деталь'), findsNothing);
    expect(find.byTooltip('Выбрать перемещаемую деталь'), findsNothing);
    await t.tap(find.byTooltip('Выбрать опорную деталь из списка'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ножка 2').last);
    await t.pumpAndSettle();
    expect(e.single?.id, 9);
    expect(e.referenceId, 6);
    expect(e.project, same(before));
    final width = find.text('По ширине'), thickness = find.text('По толщине');
    expect(width, findsOneWidget);
    await t.tap(thickness);
    await t.pumpAndSettle();
    expect(e.alignThickness, isTrue);
    expect(find.text('Отступ от нижнего края опоры'), findsOneWidget);
    expect(find.byIcon(PhosphorIconsRegular.alignBottom), findsOneWidget);
    expect(find.byIcon(PhosphorIconsRegular.alignTop), findsOneWidget);
    final slide = await t.startGesture(
      t.getCenter(thickness),
      kind: PointerDeviceKind.mouse,
    );
    await slide.moveBy(const Offset(-24, 0));
    await t.pump();
    await slide.moveTo(t.getCenter(width));
    await slide.up();
    await t.pumpAndSettle();
    expect(e.alignThickness, isFalse);
    expect(e.referenceId, 6);
    final offsetLabel = find.text('Отступ от переднего края опоры');
    final offsetBox = find.byKey(const Key('placement-offset'));
    expect(t.getSize(offsetBox).width, 92);
    expect(
      t.getRect(offsetBox).left - t.getRect(offsetLabel).right,
      greaterThanOrEqualTo(6),
    );
    expect(find.text('0 — заподлицо, минус — выступ'), findsNothing);
    expect(e.displayed, same(before));
    expect(e.canUndo, isFalse);
    final field = find.descendant(
      of: find.byKey(const Key('placement-offset')),
      matching: find.byType(DeskTextField),
    );
    await t.enterText(field, '-25/2');
    await t.pumpAndSettle();
    expect(e.manualOffset, -13);
    expect(e.project, same(before));
    final expected = e.displayed.byId[9]!.origin;
    await t.enterText(field, '8/0');
    await t.pumpAndSettle();
    expect(find.text('Проверьте выражение'), findsOneWidget);
    expect(
      t
          .widget<DeskButton>(
            find.ancestor(
              of: find.text('Применить'),
              matching: find.byType(DeskButton),
            ),
          )
          .onPressed,
      isNull,
    );
    await t.enterText(field, '-25/2');
    await t.pump();
    await t.tap(find.text('Применить'));
    await t.pumpAndSettle();
    expect(e.single!.origin, expected);
    expect(e.single!.id, 9);
    for (final part in before.beams.where((part) => part.id != 9)) {
      expect(e.project.byId[part.id]!.origin, part.origin);
    }
    expect(e.suggestedPlacement?.reference.id, 6);
    await t.tap(find.text('Ножка 1').first);
    await t.pumpAndSettle();
    expect(e.single?.id, 5);
    await t.tap(find.text('Выровнять по опоре…'));
    await t.pumpAndSettle();
    // A post's width is along X, so its controls show left and right edges.
    await t.tap(find.text('По ширине'));
    await t.pumpAndSettle();
    expect(find.byIcon(PhosphorIconsRegular.alignLeft), findsOneWidget);
    expect(
      find.byIcon(PhosphorIconsRegular.alignCenterHorizontal),
      findsOneWidget,
    );
    expect(find.byIcon(PhosphorIconsRegular.alignRight), findsOneWidget);
    e.undo();
    expect(e.project, same(before));
  });

  testWidgets(
    'Right click acts on selected boards together and right drag pans the top view',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1320, 850));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench())..setView(ViewAngle.top);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      Offset board(int id) =>
          t.getTopLeft(drawing) +
          e.camera.project(
            e.project.byId[id]!.pointAt(Vector3.all(.5)),
            t.getSize(drawing),
          );
      Future<void> rightClick(Offset position) async {
        final g = await t.startGesture(
          position,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await g.up();
        await t.pumpAndSettle();
      }

      final original = e.project;
      await t.tapAt(board(1));
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (final id in [2, 3, 4]) {
        await t.tapAt(board(id));
        await t.pump();
      }
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await rightClick(board(3));
      final buildInPlane = find.text('Строить в этой плоскости');
      await t.tap(buildInPlane);
      await t.pumpAndSettle();
      final clickedBoard = e.project.byId[3]!;
      expect(e.plane.normal, clickedBoard.up);
      expect(e.plane.origin.z, clickedBoard.pointAt(Vector3.all(1)).z);
      expect(e.selection, {1, 2, 3, 4});
      expect(e.canUndo, false);
      await rightClick(board(3));
      expect(find.text('Сгруппировать'), findsOneWidget);
      await t.tap(find.text('Сгруппировать'));
      await t.pumpAndSettle();
      expect(e.project.assembly(3), {1, 2, 3, 4});

      final seat = find.text('Планка сиденья 2').first;
      final leg = find.text('Ножка 1').first;
      final innerHeader = find.byKey(
        ValueKey('group-header-${e.selectedGroup}'),
      );
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.tap(leg);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      await rightClick(t.getCenter(seat));
      await t.tap(find.text('Сгруппировать'));
      await t.pumpAndSettle();
      expect(e.project.assembly(5), {1, 2, 3, 4, 5});
      expect(innerHeader, findsNothing);
      await rightClick(t.getCenter(seat));
      await t.tap(find.text('Разгруппировать'));
      await t.pumpAndSettle();
      expect(e.project.assembly(3), {1, 2, 3, 4});
      expect(e.project.assembly(5), {5});
      expect(innerHeader, findsOneWidget);

      await t.tap(seat);
      await t.pumpAndSettle();
      await rightClick(t.getCenter(seat));
      expect(buildInPlane, findsNothing);
      expect(find.text('Сгруппировать'), findsNothing);
      await t.tap(find.text('Разгруппировать'));
      await t.pumpAndSettle();
      expect(e.selected.every((b) => b.group == null), isTrue);
      for (var i = 0; i < 4; i++) {
        e.undo();
      }
      expect(e.project, same(original));
      await t.pumpAndSettle();
      await rightClick(t.getCenter(leg));
      expect(e.selection, {5});
      expect(find.text('Название и размеры…'), findsOneWidget);
      await t.tap(find.text('Дублировать'));
      await t.pumpAndSettle();
      expect(e.project.beams, hasLength(original.beams.length + 1));
      final at = board(2);
      final pan = e.camera.pan;
      final drag = await t.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await drag.moveBy(const Offset(45, 15));
      await drag.up();
      await t.pumpAndSettle();
      expect(e.activeView, ViewAngle.top);
      expect(e.camera.pan - pan, const Offset(45, 15));
      expect(find.text('Дублировать'), findsNothing);
      final empty = t.getBottomRight(drawing) - const Offset(10, 10);
      await rightClick(empty);
      expect(buildInPlane, findsNothing);
      await t.tap(find.text('Новая деталь здесь'));
      await t.pumpAndSettle();
      expect(e.project.beams, hasLength(original.beams.length + 2));
    },
  );

  testWidgets(
    'Double clicking wood opens a local size editor with cancel and atomic apply',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1350, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench().withWorkspace(Vector3(1200, 360, 450)))
        ..setView(ViewAngle.top);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final d = find.byKey(const Key('drawing')), before = e.project;
      final at =
          t.getTopLeft(d) +
          e.camera.project(Vector3(240, 40, 450), t.getSize(d));
      Future<void> open() async {
        await t.tapAt(at);
        await t.pump(const Duration(milliseconds: 90));
        await t.tapAt(at);
        await t.pumpAndSettle();
        expect(find.byType(DeskDialog), findsOneWidget);
      }

      Finder input(int i) => find.descendant(
        of: find.byKey(ValueKey('dialog-size-$i')),
        matching: find.byType(DeskTextField),
      );
      Finder position(int i) => find.descendant(
        of: find.byKey(ValueKey('dialog-position-$i')),
        matching: find.byType(DeskTextField),
      );
      Finder lock(StockAxis axis, {bool locked = false}) => find.descendant(
        of: find.byType(DeskDialog),
        matching: find.byTooltip(
          '${locked ? 'Разблокировать' : 'Блокировать'} размер · ${axis.label}',
        ),
      );
      await open();
      expect(e.highlightedSize, 0);
      DrawingPainter painter() =>
          t.widget<CustomPaint>(d).painter! as DrawingPainter;
      expect(painter().positionGuide, isNull);
      expect(find.text('Тип детали'), findsNothing);
      for (final (i, label) in [
        'X · слева',
        'Y · от стенки',
        'Z · от пола',
      ].indexed) {
        expect(
          find.descendant(
            of: find.byType(DeskDialog),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
        expect(
          t.widget<DeskTextField>(position(i)).controller!.text,
          ['0', '276', '414'][i],
        );
      }
      expect(
        find.descendant(
          of: find.byType(DeskDialog),
          matching: find.byIcon(PhosphorIconsRegular.pencilSimple),
        ),
        findsNothing,
      );
      await t.tap(lock(StockAxis.thickness));
      await t.pumpAndSettle();
      expect(t.widget<DeskTextField>(input(2)).enabled, false);
      expect(
        t.getRect(find.byType(DeskDialog)).left,
        closeTo(at.dx + 12, .001),
      );
      await t.enterText(input(0), '100+47');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(e.focusedSize, 1);
      await t.enterText(input(1), '1/0');
      await t.pump();
      expect(e.focusedSize, 1);
      final apply = find.ancestor(
        of: find.descendant(
          of: find.byType(DeskDialog),
          matching: find.text('Применить'),
        ),
        matching: find.byType(DeskButton),
      );
      expect(t.widget<DeskButton>(apply).onPressed, isNull);
      await t.enterText(input(1), '84');
      await t.enterText(position(0), '-15');
      await t.pumpAndSettle();
      final left = painter().positionGuide!;
      expect(left.axis, 0);
      expect(left.from.x, 0);
      expect(left.to.x, -15);
      expect(
        painter().scene.project.byId[e.single!.id]!.corners,
        contains(left.to),
      );
      await t.enterText(position(1), '1/0');
      await t.pump();
      expect(painter().positionGuide!.axis, 1);
      expect(t.widget<DeskButton>(apply).onPressed, isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byType(DeskDialog), findsNothing);
      expect(e.project, same(before));
      expect(painter().positionGuide, isNull);
      expect(painter().scene.project, same(before));
      await open();
      expect(t.widget<DeskTextField>(input(2)).enabled, true);
      await t.enterText(position(1), '300+3');
      await t.enterText(input(1), '4*10+12');
      await t.tap(lock(StockAxis.width));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byKey(const Key('part-dialog-name')),
          matching: find.byType(EditableText),
        ),
        'Сиденье',
      );
      await t.enterText(position(0), '-15');
      await t.enterText(position(2), '480.25');
      await t.pumpAndSettle();
      final height = painter().positionGuide!;
      expect(height.axis, 2);
      expect(height.from, Vector3(height.to.x, height.to.y, 0));
      expect(height.to.z, 480.25);
      expect(e.project, same(before));
      await t.enterText(input(2), '12');
      await t.pumpAndSettle();
      expect(painter().positionGuide, isNull);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.byType(DeskDialog), findsNothing);
      expect(e.single!.size, Vector3(1200, 52, 12));
      expect(e.single!.name, 'Сиденье');
      expect(e.single!.origin, Vector3(-15, 5, 480.25));
      expect(e.single!.locks, 1 << StockAxis.width.index);
      final edited = e.project;
      await open();
      expect(t.widget<DeskTextField>(input(1)).enabled, false);
      expect(t.widget<DeskTextField>(position(1)).controller!.text, '303');
      await t.tap(lock(StockAxis.width, locked: true));
      await t.pumpAndSettle();
      expect(t.widget<DeskTextField>(input(1)).enabled, true);
      await t.tap(apply);
      await t.pumpAndSettle();
      expect(e.single!.locks, 0);
      expect(e.single!.size, Vector3(1200, 52, 12));
      e.undo();
      expect(e.project, same(edited));
      e.undo();
      expect(e.project, same(before));
    },
  );

  testWidgets('B draws from the reference face using its section and depth', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1340, 840));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final board = Beam(
      1,
      'Планка',
      Vector3(0, 0, 100),
      Vector3(240, 84, 12),
      axis(0),
      axis(1),
    );
    final e = Editor(Project('Стол', [board]))..setView(ViewAngle.top);
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final d = find.byKey(const Key('drawing'));
    Offset at(Vector3 point) =>
        t.getTopLeft(d) + e.camera.project(point, t.getSize(d));
    for (final view in [ViewAngle.top, ViewAngle.iso, ViewAngle.front]) {
      e.setView(view);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.keyB);
      await t.pump();
      final start = view == ViewAngle.front
          ? Vector3(170, 0, 105)
          : Vector3(170, 56, 112);
      final end = start + Vector3(78, 0, 0);
      await t.tapAt(at(start));
      await t.pump();
      expect(e.sketch!.reference?.id, 1);
      await t.tapAt(at(end));
      await t.pumpAndSettle();
      final made = e.single!;
      expect(made.size.y, 84);
      expect(made.size.z, 12);
      if (view == ViewAngle.front) {
        expect(made.origin.y, closeTo(0, 1e-5));
        expect(made.across.dot(axis(1)), closeTo(1, 1e-5));
      } else {
        expect(made.origin.z, closeTo(100, 1e-5));
        expect(made.up.dot(axis(2)), closeTo(1, 1e-5));
      }
      e.undo();
      await t.pump();
    }
  });

  testWidgets('Shift targets the visible side of a thin rotated part', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final part = Beam(
      1,
      'Полка',
      Vector3.zero(),
      Vector3(120, 40, 12),
      Vector3(.8, .6, 0),
      Vector3(-.6, .8, 0),
    );
    final original = Project('Шкаф', [part]);
    final e = Editor(original)
      ..setView(ViewAngle.perspective)
      ..fitRequested = false;
    e.camera.scale = 2;
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final drawing = find.byKey(const Key('drawing'));
    DrawingPainter painter() =>
        t.widget<CustomPaint>(drawing).painter! as DrawingPainter;
    Offset at(Vector3 world) =>
        t.getTopLeft(drawing) + e.camera.project(world, t.getSize(drawing));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    // The top and side of the board share this long edge.
    final top = at(part.pointAt(Vector3(.64, .03, 1)));
    await mouse.moveTo(top);
    await t.pump();
    expect(painter().activeEdge?.axis, 1);
    expect(painter().activeEdge?.positive, false);
    final side = part.pointAt(Vector3(.64, 0, .85));
    await mouse.moveTo(at(side));
    await t.pump();
    expect(painter().activeEdge?.axis, 2);
    await mouse.down(at(side));
    await mouse.moveTo(at(side + part.up * 15));
    await t.pump();
    expect(e.single!.size, Vector3(120, 40, 27));
    await mouse.cancel();
    await t.pump();
    expect(e.project, same(original));
    expect(e.canUndo, false);

    final start = part.pointAt(Vector3(.01, .55, 1));
    await mouse.moveTo(at(start));
    await t.pump();
    expect(painter().activeEdge?.axis, 0);
    await mouse.down(at(start));
    await mouse.moveTo(at(start - part.along * 18));
    await mouse.up();
    await t.pump();
    expect(e.single!.size, Vector3(138, 40, 12));
    expect(e.single!.corner(7).distanceTo(part.corner(7)), lessThan(.001));
    e.undo();
    final locked = original.edit({1}, (b) => b.withSizeLock(2, true));
    e.commit(locked);
    await t.pump();
    await mouse.moveTo(at(side));
    await t.pump();
    expect(painter().activeEdge, isNull);
    await mouse.down(at(side));
    await mouse.moveTo(at(side + part.up * 15));
    await mouse.up();
    expect(e.project, same(locked));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await mouse.removePointer();
    await t.pump(kDoubleTapTimeout);
  });

  testWidgets(
    'Ruler previews and attaches both ends on edges and face centerlines',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1360, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final beam = Beam(
        1,
        'Планка',
        Vector3.zero(),
        Vector3(1000, 80, 12),
        axis(0),
        axis(1),
      );
      final editor = Editor(Project('Размеры', [beam]))
        ..setView(ViewAngle.front)
        ..setTool(Tool.measure)
        ..fitRequested = false;
      editor.camera
        ..target = Vector3(500, 0, 6)
        ..scale = 1;
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final canvas = find.byKey(const Key('drawing'));
      Offset at(double x, double z) =>
          t.getTopLeft(canvas) +
          editor.camera.project(Vector3(x, 0, z), t.getSize(canvas));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at(340, 18));
      RulerTarget target() =>
          (t.widget<CustomPaint>(canvas).painter! as DrawingPainter)
              .rulerTarget!;
      Future<void> aim(double x, double z) async {
        await mouse.moveTo(at(x, z));
        await t.pump();
      }

      Future<void> click(double x, double z) async {
        await mouse.down(at(x, z));
        await mouse.up();
        await t.pump();
      }

      for (final (z, snapped, label) in [
        (1.0, 0.0, 'Нижнее ребро'),
        (11.0, 12.0, 'Верхнее ребро'),
        (5.0, 6.0, 'Средняя линия грани'),
      ]) {
        await aim(350, z);
        final preview = target();
        expect(preview.face?.face, 2);
        expect(preview.anchor.displayLabel, label);
        expect(preview.anchor.point, Vector3(350, 0, snapped));
        expect(preview.guide!.$1.z, snapped);
        expect(preview.guide!.$2.z, snapped);
      }
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.pump();
      expect(target().guide, isNull);
      expect(target().anchor.point, Vector3(350, 0, 5));
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pump();
      expect(target().anchor.point.z, 6);
      await click(350, 5);
      await aim(650, 11);
      await click(650, 11);
      final dimension = editor.project.dimensions.single;
      final taller = editor.project.edit({
        1,
      }, (part) => part.copy(size: Vector3(1000, 80, 20)));
      expect(dimension.a.resolve(taller), Vector3(350, 0, 10));
      expect(dimension.b.resolve(taller), Vector3(650, 0, 20));

      await t.tap(find.text('Шаг 1 мм'));
      await t.pumpAndSettle();
      await t.tap(find.text('Свободно'));
      await t.tap(find.text('Готово'));
      await t.pumpAndSettle();
      expect(editor.snapByDefault, isFalse);
      editor.setTool(Tool.measure);
      await t.pump();
      await aim(450, 5);
      expect(target().anchor.point.z, 5);
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.pump();
      expect(target().anchor.point.z, 6);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await mouse.removePointer();
    },
  );

  testWidgets('Drags snap near workspace guides and arrows can pass them', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1360, 840));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final board = Beam(
      1,
      'Полка',
      Vector3(20, 30, 0),
      Vector3(80, 40, 20),
      axis(0),
      axis(1),
    );
    final project = Project('', [board]).withWorkspace(Vector3(200, 200, 200));
    final e = Editor(project)
      ..setView(ViewAngle.top)
      ..select(1);
    e.fitRequested = false;
    e.camera.scale = 1;
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final drawing = find.byKey(const Key('drawing'));
    final start =
        t.getTopLeft(drawing) +
        e.camera.project(board.pointAt(Vector3.all(.5)), t.getSize(drawing));
    final drag = await t.startGesture(start, kind: PointerDeviceKind.mouse);
    await drag.moveTo(start + const Offset(96, 27));
    await t.pump();
    expect(e.single!.origin, Vector3(120, 0, 0));
    await drag.moveTo(start + const Offset(92, 22));
    await t.pump();
    expect(e.single!.origin, Vector3(120, 0, 0));
    await drag.moveTo(start + const Offset(87, -15));
    await t.pump();
    expect(e.single!.origin, Vector3(107, 45, 0));
    await drag.moveTo(start + const Offset(150, -15));
    await t.pump();
    expect(e.single!.origin, Vector3(170, 45, 0));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(e.single!.origin, Vector3(170, 45, 0));
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(e.single!.origin, Vector3(170, 45, 0));
    await drag.up();
    await drag.removePointer();
    e.undo();
    expect(e.project, same(project));

    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(e.project, same(project));
    e.commit(project.move({1}, Vector3(100, 0, 0)));
    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(e.single!.origin.x, 122);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
  });

  testWidgets('Sticky drags resume from an overlap without moving back', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1360, 840));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final board = Beam(
      1,
      'Полка',
      Vector3.zero(),
      Vector3(40, 30, 20),
      axis(0),
      axis(1),
    );
    final wall = board.copy(
      id: 2,
      origin: Vector3(80, 0, 0),
      size: Vector3(2, 80, 20),
    );
    final original = Project('', [board, wall]);
    final e = Editor(original)
      ..setView(ViewAngle.top)
      ..select(1);
    e.fitRequested = false;
    e.camera.scale = 1;
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final drawing = find.byKey(const Key('drawing'));
    final start =
        t.getTopLeft(drawing) +
        e.camera.project(board.pointAt(Vector3.all(.5)), t.getSize(drawing));
    final drag = await t.startGesture(start, kind: PointerDeviceKind.mouse);
    Future<void> aim(double x, double y) async {
      await drag.moveTo(start + Offset(x, -y));
      await t.pump();
    }

    await aim(140, 20);
    expect(e.single!.origin, Vector3(40, 20, 0));
    expect(e.overlaps, isEmpty);
    await aim(60, 20);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(e.overlaps, {1, 2});
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(e.single!.origin, Vector3(60, 20, 0));
    await aim(66, 20);
    expect(e.single!.origin, Vector3(66, 20, 0));
    expect(e.overlaps, {1, 2});
    await aim(60, 100);
    expect(e.single!.origin, Vector3(60, 100, 0));
    await aim(140, 100);
    await aim(140, 20);
    expect(e.single!.origin, Vector3(140, 20, 0));
    await aim(-50, 20);
    expect(e.single!.origin, Vector3(82, 20, 0));
    expect(e.overlaps, isEmpty);
    await drag.up();
    await drag.removePointer();
    e.undo();
    expect(e.project, same(original));
    await t.pump(kDoubleTapTimeout);
  });

  testWidgets('Cmd frees movement and ruler modifiers switch immediately', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1360, 840));
    addTearDown(() => t.binding.setSurfaceSize(null));
    Beam slat(int id, double y) => Beam(
      id,
      'Планка $id',
      Vector3(0, y, 0),
      Vector3(200, 30, 20),
      axis(0),
      axis(1),
    );
    final p = Project('Тест', [slat(1, 0), slat(2, 38), slat(3, 130)]);
    final e = Editor(p)
      ..setView(ViewAngle.top)
      ..select(3);
    e.fitRequested = false;
    e.camera.scale = 1;
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final drawing = find.byKey(const Key('drawing'));
    Offset at(Vector3 p) =>
        t.getTopLeft(drawing) + e.camera.project(p, t.getSize(drawing));
    final magnet = find.byTooltip('Магнит при перемещении');
    bool magnetActive() => t
        .widget<DeskIcon>(
          find.ancestor(of: magnet, matching: find.byType(DeskIcon)),
        )
        .active;
    for (final sticky in [true, false]) {
      if (magnetActive() != sticky) {
        await t.tap(magnet);
        await t.pump();
      }
      expect(e.snapByDefault, sticky);
      expect(magnetActive(), sticky);
      for (final mod in [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        if (!sticky) await t.sendKeyDownEvent(mod);
        final g = await t.startGesture(
          at(Vector3(60, 145, 20)),
          kind: PointerDeviceKind.mouse,
        );
        await g.moveBy(const Offset(0, 53));
        await t.pump();
        final snappedY = !sticky && mod == LogicalKeyboardKey.metaLeft
            ? 77
            : 76;
        expect(e.single!.origin.y, snappedY);
        if (sticky) {
          await t.sendKeyDownEvent(mod);
        } else {
          await t.sendKeyUpEvent(mod);
        }
        await t.pump();
        expect(e.single!.origin.y, 77);
        if (sticky) {
          await t.sendKeyUpEvent(mod);
        } else {
          await t.sendKeyDownEvent(mod);
        }
        await t.pump();
        expect(e.single!.origin.y, snappedY);
        await g.up();
        await g.removePointer();
        if (!sticky) await t.sendKeyUpEvent(mod);
        e.undo();
        await t.pump();
        expect(e.project, same(p));
      }
    }
    await t.tap(find.text('Шаг 1 мм'));
    await t.pumpAndSettle();
    await t.tap(find.text('С привязкой'));
    await t.tap(find.text('Готово'));
    await t.pumpAndSettle();
    expect(e.snapByDefault, true);
    expect(magnetActive(), isTrue);
    e.setTool(Tool.measure);
    await t.pump();
    final near = at(Vector3(3, 3, 20));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: near + const Offset(1, 1));
    await mouse.moveTo(near);
    await t.pump();
    expect(e.hover?.beam, 1);
    expect(e.hover!.point.x, closeTo(0, 1e-5));
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.pump();
    expect(e.hover?.beam, 1);
    expect(e.hover!.point.x, closeTo(3, 1e-5));
    await mouse.down(near);
    await mouse.up();
    await t.pump();
    expect(e.first?.beam, 1);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    final next = at(Vector3(198, 2, 20));
    await mouse.moveTo(next);
    await mouse.down(next);
    await mouse.up();
    await t.pumpAndSettle();
    final measured = e.project.dimensions.single;
    expect(measured.a.beam, 1);
    expect(measured.b.beam, 1);
    expect(measured.a.resolve(e.project).x, closeTo(3, 1e-5));
    final shifted = e.project.move({1}, axis(0) * 25);
    expect(measured.a.resolve(shifted).x, closeTo(28, 1e-5));
    expect(measured.b.resolve(shifted).x, closeTo(225, 1e-5));
    await mouse.removePointer();
  });

  testWidgets(
    'Empty-space double click leaves the project untouched and the context menu inserts a part in the current projection',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1360, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project('Тест', []));
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      await selectViewportView(t, ViewAngle.front);
      final pointer = t.getCenter(drawing) + const Offset(15, 12);
      final origin = e.camera.onPlane(
        pointer - t.getTopLeft(drawing),
        t.getSize(drawing),
        e.plane,
      )!;
      await t.tapAt(pointer);
      await t.pump(const Duration(milliseconds: 90));
      await t.tapAt(pointer);
      await t.pumpAndSettle();
      expect(e.project.beams, isEmpty);
      expect(e.canUndo, isFalse);
      expect(find.byType(DeskDialog), findsNothing);
      final rightClick = await t.startGesture(
        pointer,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await rightClick.up();
      await t.pumpAndSettle();
      await t.tap(find.text('Новая деталь здесь'));
      await t.pumpAndSettle();
      expect(e.project.beams, hasLength(1));
      expect(e.single!.name, 'Деталь 1');
      expect(
        e.single!.origin.distanceTo(e.plane.quantize(origin, 1)),
        lessThan(1e-6),
      );
      expect(e.single!.size, Vector3(300, 30, 40));
      final part = e.single!;
      final width = find.descendant(
        of: find.byKey(ValueKey('size-${part.id}-1')),
        matching: find.byType(DeskTextField),
      );
      await t.tap(width);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.backspace);
      expect(e.project.beams, hasLength(1));
      await t.tap(find.text(part.name).first);
      await t.pumpAndSettle();
      for (final key in [
        LogicalKeyboardKey.backspace,
        LogicalKeyboardKey.delete,
      ]) {
        e.select(part.id);
        await t.pump();
        await t.sendKeyEvent(key);
        await t.pumpAndSettle();
        expect(e.project.beams, isEmpty);
        e.undo();
        await t.pumpAndSettle();
        expect(e.project.beams.single.id, part.id);
      }
      e.camera.scale = 1.7;
      await selectViewportView(t, ViewAngle.perspective);
      expect(e.camera.perspective, true);
      final size = t.getSize(drawing), at = Vector3(80, 20, 0);
      final screen = e.camera.project(at, size);
      expect(
        e.camera.onPlane(screen, size, WorkPlane.xy())!.distanceTo(at),
        lessThan(1e-6),
      );
      await selectViewportView(t, ViewAngle.front);
      expect(e.camera.scale, 1.7);
    },
  );

  testWidgets(
    'Selected assembly dimensions evaluate arithmetic and support undo',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final editor = Editor(Project.bench());
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      expect(find.text('Габариты сборки'), findsNothing);
      editor.selection = editor.project.byId.keys.toSet();
      editor.refresh();
      await t.pumpAndSettle();
      final field = find.descendant(
        of: find.byKey(const ValueKey('extent-0')),
        matching: find.byType(DeskTextField),
      );
      await t.enterText(field, '4*10+12');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(t.widget<DeskTextField>(field).controller!.text, '52');
      final bounds = Bounds3.points(
        editor.project.beams.expand((b) => b.corners),
      );
      expect(bounds.high.x - bounds.low.x, closeTo(52, .000001));
      editor.undo();
      await t.pumpAndSettle();
      expect(t.widget<DeskTextField>(field).controller!.text, '1200');
      await t.tap(find.text('Планка сиденья 1'));
      await t.pump(kDoubleTapTimeout);
      await t.pumpAndSettle();
      final width = find.descendant(
        of: find.byKey(const ValueKey('size-1-1')),
        matching: find.byType(DeskTextField),
      );
      await t.enterText(width, '(60+20)/2');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(editor.single!.size.y, 40);
      await t.enterText(width, '1/0');
      await t.tapAt(const Offset(10, 4));
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(editor.single!.size.y, 40);
    },
  );
  testWidgets('One click distributes boards at the configured length step', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final base = Beam(
      1,
      'Планка',
      Vector3.zero(),
      Vector3(320, 30, 18),
      axis(0),
      axis(1),
    );
    final project = Project('Полка', [
      base,
      base.copy(id: 2, origin: Vector3(0, 32, 0), size: Vector3(320, 16, 18)),
      base.copy(id: 3, origin: Vector3(0, 68, 0), size: Vector3(320, 22, 18)),
      base.copy(id: 4, origin: Vector3(0, 99, 0)),
    ]);
    final editor = Editor(project)..selection = {3, 4, 2, 1};
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();

    final button = find.text('Распределить');
    expect(
      t.getTopLeft(button).dy,
      greaterThan(t.getBottomLeft(find.text('Z · от пола')).dy),
    );
    for (final (step, first, second) in [(1.0, 40.0, 67.0), (.1, 40.3, 66.7)]) {
      editor.step = EditStep(values: {LengthUnit.millimeter: step});
      editor.refresh();
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      expect(editor.project.byId[1], same(base));
      expect(editor.project.byId[4], same(project.byId[4]));
      expect(editor.project.byId[2]!.origin.y, closeTo(first, 1e-9));
      expect(editor.project.byId[3]!.origin.y, closeTo(second, 1e-9));
      expect(editor.selection, {1, 2, 3, 4});
      editor.undo();
      expect(editor.project, same(project));
    }
  });

  testWidgets('Inclination and plan rotation can be edited independently', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final rail = Beam(
      1,
      'Перекладина',
      Vector3(0, 0, 800),
      Vector3(320, 30, 40),
      axis(1),
      axis(0),
    );
    final tilted = Project('Рама', [rail]).rotate({1}, axis(0), -.52085637);
    final editor = Editor(tilted)..select(1);
    final center = Bounds3.points(editor.single!.corners).center;
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();

    Finder field(Key key) => find.descendant(
      of: find.byKey(key),
      matching: find.byType(DeskTextField),
    );
    String value(Finder finder) =>
        t.widget<DeskTextField>(finder).controller!.text;
    final inclination = field(const ValueKey('inclination-1'));
    expect(value(inclination), '-0.520856');
    await t.enterText(inclination, '0');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(editor.single!.along.z, closeTo(0, 1e-12));
    expect(
      Bounds3.points(editor.single!.corners).center.distanceTo(center),
      lessThan(1e-9),
    );
    editor.undo();
    expect(editor.project, same(tilted));

    final planAngle = field(const ValueKey('plan-angle-1'));
    expect(value(planAngle), '90');
    expect(t.getRect(planAngle).left, t.getRect(inclination).left);
    await t.enterText(planAngle, '30.125');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(editor.single!.planAngle, closeTo(30.125, 1e-10));
    expect(value(inclination), '-0.520856');
    expect(
      Bounds3.points(editor.single!.corners).center.distanceTo(center),
      lessThan(1e-9),
    );
    await t.enterText(inclination, '20');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(editor.single!.inclination, closeTo(20, 1e-10));
    expect(value(planAngle), '30.125');
    editor.undo();
    editor.undo();
    await t.pumpAndSettle();
    expect(editor.project, same(tilted));

    final rotate = find.descendant(
      of: find.byType(Inspector),
      matching: find.byTooltip('Повернуть деталь'),
    );
    expect(t.getCenter(rotate).dy, t.getCenter(inclination).dy);
    final thickness = field(const ValueKey('size-1-2'));
    expect(t.getRect(inclination).left, t.getRect(thickness).left);
    await t.tap(rotate);
    await t.pumpAndSettle();
    expect(editor.tool, Tool.rotate);
    final dialog = find.byType(DeskDialog);
    final tilt = find.descendant(of: dialog, matching: inclination);
    final turn = find.descendant(of: dialog, matching: planAngle);
    expect(value(tilt), '-0.520856');
    expect(value(turn), '90');
    expect(
      find.descendant(of: dialog, matching: find.text('Наклон')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Длина')),
      findsNothing,
    );
    await t.enterText(turn, '35');
    await t.pumpAndSettle();
    expect(value(tilt), '-0.520856');
    await t.enterText(tilt, '-0.1256789');
    await t.pumpAndSettle();
    expect(value(turn), '35');
    expect(editor.project, same(tilted));
    final preview = editor.displayed.byId[1]!;
    expect(preview.inclination, closeTo(-.1256789, 1e-10));
    expect(preview.planAngle, closeTo(35, 1e-10));
    final drawing = find.byKey(const Key('drawing'));
    final frame = (t.widget<CustomPaint>(drawing).painter! as DrawingPainter)
        .scene
        .project;
    expect(frame.byId[1]!.along.distanceTo(preview.along), lessThan(1e-10));
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(editor.tool, Tool.select);
    expect(editor.single!.along.distanceTo(preview.along), lessThan(1e-10));
    editor.undo();
    expect(editor.project, same(tilted));

    await t.tap(rotate);
    await t.pumpAndSettle();
    await t.tap(find.text('Оси детали'));
    await t.pumpAndSettle();
    expect(editor.localRotation, isTrue);
    expect(value(tilt), '-0.520856');
    await t.tap(find.text('Оси проекта'));
    await t.pumpAndSettle();
    await t.tap(find.text('YZ'));
    await t.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await t.tap(find.text('+90°'));
      await t.pumpAndSettle();
    }
    await t.enterText(tilt, '0');
    await t.pumpAndSettle();
    expect(editor.displayed.byId[1]!.along.y, closeTo(-1, 1e-10));
    await t.tap(find.text('Отмена'));
    await t.pumpAndSettle();
    expect(editor.project, same(tilted));
  });

  testWidgets('Dial and dialog animate the group around the chosen axis', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final project = Project.bench().edit({5, 9}, (b) => b.copy(group: 1));
    final editor = Editor(project)
      ..select(9)
      ..setTool(Tool.rotate)
      ..chooseRotationAxis(1);
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();

    final drawing = find.byKey(const Key('drawing'));
    Project frame() =>
        (t.widget<CustomPaint>(drawing).painter! as DrawingPainter)
            .scene
            .project;
    final pivot = Bounds3.points(editor.selected.expand((b) => b.corners))
        .center;
    final dial = RotationDial.project(
      editor.camera,
      t.getSize(drawing),
      pivot,
      axis(1),
    );
    await t.tapAt(t.getTopLeft(drawing) + dial.arrows.first.label);
    await t.pump();
    await t.pump(const Duration(milliseconds: 130));
    final halfway = project.rotate({5, 9}, axis(1), -45);
    for (final id in [5, 9]) {
      expect(
        frame().byId[id]!.origin.distanceTo(halfway.byId[id]!.origin),
        lessThan(1),
      );
    }
    expect(frame().byId[1], same(project.byId[1]));
    expect(editor.project, same(project));
    expect(editor.angle, 270);

    final midTurn = frame().byId[9]!.origin;
    await t.tap(find.text('+90°'));
    await t.pump();
    expect(frame().byId[9]!.origin.distanceTo(midTurn), lessThan(.001));
    await t.pumpAndSettle();
    expect(frame().byId[9]!.origin, project.byId[9]!.origin);
    expect(editor.canUndo, isFalse);

    await t.tap(find.text('+90°'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    await t.tap(find.text('Применить'));
    await t.pumpAndSettle();
    final expected = project.rotate({5, 9}, axis(1), 90);
    expect(editor.project.byId[9]!.origin, expected.byId[9]!.origin);
    editor.undo();
    expect(editor.project, same(project));
  });

  testWidgets('Create a beam and preview rotation before applying', (t) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final editor = Editor(Project('Тест', []));
    await t.pumpWidget(NeprostoApp(editor: editor));
    await t.pumpAndSettle();
    await t.tap(find.text('Новая деталь'));
    await t.pumpAndSettle();
    final center = t.getCenter(find.byKey(const Key('drawing')));
    await t.tapAt(center);
    await t.pump();
    await t.tapAt(center + const Offset(180, -40));
    await t.pumpAndSettle();
    expect(editor.project.beams, hasLength(1));
    final original = editor.single!;
    expect(original.name, 'Деталь 1');
    await t.tap(find.byTooltip('Поворот · R'));
    await t.pumpAndSettle();
    final apply = find.ancestor(
      of: find.text('Применить'),
      matching: find.byType(DeskButton),
    );
    Color buttonFill() => t
        .widget<DeskControl>(
          find.descendant(of: apply, matching: find.byType(DeskControl)),
        )
        .background!;
    final disabled = buttonFill();
    expect(t.widget<DeskButton>(apply).onPressed, isNull);
    expect(disabled.a, 1);
    Rect buttonRect(String label) => t.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(DeskButton)),
    );
    final minus = buttonRect('−90°'), plus = buttonRect('+90°');
    final angle = t.getRect(find.byKey(const Key('angle')));
    expect(t.getCenter(find.text('Поворот на')).dy, angle.center.dy);
    expect(minus.center.dy, angle.center.dy);
    expect(plus.center.dy, angle.center.dy);
    expect(minus.left - angle.right, greaterThanOrEqualTo(6));
    expect(plus.left - minus.right, greaterThanOrEqualTo(6));
    expect(t.getRect(apply).top - plus.bottom, greaterThanOrEqualTo(6));
    expect(buttonRect('Отмена').center.dy, t.getRect(apply).center.dy);
    final dialog = find.byType(DeskDialog);
    final initialPosition = t.getRect(dialog);
    final drawing = find.byKey(const Key('drawing'));
    final projectedPart =
        (Path()..addPolygon([
              for (final point in original.corners)
                editor.camera.project(point, t.getSize(drawing)),
            ], true))
            .getBounds()
            .shift(t.getTopLeft(drawing));
    expect(initialPosition.overlaps(projectedPart), isFalse);
    expect(t.getRect(drawing).intersect(initialPosition), initialPosition);
    await t.tap(find.text('+90°'));
    await t.pumpAndSettle();
    expect(t.getRect(dialog), initialPosition);
    expect(buttonFill(), isNot(disabled));
    expect(editor.single!.along.distanceTo(original.along), 0);
    expect(
      editor.displayed.beams.single.along.distanceTo(original.along),
      greaterThan(1),
    );
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(editor.tool, Tool.select);
    expect(editor.single!.along.distanceTo(original.along), greaterThan(1));
    editor.undo();
    await t.pumpAndSettle();
    expect(editor.single, original);
  });
  testWidgets(
    'Rotation works with the inspector closed and dismisses a typed preview',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final project = Project.bench();
      final editor = Editor(project)..select(1);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Свойства'));
      await t.pumpAndSettle();
      expect(find.byType(Inspector), findsNothing);

      final dialog = find.byType(DeskDialog);
      final angle = find.byKey(const Key('angle'));
      final canvas = t.getRect(find.byKey(const Key('drawing')));
      final pivot = Bounds3.points(editor.single!.corners).center;
      editor.camera
        ..target = pivot
        ..scale = .08;
      for (final closeWithEscape in [true, false]) {
        editor.camera.pan = Offset(
          canvas.width * (closeWithEscape ? -.32 : .32),
          0,
        );
        editor.refresh();
        await t.sendKeyEvent(LogicalKeyboardKey.keyR);
        await t.pumpAndSettle();
        expect(dialog, findsOneWidget);
        final before = t.getRect(dialog);
        final dial = RotationDial.project(
          editor.camera,
          canvas.size,
          pivot,
          editor.rotationBasis[editor.rotationAxis],
        );
        final labels = dial.arrows.first.labelBounds
            .expandToInclude(dial.arrows.last.labelBounds)
            .shift(canvas.topLeft);
        expect(canvas.intersect(before), before);
        expect(before.top, lessThan(labels.center.dy));
        expect(before.bottom, greaterThan(labels.center.dy));
        if (closeWithEscape) {
          expect(before.left, closeTo(labels.right + 12, .01));
        } else {
          expect(before.right, closeTo(labels.left - 12, .01));
        }
        final heading = find.byWidget(t.widget<DeskDialog>(dialog).title);
        await t.drag(
          heading,
          const Offset(-40, 30),
          kind: PointerDeviceKind.mouse,
        );
        await t.pumpAndSettle();
        expect(t.getRect(dialog), isNot(before));
        await t.enterText(angle, '35');
        await t.pumpAndSettle();
        expect(editor.angle, 35);
        if (closeWithEscape) {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await t.tap(
            find.descendant(of: dialog, matching: find.byTooltip('Закрыть')),
          );
        }
        await t.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(editor.tool, Tool.select);
        expect(editor.project, same(project));
        expect(editor.canUndo, isFalse);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Enter confirms stepped and typed rotations in a narrow viewport',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final project = Project.bench();
      final editor = Editor(project)
        ..select(1)
        ..setTool(Tool.rotate);
      await t.pumpWidget(NeprostoApp(editor: editor));
      await t.pumpAndSettle();
      final field = find.byKey(const Key('angle'));
      final angleY = t.getCenter(field).dy;
      expect(t.getCenter(find.text('−90°')).dy, angleY);
      expect(t.getCenter(find.text('+90°')).dy, angleY);

      await t.tap(find.text('−90°'));
      await t.pumpAndSettle();
      expect(editor.angle, 270);
      final stepped = editor.displayed.byId[1]!;
      await t.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await t.pumpAndSettle();
      expect(editor.tool, Tool.select);
      expect(editor.single!.along, stepped.along);
      editor.undo();
      expect(editor.project, same(project));

      editor.setTool(Tool.rotate);
      await t.pumpAndSettle();
      await t.enterText(field, '30+15');
      await t.pump();
      expect(editor.angle, 45);
      final typed = editor.displayed.byId[1]!;
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(
        find.descendant(of: field, matching: find.text('45')),
        findsOneWidget,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(editor.tool, Tool.select);
      expect(editor.single!.along, typed.along);
      editor.undo();
      expect(editor.project, same(project));
    },
  );
  testWidgets(
    'Units, settings, typed expressions and arrow increments use the displayed unit',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench())..select(1);
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      await t.tap(find.text('Шаг 1 мм'));
      await t.pumpAndSettle();
      await t.tap(find.text('Дюймы'));
      await t.pumpAndSettle();
      await t.tap(find.text('Готово'));
      await t.pumpAndSettle();
      expect(e.displayUnit, LengthUnit.inch);
      expect(e.single!.size.x, 1200);
      final width = find.descendant(
        of: find.byKey(const ValueKey('size-1-1')),
        matching: find.byType(DeskTextField),
      );
      await t.enterText(width, '1/2');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(e.single!.size.y, closeTo(12.7, 1e-9));
      expect(t.widget<DeskTextField>(width).controller!.text, '0.5');
      await t.tap(find.text('Шаг 1/16″'));
      await t.pumpAndSettle();
      final step = find.descendant(
        of: find.byType(DeskDialog),
        matching: find.byType(DeskTextField),
      );
      await t.enterText(step, '0.25');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(t.widget<DeskTextField>(step).controller!.text, '1/4');
      await t.tap(find.text('Готово'));
      await t.pumpAndSettle();
      expect(e.step.value(LengthUnit.inch), .25);
      await t.ensureVisible(width);
      await t.pumpAndSettle();
      await t.tap(width);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pumpAndSettle();
      expect(e.single!.size.y, closeTo(19.05, 1e-8));
      await t.tap(find.text('Шаг 1/4″'));
      await t.pumpAndSettle();
      expect(find.byType(DeskSwitch), findsNothing);
      await t.tap(find.text('Готово'));
      await t.pumpAndSettle();
      expect(e.lengthInput.increment, .25);
    },
  );
  testWidgets('Control and Command both undo, redo and zoom at the pointer', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1300, 820));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final e = Editor(Project.bench())..select(1);
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final drawing = find.byKey(const Key('drawing')),
        pos = t.getCenter(drawing) + const Offset(44, 13);
    for (final mod in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      final previous = e.project;
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      final changed = e.project;
      expect(identical(changed, previous), false);
      await t.sendKeyDownEvent(mod);
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.pump();
      expect(e.project, same(previous));
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(e.project, same(changed));
      final scale = e.camera.scale;
      final local = pos - t.getTopLeft(drawing),
          size = t.getSize(drawing),
          point = e.camera.rayOrigin(local, size);
      await t.sendEventToBinding(
        PointerScrollEvent(position: pos, scrollDelta: const Offset(0, -30)),
      );
      await t.pump();
      expect(e.camera.scale, greaterThan(scale));
      expect((e.camera.project(point, size) - local).distance, lessThan(1e-6));
      await t.sendKeyUpEvent(mod);
    }
  });

  testWidgets(
    'Opening the dimensions tab shows saved lines for picking and naming',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1260, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final d = Dimension(
        Anchor(Vector3(-90, 0, 0)),
        Anchor(Vector3(90, 0, 0)),
      );
      final p = Project('Чертёж', [], [d]);
      final e = Editor(p)
        ..setView(ViewAngle.top)
        ..dimensionsByDefault = false
        ..fitRequested = false;
      e.camera.scale = 1;
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      DrawingPainter painter() =>
          t.widget<CustomPaint>(drawing).painter! as DrawingPainter;
      final center = t.getCenter(drawing);
      final badge =
          t.getSize(drawing).center(Offset.zero) - const Offset(0, 17);
      expect(painter().dimensionAt(badge), isNull);
      await t.tap(find.text('Размеры  1'));
      await t.pumpAndSettle();
      expect(e.tool, Tool.ruler);
      expect(painter().dimensionAt(badge), same(d));
      expect(painter().selectedDimension, isNull);
      await t.tapAt(center + const Offset(-62, -17));
      await t.pumpAndSettle();
      expect(painter().selectedDimension, same(d));
      final row = find.byKey(ObjectKey(d));
      final selectable = find.descendant(
        of: row,
        matching: find.byType(DeskListRow),
      );
      expect(
        t.getSemantics(selectable).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      await t.tapAt(center + const Offset(0, 42));
      await t.pump();
      expect(e.selectedDimension, isNull);
      expect(e.project, same(p));
      await t.tap(find.text('Размер 1'));
      await t.pump();
      expect(painter().selectedDimension, same(d));
      await t.tapAt(center + const Offset(0, 42));
      await t.pump();
      expect(e.selectedDimension, isNull);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.text('Размер 1')));
      await t.pumpAndSettle();
      await t.tap(
        find.descendant(
          of: find.byTooltip('Центрировать'),
          matching: find.byIcon(PhosphorIconsRegular.crosshair),
        ),
      );
      await t.pumpAndSettle();
      expect(painter().selectedDimension, same(d));
      expect(e.camera.scale, greaterThan(1));
      expect(e.activeView, ViewAngle.top);
      expect(
        (e.camera.project(d.a.point, t.getSize(drawing)) +
                e.camera.project(d.b.point, t.getSize(drawing))) /
            2,
        t.getSize(drawing).center(Offset.zero),
      );
      final rename = find.byTooltip('Переименовать размер');
      final remove = find.byTooltip('Удалить размер');
      expect(remove, findsOneWidget);
      await t.tap(rename);
      await t.pumpAndSettle();
      final input = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is EditableText && w.autofocus,
        ),
      );
      expect(remove, findsNothing);
      await t.enterText(input, 'Черновик');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.text('Размер 1'), findsOneWidget);
      expect(remove, findsOneWidget);
      await t.tap(rename);
      await t.pumpAndSettle();
      expect(remove, findsNothing);
      await t.enterText(input, '  Глубина сиденья  ');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('Глубина сиденья'), findsOneWidget);
      expect(remove, findsOneWidget);
      expect(e.selectedDimension, same(e.project.dimensions.single));
      final restored = Project.decode(e.project.encode()).dimensions.single;
      expect(restored.name, 'Глубина сиденья');
      expect(restored.length(p), d.length(p));
      await t.sendKeyEvent(LogicalKeyboardKey.backspace);
      await t.pumpAndSettle();
      expect(e.project.dimensions, isEmpty);
      e.undo();
      await t.pumpAndSettle();
      expect(find.text('Глубина сиденья'), findsOneWidget);
      e.undo();
      await t.pumpAndSettle();
      expect(find.text('Размер 1'), findsOneWidget);

      await t.sendKeyEvent(LogicalKeyboardKey.keyW);
      await t.pumpAndSettle();
      expect(e.tool, Tool.measure);
      final start = center + const Offset(60, 40);
      await t.tapAt(start);
      await t.pump();
      expect(e.first, isNotNull);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(e.tool, Tool.ruler);
      expect(e.project, same(p));
      await t.tap(find.text('Новый размер'));
      await t.pumpAndSettle();
      await t.tapAt(start);
      await t.tapAt(start + const Offset(105, 15));
      await t.pumpAndSettle();
      expect(e.project.dimensions, hasLength(2));
      expect(e.tool, Tool.ruler);
      expect(painter().selectedDimension, same(e.project.dimensions.last));
      await t.tap(find.text('Детали  0'));
      await t.pumpAndSettle();
      expect(e.tool, Tool.select);
      expect(painter().dimensionAt(badge), isNull);
    },
  );

  testWidgets(
    'A bound measurement follows both parts until its length is edited',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1260, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final first = Beam(
        1,
        'Полка',
        Vector3(-100, -10, 0),
        Vector3(30, 20, 10),
        axis(0),
        axis(1),
      );
      final second = first.copy(id: 2, origin: Vector3(60, -10, 0));
      final a = Anchor(first.corner(5), 1, 5),
          b = Anchor(second.corner(4), 2, 4);
      final legacy = Project('Тест', [first, second]).toJson()
        ..['dimensions'] = [
          [a.toJson(), b.toJson()],
          [
            Anchor(first.corner(7), 1, 7).toJson(),
            Anchor(second.corner(6), 2, 6).toJson(),
          ],
        ];
      final e = Editor(Project.fromJson(legacy))
        ..setView(ViewAngle.top)
        ..setTool(Tool.ruler)
        ..fitRequested = false;
      e.camera.scale = 1;
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      Dimension measured() => e.project.dimensions.first;
      final row = find.byKey(ObjectKey(measured()));
      Finder field() =>
          find.descendant(of: row, matching: find.byType(DeskTextField));
      final drawing = find.byKey(const Key('drawing'));
      PaintPattern markerAt(Vector3 world) {
        final point = e.camera.project(world, t.getSize(drawing));
        return paints..something(
          (method, args) =>
              method == #drawCircle && args[0] == point && args[1] == 5,
        );
      }

      final unlock = find.byTooltip('Разблокировать размер · Размер 1');
      final lock = find.byTooltip('Блокировать размер · Размер 1');
      expect(t.widget<DeskTextField>(field()).enabled, isFalse);
      expect(drawing, paintsExactlyCountTimes(#drawCircle, 0));
      await t.tap(find.text('Размер 2'));
      await t.pumpAndSettle();
      expect(drawing, markerAt(first.corner(7)));
      expect(drawing, isNot(markerAt(a.resolve(e.project))));
      await t.tap(find.text('Размер 1'));
      await t.pumpAndSettle();
      expect(drawing, isNot(markerAt(first.corner(7))));
      expect(drawing, markerAt(a.resolve(e.project)));
      expect(drawing, markerAt(b.resolve(e.project)));
      e.commit(e.project.move({2}, axis(0) * 10));
      await t.pumpAndSettle();
      expect(t.widget<DeskTextField>(field()).controller!.text, '140');
      expect(drawing, markerAt(b.resolve(e.project)));
      await t.tap(unlock);
      await t.pumpAndSettle();
      expect(t.widget<DeskTextField>(field()).enabled, isTrue);
      expect(measured().b.beam, 2);
      final before = e.project;
      await t.enterText(field(), '83');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(e.project.beams, orderedEquals(before.beams));
      expect(measured().length(e.project), 85);
      expect(measured().a.beam, 1);
      expect(measured().b.beam, isNull);
      expect(drawing, markerAt(a.resolve(e.project)));
      expect(drawing, markerAt(measured().b.point));
      expect(drawing, isNot(markerAt(b.resolve(e.project))));
      await t.tap(lock);
      await t.pumpAndSettle();
      final reopened = Project.decode(e.project.encode());
      expect(reopened.dimensions.first.locked, isTrue);
      expect(
        reopened.dimensions.first.length(reopened.move({2}, axis(0) * 20)),
        85,
      );
      expect(t.widget<DeskTextField>(field()).enabled, isFalse);
      await t.tapAt(t.getCenter(drawing) + const Offset(0, 100));
      await t.pumpAndSettle();
      expect(drawing, paintsExactlyCountTimes(#drawCircle, 0));
      e.undo();
      e.undo();
      e.undo();
      expect(e.project, same(before));
      expect(measured().b.beam, 2);
    },
  );

  testWidgets('The part row selects and centers one member of a group', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1260, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final project = Project.bench().edit({1, 5}, (b) => b.copy(group: 1));
    final e = Editor(project)..selectAll();
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final part = e.project.byId[5]!;
    final row = find.byKey(ValueKey(part.id));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(row));
    await t.pumpAndSettle();
    final scale = e.camera.scale;
    expect(
      find.descendant(
        of: row,
        matching: find.byIcon(PhosphorIconsRegular.crosshair),
      ),
      findsNothing,
    );
    await t.tap(row, kind: PointerDeviceKind.mouse);
    await t.pump(kDoubleTapMinTime);
    expect(e.selection, {1, 5});
    expect(e.camera.scale, scale);
    await t.tap(row, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(e.selection, {part.id});
    expect(find.byType(DeskDialog), findsNothing);
    final size = t.getSize(find.byKey(const Key('drawing')));
    final middle = screenCenter(part, e.camera, size);
    expect((middle - size.center(Offset.zero)).distance, lessThan(.001));
    expect(e.activeView, ViewAngle.perspective);
    expect(e.camera.scale, greaterThan(scale));
    expect(e.canUndo, isFalse);
    await t.tap(find.byIcon(Icons.straighten).first);
    await t.pumpAndSettle();
    expect(find.text('Новый размер'), findsOneWidget);
    expect(e.tool, Tool.ruler);
  });

  testWidgets('The ruler shows all part dimensions unless Tab is held', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1300, 820));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final e = Editor(Project.bench())..select(1);
    await t.pumpWidget(NeprostoApp(editor: e));
    await t.pumpAndSettle();
    final drawing = find.byKey(const Key('drawing'));
    Iterable<StockAxis> labels() =>
        (t.widget<CustomPaint>(drawing).painter! as DrawingPainter)
            .stockLabels
            .keys;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final toggle = find.byKey(const ValueKey('show-dimensions'));
    for (final byDefault in [false, true]) {
      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(e.dimensionsByDefault, byDefault);
      expect(labels().isNotEmpty, byDefault);
      expect(t.widget<Semantics>(toggle).properties.toggled, byDefault);
      await t.sendKeyEvent(LogicalKeyboardKey.keyD);
      await t.pumpAndSettle();
      expect(labels(), unorderedEquals(StockAxis.values));
      await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(labels(), isEmpty);
      await t.tap(find.text('Новый размер'));
      await t.pumpAndSettle();
      await t.tap(find.text('Просвет'));
      await t.pumpAndSettle();
      expect(e.tool, Tool.gap);
      expect(labels(), isEmpty);
      await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(labels(), unorderedEquals(StockAxis.values));
      final width = find.byKey(const ValueKey('size-1-1'));
      await mouse.moveTo(t.getCenter(width));
      await t.pumpAndSettle();
      expect(e.highlightedSize, StockAxis.width.index);
      expect(labels(), unorderedEquals(StockAxis.values));
      await mouse.moveTo(Offset.zero);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(e.tool, Tool.ruler);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(labels().isNotEmpty, byDefault);
    }
  });

  testWidgets(
    'W starts a new part and Tab temporarily inverts the configured dimension visibility',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1300, 820));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench())..select(1);
      final before = e.project;
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final drawing = find.byKey(const Key('drawing'));
      DrawingPainter painter() =>
          t.widget<CustomPaint>(drawing).painter! as DrawingPainter;
      await t.sendKeyEvent(LogicalKeyboardKey.keyW);
      expect(e.tool, Tool.beam);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      for (final byDefault in [true, false]) {
        if (!byDefault) {
          await t.tap(find.text('Шаг 1 мм'));
          await t.pumpAndSettle();
          await t.tap(find.text('Чертёж').last);
          await t.pumpAndSettle();
          await t.tap(find.text('Только с Tab'));
          await t.pumpAndSettle();
          await t.tap(find.text('Готово'));
          await t.pumpAndSettle();
        }
        expect(painter().stockLabels.isNotEmpty, byDefault);
        await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
        expect(painter().stockLabels.isNotEmpty, !byDefault);
        await t.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
        await t.pump();
        expect(e.dimensionsVisible, !byDefault);
        await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
        expect(painter().stockLabels.isNotEmpty, byDefault);
      }
      expect(e.project, same(before));
      expect(e.canUndo, false);
      final field = find.descendant(
        of: find.byKey(const ValueKey('size-1-0')),
        matching: find.byType(EditableText),
      );
      await t.tap(field);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyW);
      expect(e.tool, Tool.select);
      await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(e.dimensionTabHeld, false);
      await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
      expect(t.widget<EditableText>(field).focusNode.hasFocus, false);
    },
  );

  testWidgets(
    'Holding Tab and an arrow keeps moving the selected part without moving focus',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1300, 820));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final e = Editor(Project.bench().withWorkspace(Vector3(1200, 360, 450)))
        ..setView(ViewAngle.front)
        ..dimensionsByDefault = false
        ..select(1);
      final start = e.single!.origin.z;
      await t.pumpWidget(NeprostoApp(editor: e));
      await t.pumpAndSettle();
      final focus = FocusManager.instance.primaryFocus!;
      final positionBox = find.byKey(const ValueKey('position-2'));
      final position = find.descendant(
        of: positionBox,
        matching: find.byType(EditableText),
      );
      final mac = defaultTargetPlatform == TargetPlatform.macOS;
      if (mac) {
        final semantics = t.getSemantics(positionBox);
        expect(semantics.flagsCollection.isTextField, isFalse);
        expect(semantics.value, '${start.round()}');
      }

      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(e.dimensionsVisible, isFalse);
      expect(e.single!.origin.z, start + 1);

      await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
      for (final steps in [2, 3, 4]) {
        await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
        await t.pump();
        expect(FocusManager.instance.primaryFocus, same(focus));
        expect(e.single!.origin.z, start + steps);
        expect(e.dimensionsVisible, isTrue);
      }

      await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(e.dimensionsVisible, isFalse);
      expect(e.single!.origin.z, start + 5);

      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
      await t.pumpAndSettle();
      expect(e.selection, {1});
      expect(e.single!.origin.z, start + 5);
      expect(FocusManager.instance.primaryFocus, same(focus));

      await t.tap(position);
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(position).focusNode.hasFocus, isTrue);
      expect(t.getSemantics(position).flagsCollection.isTextField, isTrue);
      await t.enterText(position, '-2.75');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(e.single!.origin.z, -2.75);
      expect(t.widget<EditableText>(position).controller.text, '-2.75');
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
