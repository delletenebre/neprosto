import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/fitting_library_dialog.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/project_tabs.dart';

void main() {
  final panel = Beam(
    1,
    'Top',
    Vector3.zero(),
    Vector3(400, 220, 19),
    axis(0),
    axis(1),
  );
  final side = panel.copy(
    id: 2,
    origin: Vector3(0, 239, 0),
    size: Vector3(400, 300, 19),
    along: axis(0),
    across: axis(2),
  );

  test('Camar centres follow the plate drawing and obtain blind depth from the saved template', () async {
    const t = FittingTemplate.camar;
    expect(t.needsDepth, isTrue);
    expect(t.bores.map((b) => (b.x, b.y)), [
      (20, 8),
      (52, 8),
      (20, 72),
      (52, 72),
    ]);
    final configured = FittingTemplate.fromJson({...t.toJson(), 'depth': 11.5});
    String? stored;
    final library = FittingLibrary(persist: (s) async => stored = s);
    await library.replace([configured]);
    final loaded = FittingLibrary.decode(stored).single;
    final doc = Project('', [panel, side]);
    final contact = connectionContacts(doc.beams).first;
    final editor = Editor(doc)
      ..fittingLibrary = library
      ..connectionFittings = {...defaultFittings, ConnectionClick.alt: t};
    expect(editor.fittingsFor(contact)[ConnectionClick.alt], same(configured));
    await library.replace([]);
    expect(
      editor.fittingsFor(contact)[ConnectionClick.alt],
      isA<ConnectionFitting>(),
    );
    await library.replace([configured]);
    expect(contact.bore(t, contact.center).issue, isNotNull);
    final holes = contact.bore(loaded, contact.center);
    expect(holes.issue, isNull);
    expect(holes.layouts[1]!.faces, isEmpty);
    expect(holes.layouts[2]!.faces, hasLength(4));
    for (final h in holes.layouts[2]!.faces) {
      expect(h.depth, 11.5);
      expect(h.diameter, 10);
    }
    final drilled = doc.edit({2}, (b) => withDrillLayout(b, holes.layouts[2]!));
    final saved = Project.decode(drilled.encode());
    final reopened = connectionContacts(saved.beams).first;
    expect(reopened.marks.single.distanceTo(contact.center), lessThan(1e-6));
    expect(reopened.bore(loaded, contact.center).issue, isNotNull);
    expect(saved.byId[2]!.drillGroups.members.values.toSet(), hasLength(1));
    final tabs = ProjectTabs(Editor(doc)..fittingLibrary = library);
    tabs.open(Project('Next', []));
    expect(tabs.editor.fittingLibrary, same(library));
    final failed = FittingLibrary(
      persist: (_) async => throw StateError('full'),
    );
    await expectLater(failed.replace([]), throwsStateError);
    expect(failed.templates, [t]);
  });

  test(
    'A mixed template routes edge and face rules to their respective parts',
    () {
      const t = FittingTemplate('mixed', 'Mixed', 30, 20, [
        FittingBore(MountSurface.edge, 0, 0, 5, depth: 28),
        FittingBore(MountSurface.face, 20, 0, 6, through: true),
      ]);
      final c = connectionContacts([panel, side]).first;
      final layout = c.bore(t, c.center);
      expect(layout.issue, isNull);
      expect(layout.layouts[1]!.edges.single.depth, 28);
      expect(layout.layouts[2]!.faces.single.depth, isNull);
      expect(c.bore(t, c.center + c.along * 197).issue, isNotNull);
      expect(
        connectionContacts([
          panel,
          panel.copy(id: 2, origin: Vector3(0, 0, 19)),
        ]).first.supports(t),
        isFalse,
      );
    },
  );

  testWidgets(
    'Edit, add by diagram, duplicate, delete and cancel the fitting library',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? disk;
      final library = FittingLibrary(persist: (s) async => disk = s);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showFittingLibrary(context, library),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> fill(String key, String text) async {
        final f = find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(EditableText),
        );
        await tester.enterText(f, text);
        await tester.pump();
      }

      await tap(find.text('Open'));
      await tap(find.text('Camar 807.02 Z1 IN'));
      await fill('fitting-depth', '11.5');
      await tap(find.text('Применить'));
      await tap(find.text('Новый крепёж'));
      await fill('fitting-name', 'Шаблон 24');
      final diagram = find.byKey(const ValueKey('fitting-diagram'));
      await tester.dragFrom(
        tester.getCenter(diagram),
        const Offset(-340, -260),
      );
      await tester.pumpAndSettle();
      String coordinate(String key) => tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text;
      expect(double.parse(coordinate('rule-x-0').replaceAll(',', '.')), 2.5);
      expect(double.parse(coordinate('rule-y-0').replaceAll(',', '.')), 2.5);
      await tap(find.text('В центр'));
      expect(coordinate('rule-x-0'), '30');
      await tap(find.text('Добавить отверстие'));
      await tester.tapAt(tester.getTopLeft(diagram) + const Offset(3, 3));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fitting-hole-1')), findsNothing);
      await tap(find.byKey(const ValueKey('fitting-diagram')));
      await tap(find.text('Торец'));
      await fill('rule-x-1', '24');
      await fill('rule-y-1', '0');
      await tap(find.text('Применить'));
      await tap(find.text('Сохранить'));
      final loaded = FittingLibrary.decode(disk);
      expect(loaded.first.depth, 11.5);
      expect(loaded.last.bores.last.surface, MountSurface.edge);
      expect(loaded.last.bores.last.x, 24);
      await tap(find.text('Open'));
      await tap(find.byTooltip('Дублировать').last);
      await fill('fitting-name', 'Копия');
      await tap(find.text('Применить'));
      await tap(find.byTooltip('Удалить').first);
      await tap(find.text('Отмена'));
      expect(library.templates.map((t) => t.label), [
        'Camar 807.02 Z1 IN',
        'Шаблон 24',
      ]);
    },
  );
}
