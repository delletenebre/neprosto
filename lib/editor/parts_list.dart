import 'dart:math' as math;

import '../l10n/strings.dart';
import 'palette.dart';
import 'desk_text_field.dart';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart' show Divider;

import 'controller.dart';
import 'desktop.dart';
import 'drawing.dart';
import 'model.dart';
import 'part_finish.dart';
import 'parts_workbook.dart';
import 'step.dart';
import 'storage.dart';

class PartsList extends StatefulWidget {
  const PartsList(this.editor, {super.key});
  final Editor editor;
  @override
  State<PartsList> createState() => _PartsListState();
}

class _PartsListState extends State<PartsList> {
  final query = TextEditingController();
  var column = 0, ascending = true;
  bool showWoodStock = false;
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  bool exporting = false;
  String? exportMessage;

  Future<void> exportWorkbook(Project project) async {
    if (exporting) return;
    final entries = rows(project, forExport: true);
    if (entries.isEmpty) return;
    setState(() {
      exportMessage = null;
      exporting = true;
    });
    final strings = context.strings;
    String? message;
    try {
      if (await savePartsWorkbook(
        project,
        entries,
        unit: widget.editor.displayUnit,
      )) {
        message = kIsWeb ? strings.downloadStarted : strings.excelFileSaved;
      }
    } catch (_) {
      message = strings.workbookSaveError;
    } finally {
      if (mounted) {
        setState(() {
          exporting = false;
          exportMessage = message;
        });
      }
    }
  }

  List<StockRow> rows(Project p, {bool forExport = false}) {
    final groups = <Record, List<Beam>>{};
    for (final b in matchingParts(p.beams)) {
      final key = forExport
          ? stockShape(b)
          : (
              b.name,
              stockSizeKey(blankLength(b)),
              stockSizeKey(b.size.y),
              stockSizeKey(b.size.z),
            );
      (groups[key] ??= []).add(b);
    }
    String name(StockRow row) => forExport ? row.name : row.sample.name;
    final result = groups.values.map(StockRow.new).toList();
    result.sort((a, b) {
      final diff = column == 0
          ? name(a).toLowerCase().compareTo(name(b).toLowerCase())
          : a.number(column).compareTo(b.number(column));
      if (diff == 0) return a.sample.id.compareTo(b.sample.id);
      return ascending ? diff : -diff;
    });
    return result;
  }

  Iterable<Beam> matchingParts(Iterable<Beam> parts) {
    final search = query.text.trim().toLowerCase();
    return parts.where((part) => part.name.toLowerCase().contains(search));
  }

