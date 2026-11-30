import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;

import '../l10n/strings.dart';
import 'controls.dart';
import 'desk_text_field.dart';
import 'desktop.dart';
import 'model.dart';
import 'palette.dart';

Future<bool> showFittingLibrary(
  BuildContext context,
  FittingLibrary library,
) async =>
    await showDeskDialog<bool>(
      context: context,
      builder: (_) => _LibraryDialog(library),
    ) ??
    false;

class _LibraryDialog extends StatefulWidget {
  const _LibraryDialog(this.library);
  final FittingLibrary library;
  @override
  State<_LibraryDialog> createState() => _LibraryDialogState();
}

class _LibraryDialogState extends State<_LibraryDialog> {
  late final templates = [...widget.library.templates];
  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String? error;
  bool saving = false;

  Future<void> edit([FittingTemplate? original, bool copy = false]) async {
    final result = await showDeskDialog<FittingTemplate>(
      context: context,
      builder: (_) => _TemplateEditor(original, copy),
    );
    if (result == null || !mounted) return;
    setState(() {
      final i = templates.indexWhere((t) => t.id == result.id);
      if (i < 0) {
        templates.add(result);
      } else {
        templates[i] = result;
      }
      search.clear();
    });
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.library.replace(templates);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          error = context.strings.settingsSaveError;
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return DeskDialog(
      maxWidth: 510,
      title: Text(s.fittingLibrary),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 7,
        children: [
          if (templates.length > 5)
            DeskTextField(
              controller: search,
              placeholder: s.fittingSearch,
              onChanged: (_) => setState(() {}),
            ),
          for (final t in templates.where(
            (t) => t.label.toLowerCase().contains(search.text.toLowerCase()),
          ))
            Row(
              children: [
                Expanded(
                  child: DeskButton(
                    plain: true,
                    onPressed: () => edit(t),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(t.label),
                    ),
                  ),
                ),
                Text(
                  '${mm(t.width)} × ${mm(t.height)} ${s.mm}',
                  style: TextStyle(color: context.colors.muted),
                ),
                DeskIcon(Icons.copy_outlined, s.duplicate, () => edit(t, true)),
                DeskIcon(
                  Icons.delete_outline,
                  s.delete,
                  () => setState(() {
                    templates.remove(t);
                    if (templates.length <= 5) search.clear();
                  }),
                ),
              ],
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: DeskButton(
              icon: const Icon(Icons.add, size: 16),
              label: Text(s.newFitting),
              onPressed: () => edit(),
            ),
          ),
          if (error != null)
            Text(error!, style: TextStyle(color: context.colors.danger)),
        ],
      ),
      actions: [
        DeskButton(
          plain: true,
          onPressed: saving ? null : () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        DeskButton(
          primary: true,
          onPressed: saving ? null : save,
          child: Text(s.save),
        ),
      ],
    );
  }
}

enum _DepthMode { common, custom, through }

class _RuleDraft {
  _RuleDraft(FittingBore b, LengthUnit unit)
    : surface = b.surface,
      mode = b.through
          ? _DepthMode.through
          : b.depth == null
          ? _DepthMode.common
          : _DepthMode.custom,
      x = _field(b.x, unit),
      y = _field(b.y, unit),
      diameter = _field(b.diameter, unit),
      depth = _field(b.depth, unit);
  MountSurface surface;
  _DepthMode mode;
  final LengthEditingController x, y, diameter, depth;
  FittingBore? get value {
    final a = x.millimeters, b = y.millimeters, d = diameter.millimeters;
    if (a == null ||
        b == null ||
        d == null ||
        d <= 0 ||
        mode == _DepthMode.custom && (depth.millimeters ?? 0) <= 0) {
      return null;
    }
    return FittingBore(
      surface,
      a,
      b,
      d,
      through: mode == _DepthMode.through,
      depth: mode == _DepthMode.custom ? depth.millimeters : null,
    );
  }

  void dispose() {
    for (final c in [x, y, diameter, depth]) {
      c.dispose();
    }
  }
}

LengthEditingController _field(double? mm, LengthUnit unit) =>
    LengthEditingController((unit: unit, increment: null), mm);

