import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/rendering.dart' show ClipRRectLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/desktop.dart';
import 'package:neprosto/editor/finish_picker.dart';
import 'package:neprosto/editor/drawing.dart';
import 'package:neprosto/editor/scene.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/name_dialog.dart';
import 'package:neprosto/editor/parts_panel.dart';
import 'package:neprosto/main.dart';

void main() {
  Future<void> mount(WidgetTester tester, [Editor? editor]) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      NeprostoApp(editor: editor ?? Editor(Project.bench())),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'The settings panel travels between the button and its full bounds in both directions',
    (tester) async {
      await mount(tester);
      final button = find.byTooltip('Настройки');
      final source = tester.getRect(button);
      await tester.tap(button);
      await tester.pump();

      final context = tester.element(find.byType(DeskDialog));
      final route = ModalRoute.of(context)! as DeskDialogRoute;
      expect(route.source!.bounds, source);
      final surface = find.byKey(DeskDialogRoute.surfaceKey(context)!);
      var target = tester.getRect(surface);
      expect(source.width, lessThan(target.width));
      expect(source.height, lessThan(target.height));

      void expectFrame() {
        final progress = Curves.easeInOutCubic.transform(
          route.animation!.value,
        );
        expect(progress, inExclusiveRange(.2, .8));
        final frame = Rect.lerp(source, target, progress)!;
        final clips = tester.layers.whereType<ClipRRectLayer>().map(
          (layer) => layer.clipRRect!.outerRect,
        );
        expect(clips, contains(rectMoreOrLessEquals(frame, epsilon: .01)));
      }

      final half = route.transitionDuration ~/ 2;
      await tester.pump(half);
      expectFrame();
      await tester.pumpAndSettle();
      final title = find.descendant(
        of: surface,
        matching: find.text('Настройки'),
      );
      expect(tester.getCenter(title).dx, closeTo(target.center.dx, .01));
      final close = find.descendant(
        of: surface,
        matching: find.byTooltip('Закрыть'),
      );
      final closeBounds = tester.getRect(close);
      final titleBounds = tester.getRect(title);
      if (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.iOS) {
        expect(closeBounds.right, lessThan(titleBounds.left));
      } else {
        expect(closeBounds.left, greaterThan(titleBounds.right));
      }
      const delta = Offset(77, -42);
      await tester.drag(title, delta, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      target = target.shift(delta);
      expect(tester.getRect(surface), rectMoreOrLessEquals(target));
      await tester.tap(close);
      await tester.pump();
      await tester.pump(half);
      expectFrame();
      await tester.pumpAndSettle();
      expect(surface, findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'Linux checks the GTK close button position each time the dialog opens',
    (tester) async {
      const channel = MethodChannel('neprosto/window-settings');
      final messenger = tester.binding.defaultBinaryMessenger;
      var layout = 'close,minimize,maximize:menu';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'decorationLayout');
        return layout;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await mount(tester);
      for (final onLeft in [true, false]) {
        if (!onLeft) layout = 'menu:minimize,maximize,close';
        await tester.tap(find.byTooltip('Настройки'));
        await tester.pumpAndSettle();
        final dialog = find.byType(DeskDialog);
        final title = find.descendant(
          of: dialog,
          matching: find.text('Настройки'),
        );
        final close = find.descendant(
          of: dialog,
          matching: find.byTooltip('Закрыть'),
        );
        expect(tester.getCenter(close).dx < tester.getCenter(title).dx, onLeft);
        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'A required name prompt stays fixed until cancelled or completed',
    (tester) async {
      await mount(tester);
      final result = showNameDialog(
        tester.element(find.byKey(const Key('drawing'))),
        'Название проекта',
        '',
      );
      await tester.pumpAndSettle();
      final dialog = find.byType(DeskDialog);
      final surface = find.byKey(
        DeskDialogRoute.surfaceKey(tester.element(dialog))!,
      );
      final bounds = tester.getRect(surface);
      expect(
        find.descendant(of: dialog, matching: find.byTooltip('Закрыть')),
        findsNothing,
      );
      await tester.drag(
        find.descendant(of: dialog, matching: find.text('Название проекта')),
        const Offset(120, 60),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(surface), bounds);
      final done = find.widgetWithText(DeskButton, 'Готово');
      expect(tester.widget<DeskButton>(done).onPressed, isNull);
      await tester.enterText(
        find.byKey(const ValueKey('rename-field')),
        'Шкаф',
      );
      await tester.pump();
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(await result, 'Шкаф');
    },
  );

  testWidgets(
    'Dragging keeps the full dialog inside the resized workspace',
    (tester) async {
      await mount(tester);
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      final surface = find.byKey(
        DeskDialogRoute.surfaceKey(tester.element(find.byType(DeskDialog)))!,
      );
      final title = find.descendant(
        of: surface,
        matching: find.text('Настройки'),
      );
      await tester.drag(title, const Offset(-1600, -1000));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(surface), const Offset(18, 18));
      await tester.drag(title, const Offset(1600, 1000));
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(surface), const Offset(1262, 782));
      await tester.binding.setSurfaceSize(const Size(960, 680));
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(surface), const Offset(942, 662));
      expect(tester.getRect(surface).topLeft.dx, greaterThanOrEqualTo(18));
      expect(tester.getRect(surface).topLeft.dy, greaterThanOrEqualTo(18));
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'A canvas double-click starts at the projected bounds of the clicked board',
    (tester) async {
      final editor = Editor(Project.bench())..setView(ViewAngle.top);
      await mount(tester, editor);
      final drawing = find.byKey(const Key('drawing'));
      final scene =
          (tester.widget<CustomPaint>(drawing).painter! as DrawingPainter)
              .scene;
      final local = editor.camera.project(Vector3(240, 40, 450), scene.size);
      final board = scene.hit(local)!.beam;
      final origin = tester.getTopLeft(drawing);
      final projectedCorners = board.corners.map(
        (p) => editor.camera.project(p, scene.size),
      );
      final expected = (Path()..addPolygon(projectedCorners.toList(), true))
          .getBounds()
          .intersect(Offset.zero & scene.size)
          .shift(origin);
      await tester.tapAt(origin + local);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(origin + local);
      await tester.pumpAndSettle();
      final route =
          ModalRoute.of(tester.element(find.byType(DeskDialog)))!
              as DeskDialogRoute;
      expect(
        route.source!.bounds,
        rectMoreOrLessEquals(expected, epsilon: .01),
      );
    },
  );

  testWidgets(
    'A moved part dialog and its nested finish dialog move independently',
    (tester) async {
      final nativeMenu = defaultTargetPlatform == TargetPlatform.macOS;
      if (nativeMenu) {
        const popup = MethodChannel('neprosto/popup');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(popup, (call) async {
          if (call.method != 'contextMenu') return null;
          return (call.arguments['items'] as List).indexOf(
            'Название и размеры…',
          );
        });
        addTearDown(() => messenger.setMockMethodCallHandler(popup, null));
      }
      final project = Project.bench();
      final editor = Editor(project);
      await mount(tester, editor);
      final label = find.descendant(
        of: find.byType(PartsPanel),
        matching: find.text(project.byId[1]!.name),
      );
      final row = find.ancestor(
        of: label,
        matching: find.byKey(const ValueKey(1)),
      );
      await tester.tap(
        label,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      if (!nativeMenu) {
        await tester.tap(find.text('Название и размеры…'));
        await tester.pumpAndSettle();
      }
      final parent = find.byType(DeskDialog);
      final partRoute =
          ModalRoute.of(tester.element(parent))! as DeskDialogRoute;
      final rowBounds = tester.getRect(row);
      expect(partRoute.source!.bounds.topLeft, rowBounds.topLeft);
      expect(partRoute.source!.bounds.width, rowBounds.width);

      final parentSurface = find.byKey(
        DeskDialogRoute.surfaceKey(tester.element(parent))!,
      );
      final name = find.byKey(const ValueKey('part-dialog-name'));
      await tester.enterText(name, 'Сиденье');
      await tester.pump();
      final nameFocus = FocusManager.instance.primaryFocus!;
      final handle =
          tester.getRect(parentSurface).topCenter + const Offset(0, 9);
      await tester.dragFrom(
        handle,
        const Offset(-1600, -1000),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final parentRect = tester.getRect(parentSurface);
      expect(parentRect.topLeft, const Offset(12, 12));
      expect(nameFocus.hasPrimaryFocus, isTrue);

      final button = find.descendant(
        of: parent,
        matching: find.byType(PartFinishButton),
      );
      final source = tester.getRect(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      final nested =
          ModalRoute.of(tester.element(find.byType(DeskDialog).last))!
              as DeskDialogRoute;
      expect(nested.source!.bounds, source);
      final nestedSurface = find.byKey(
        DeskDialogRoute.surfaceKey(
          tester.element(find.byType(DeskDialog).last),
        )!,
      );
      final title = tester
          .widget<DeskDialog>(find.byType(DeskDialog).last)
          .title;
      final nestedRect = tester.getRect(nestedSurface);
      const delta = Offset(95, 33);
      await tester.drag(find.byWidget(title), delta);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(nestedSurface),
        rectMoreOrLessEquals(nestedRect.shift(delta)),
      );
      expect(tester.getRect(parentSurface), parentRect);
      await tester.tap(
        find.descendant(of: nestedSurface, matching: find.byTooltip('Закрыть')),
      );
      await tester.pumpAndSettle();
      expect(ModalRoute.of(tester.element(parent)), same(partRoute));
      expect(tester.getRect(parentSurface), parentRect);
      expect(
        find.descendant(of: name, matching: find.text('Сиденье')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: parentSurface, matching: find.byTooltip('Закрыть')),
      );
      await tester.pumpAndSettle();
      expect(parent, findsNothing);
      expect(editor.project, same(project));
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('Reduced motion presents and dismisses the panel immediately', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await mount(tester);
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pump();
    final panel = find.byType(DeskDialog);
    final route = ModalRoute.of(tester.element(panel))! as DeskDialogRoute;
    expect(route.transitionDuration, Duration.zero);
    expect(route.animation!.isCompleted, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(panel, findsNothing);
  });
}