  Widget cell(int i, Widget child) => Expanded(
    flex: const [41, 19, 14, 14, 12][i],
    child: Align(
      alignment: i == 0 ? Alignment.centerLeft : Alignment.centerRight,
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.editor,
    builder: (_, _) {
      final p = widget.editor.project, input = widget.editor.lengthInput;
      final s = context.strings;
      final wood = p.beams.where((part) => part.material == PartMaterial.wood);
      final showStock = showWoodStock && wood.isNotEmpty;
      final entries = showStock ? const <StockRow>[] : rows(p);
      final stock = showStock
          ? _woodStock(matchingParts(wood))
          : const <_WoodStockRow>[];
      final total = showStock ? wood.length : p.beams.length;
      final matched = showStock
          ? stock.fold(0, (n, row) => n + row.count)
          : entries.fold(0, (n, row) => n + row.parts.length);
      final count = query.text.trim().isEmpty
          ? s.pieceCount(total)
          : s.searchMatches(matched, total);
      return DeskDialog(
        maxWidth: 880,
        title: Text(context.strings.partsList),
        content: SizedBox(
          width: 800,
          height: (MediaQuery.sizeOf(context).height * .52).clamp(190.0, 480.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                spacing: controlGap,
                children: [
                  Expanded(
                    child: Text(
                      '${p.name} · $count${showStock ? '' : ' · ${input.unit.title.toLowerCase()}'}',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.muted,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 174,
                    child: DeskSearchField(
                      controller: query,
                      placeholder: context.strings.findAPart,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (wood.isNotEmpty) ...[
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DeskSegments(showStock, {
                    false: s.partsLabel,
                    true: s.woodStock,
                  }, (value) => setState(() => showWoodStock = value)),
                ),
                const SizedBox(height: 8),
              ],
              if (showStock)
                Expanded(child: _WoodStockTable(stock, input.unit))
              else ...[
                Row(
                  children: [
                    for (final (i, title) in [
                      context.strings.part,
                      context.strings.stockLength,
                      context.strings.width,
                      context.strings.thickness,
                      context.strings.qty,
                    ].indexed)
                      cell(
                        i,
                        DeskButton(
                          plain: true,
                          onPressed: () => setState(() {
                            ascending = i == column ? !ascending : true;
                            column = i;
                          }),
                          child: Text(
                            '$title${i == column ? (ascending ? ' ↑' : ' ↓') : ''}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const Divider(height: 1),
                Expanded(
                  child: entries.isEmpty
                      ? Center(
                          child: Text(
                            p.beams.isEmpty
                                ? context.strings.thisProjectHasNoPartsYet
                                : context.strings.noMatchingParts,
                          ),
                        )
                      : ListView.separated(
                          itemCount: entries.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final row = entries[i];
                            return ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 32),
                              child: Row(
                                children: [
                                  cell(
                                    0,
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      child: Text(row.sample.name),
                                    ),
                                  ),
                                  for (var n = 1; n <= 4; n++)
                                    cell(
                                      n,
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 8,
                                        ),
                                        child: Text(
                                          n == 4
                                              ? '${row.parts.length}'
                                              : input.formatStockLength(
                                                  row.number(n),
                                                ),
                                          style: mono,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (exportMessage != null)
            Text(
              exportMessage!,
              style: TextStyle(color: context.colors.muted, fontSize: 12),
            ),
          if (!showStock)
            DeskButton(
              onPressed: entries.isEmpty || exporting
                  ? null
                  : () => exportWorkbook(p),
              icon: const Icon(CupertinoIcons.square_arrow_up, size: 15),
              label: Text(context.strings.exportToExcel),
            ),
          DeskButton(
            primary: true,
            onPressed: () => Navigator.pop(context),
            child: Text(context.strings.close),
          ),
        ],
      );
    },
  );
}

typedef _WoodStockRow = ({
  double smallSide,
  double largeSide,
  int count,
  double length,
});

List<_WoodStockRow> _woodStock(Iterable<Beam> parts) {
  final sections = <(int, int), _WoodStockRow>{};
  for (final part in parts) {
    final small = math.min(part.size.y, part.size.z);
    final large = math.max(part.size.y, part.size.z);
    final key = (stockSizeKey(small), stockSizeKey(large));
    final previous = sections[key];
    sections[key] = (
      smallSide: small,
      largeSide: large,
      count: (previous?.count ?? 0) + 1,
      length: (previous?.length ?? 0) + blankLength(part),
    );
  }
  return sections.values.toList()..sort((a, b) {
    final order = a.smallSide.compareTo(b.smallSide);
    return order == 0 ? a.largeSide.compareTo(b.largeSide) : order;
  });
}

class _WoodStockTable extends StatelessWidget {
  const _WoodStockTable(this.rows, this.unit);
  final List<_WoodStockRow> rows;
  final LengthUnit unit;

  Widget row(
    String section,
    String quantity,
    String length, {
    bool header = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    child: Row(
      spacing: 12,
      children: [
        for (final (i, value) in [section, quantity, length].indexed)
          Expanded(
            flex: i == 0 ? 2 : 1,
            child: Text(
              value,
              textAlign: i == 0 ? TextAlign.start : TextAlign.end,
              style: header
                  ? const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)
                  : i == 0
                  ? null
                  : mono,
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final meters = NumberFormat('0.######', s.localeName);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(s.stockSection, s.qty, s.linearMeters, header: true),
        const Divider(height: 1),
        Expanded(
          child: rows.isEmpty
              ? Center(child: Text(s.noMatchingParts))
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final stock = rows[i];
                    return row(
                      '${unit.formatStockLength(stock.smallSide)} × '
                          '${unit.formatStockLength(stock.largeSide)} ${unit.symbol}',
                      '${stock.count}',
                      meters.format(stock.length / 1000),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