class _TemplateEditor extends StatefulWidget {
  const _TemplateEditor(this.original, this.copy);
  final FittingTemplate? original;
  final bool copy;
  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor> {
  // Fitting drawings and manufacturer's dimensions are specified in mm.
  static const unit = LengthUnit.millimeter;
  late final original = widget.original;
  late final id = original != null && !widget.copy
      ? original!.id
      : DateTime.now().microsecondsSinceEpoch.toString();
  late final name = TextEditingController(
    text: widget.copy
        ? '${original!.label} · ${context.strings.copy}'
        : original?.label ?? '',
  );
  late final width = _field(original?.width ?? 60, unit),
      height = _field(original?.height ?? 80, unit),
      depth = _field(original == null ? 10 : original!.depth, unit);
  late final rules = [
    for (final b
        in original?.bores ?? [const FittingBore(MountSurface.face, 0, 0, 5)])
      _RuleDraft(b, unit),
  ];
  int selected = 0;
  bool adding = false;
  final retired = <_RuleDraft>[];
  void changed() => setState(() {});
  @override
  void dispose() {
    for (final c in [name, width, height, depth]) {
      c.dispose();
    }
    for (final r in [...rules, ...retired]) {
      r.dispose();
    }
    super.dispose();
  }

  Widget field(String label, LengthEditingController c, String key) => SizedBox(
    width: 100,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 12, color: context.colors.muted),
        ),
        Semantics(
          label: label,
          child: DraftLengthField(c, changed, key: ValueKey(key)),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final rule = rules[selected];
    final bores = [for (final r in rules) r.value];
    final draft = FittingTemplate(
      id,
      name.text.trim(),
      width.millimeters ?? 0,
      height.millimeters ?? 0,
      bores.nonNulls.toList(),
      depth: depth.millimeters,
    );
    final issue =
        bores.contains(null) ||
            depth.text.isNotEmpty && depth.millimeters == null
        ? s.fittingInvalid
        : draft.issue;
    void select(int i) => setState(() {
      selected = i;
      adding = false;
    });
    void addAt(Offset p) => setState(() {
      final next = _RuleDraft(
        FittingBore(
          rule.surface,
          p.dx.roundToDouble(),
          p.dy.roundToDouble(),
          rule.diameter.millimeters ?? 5,
          depth: rule.value?.depth,
          through: rule.mode == _DepthMode.through,
        ),
        unit,
      );
      rules.add(next);
      selected = rules.length - 1;
      adding = false;
    });
    return DeskDialog(
      maxWidth: 590,
      title: Text(original == null ? s.newFitting : s.fittingEditor),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          DeskTextField(
            key: const ValueKey('fitting-name'),
            controller: name,
            placeholder: s.fittingName,
            autofocus: original == null,
            onChanged: (_) => changed(),
          ),
          Wrap(
            spacing: 12,
            runSpacing: 5,
            children: [
              field(s.width, width, 'fitting-width'),
              field(s.fittingHeight, height, 'fitting-height'),
              field(s.fittingCommonDepth, depth, 'fitting-depth'),
            ],
          ),
          _FittingDiagram(
            width: draft.width,
            height: draft.height,
            bores: bores,
            selected: selected,
            adding: adding,
            select: select,
            add: addAt,
            move: (i, p) => setState(() {
              rules[i].x.setMillimeters(p.dx.roundToDouble());
              rules[i].y.setMillimeters(p.dy.roundToDouble());
            }),
          ),
          Text(
            adding ? s.fittingAddPoint : s.fittingOriginHint,
            style: TextStyle(fontSize: 12, color: context.colors.muted),
          ),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < rules.length; i++)
                DeskButton(
                  key: ValueKey('fitting-hole-$i'),
                  active: selected == i,
                  onPressed: () => select(i),
                  child: Text('${i + 1}'),
                ),
              DeskButton(
                icon: const Icon(Icons.add, size: 15),
                label: Text(s.addHole),
                active: adding,
                onPressed: () => setState(() => adding = !adding),
              ),
              DeskIcon(
                Icons.delete_outline,
                s.delete,
                rules.length <= 1
                    ? null
                    : () => setState(() {
                        retired.add(rules.removeAt(selected));
                        selected = math.min(selected, rules.length - 1);
                        adding = false;
                      }),
              ),
            ],
          ),
          DeskSegments(rule.surface, {
            for (final surface in MountSurface.values) surface: surface.label,
          }, (v) => setState(() => rule.surface = v)),
          Wrap(
            spacing: 12,
            runSpacing: 5,
            children: [
              field('X', rule.x, 'rule-x-$selected'),
              field('Y', rule.y, 'rule-y-$selected'),
              field(s.holeDiameter, rule.diameter, 'rule-diameter-$selected'),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MenuChoice<_DepthMode>(
                label: switch (rule.mode) {
                  _DepthMode.common => s.fittingCommonDepth,
                  _DepthMode.custom => s.blindHole,
                  _DepthMode.through => s.throughHole,
                },
                selected: rule.mode,
                items: [
                  (_DepthMode.common, s.fittingCommonDepth),
                  (_DepthMode.custom, s.blindHole),
                  (_DepthMode.through, s.throughHole),
                ],
                change: (v) => setState(() {
                  rule.mode = v;
                  if (v == _DepthMode.custom &&
                      rule.depth.millimeters == null) {
                    rule.depth.setMillimeters(depth.millimeters ?? 10);
                  }
                }),
              ),
              if (rule.mode == _DepthMode.custom)
                field(s.rabbetDepth, rule.depth, 'rule-depth-$selected'),
            ],
          ),
          if (issue != null && (draft.label.isNotEmpty || name.text.isNotEmpty))
            Text(issue, style: TextStyle(color: context.colors.danger))
          else if (draft.needsDepth)
            Text(
              s.fittingDepthNeeded,
              style: TextStyle(color: context.colors.muted),
            ),
        ],
      ),
      actions: [
        DeskButton(
          plain: true,
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        DeskButton(
          primary: true,
          onPressed: issue == null ? () => Navigator.pop(context, draft) : null,
          child: Text(s.apply),
        ),
      ],
    );
  }
}

class _FittingDiagram extends StatefulWidget {
  const _FittingDiagram({
    required this.width,
    required this.height,
    required this.bores,
    required this.selected,
    required this.adding,
    required this.select,
    required this.add,
    required this.move,
  });
  final double width, height;
  final List<FittingBore?> bores;
  final int selected;
  final bool adding;
  final ValueChanged<int> select;
  final ValueChanged<Offset> add;
  final void Function(int, Offset) move;
  @override
  State<_FittingDiagram> createState() => _FittingDiagramState();
}

class _FittingDiagramState extends State<_FittingDiagram> {
  ({int index, double scale, Offset point, Offset pointer})? drag;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 172,
    child: LayoutBuilder(
      builder: (context, box) {
        final body = Rect.fromLTWH(
          0,
          0,
          widget.width.clamp(1, 1e8),
          widget.height.clamp(1, 1e8),
        );
        var bounds = body;
        for (final h in widget.bores.nonNulls) {
          bounds = bounds.expandToInclude(
            Rect.fromCircle(center: Offset(h.x, h.y), radius: h.diameter / 2),
          );
        }
        final scale = math.min(
          (box.maxWidth - 42) / bounds.width,
          (box.maxHeight - 28) / bounds.height,
        );
        final origin = box.biggest.center(Offset.zero) - bounds.center * scale;
        Offset screen(Offset p) => origin + p * scale;
        int? hitAt(Offset at) {
          var nearest = double.infinity;
          int? hit;
          for (final (i, h) in widget.bores.indexed) {
            if (h == null) continue;
            final d = (screen(Offset(h.x, h.y)) - at).distance;
            if (d <= math.max(h.diameter * scale / 2, 10) && d < nearest) {
              nearest = d;
              hit = i;
            }
          }
          return hit;
        }

        final colors = context.colors;
        return ClipRect(
          child: GestureDetector(
            key: const ValueKey('fitting-diagram'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (ev) {
              if (widget.adding) {
                widget.add((ev.localPosition - origin) / scale);
                return;
              }
              final hit = hitAt(ev.localPosition);
              if (hit != null) widget.select(hit);
            },
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: (ev) {
              final i = hitAt(ev.localPosition);
              if (i == null || widget.adding) return;
              final h = widget.bores[i]!;
              drag = (
                index: i,
                scale: scale,
                point: Offset(h.x, h.y),
                pointer: ev.localPosition,
              );
              widget.select(i);
            },
            onPanUpdate: (ev) {
              final d = drag;
              if (d != null) {
                widget.move(
                  d.index,
                  d.point + (ev.localPosition - d.pointer) / d.scale,
                );
              }
            },
            onPanEnd: (_) => drag = null,
            onPanCancel: () => drag = null,
            child: ColoredBox(
              color: colors.paper,
              child: Stack(
                children: [
                  Positioned.fromRect(
                    rect: Rect.fromPoints(origin, screen(body.bottomRight)),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.field,
                        border: Border.all(color: colors.muted),
                      ),
                    ),
                  ),
                  Positioned(
                    left: origin.dx - 9,
                    top: origin.dy - 11,
                    child: Text(
                      '0',
                      style: TextStyle(fontSize: 10, color: colors.ink),
                    ),
                  ),
                  if (widget.bores[widget.selected] case final h?)
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _FittingDimensions(
                          h,
                          widget.bores.nonNulls,
                          screen,
                          context.colors,
                          DefaultTextStyle.of(context).style,
                        ),
                      ),
                    ),
                  for (final (i, h) in widget.bores.indexed)
                    if (h != null)
                      Positioned.fromRect(
                        rect: Rect.fromCircle(
                          center: screen(Offset(h.x, h.y)),
                          radius: math.max(5, h.diameter * scale / 2),
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: h.surface == MountSurface.face
                                ? BoxShape.circle
                                : BoxShape.rectangle,
                            color: i == widget.selected
                                ? EditorPalette.highlight
                                : colors.panel,
                            border: Border.all(color: colors.ink),
                          ),
                          child: Center(
                            child: FittedBox(
                              child: Text(
                                '${i + 1}',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: i == widget.selected
                                      ? EditorPalette.onHighlight
                                      : colors.ink,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _FittingDimensions extends CustomPainter {
  _FittingDimensions(
    this.selected,
    this.holes,
    this.screen,
    this.colors,
    this.textStyle,
  );
  final TextStyle textStyle;
  final FittingBore selected;
  final Iterable<FittingBore> holes;
  final Offset Function(Offset) screen;
  final EditorPalette colors;
  @override
  void paint(Canvas canvas, Size size) {
    final a = screen(Offset(selected.x, selected.y));
    final pen = Paint()
      ..color = colors.muted
      ..strokeWidth = 1;
    for (final horizontal in [true, false]) {
      final candidates = holes.where(
        (h) =>
            h != selected &&
            h.surface == selected.surface &&
            (horizontal ? (h.y - selected.y).abs() : (h.x - selected.x).abs()) <
                .001,
      );
      double delta(FittingBore h) =>
          horizontal ? (h.x - selected.x).abs() : (h.y - selected.y).abs();
      if (candidates.isEmpty) continue;
      final other = candidates.reduce((p, q) => delta(p) <= delta(q) ? p : q);
      final b = screen(Offset(other.x, other.y));
      if ((b - a).distance < 23) continue;
      final normal = horizontal ? const Offset(0, 1) : const Offset(1, 0);
      final from = a - normal * 11, to = b - normal * 11;
      canvas.drawLine(from, to, pen);
      for (final at in [from, to]) {
        canvas.drawLine(at - normal * 2, at + normal * 2, pen);
      }
      final label = TextPainter(
        text: TextSpan(
          text: mm(delta(other)),
          style: textStyle.copyWith(fontSize: 10, color: colors.ink),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final center = (from + to) / 2;
      final box = Rect.fromCenter(
        center: center,
        width: label.width + 4,
        height: label.height,
      );
      canvas.drawRect(box, Paint()..color = colors.field);
      label.paint(canvas, box.topLeft + const Offset(2, 0));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_FittingDimensions oldDelegate) => true;
}
