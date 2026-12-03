import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'controls.dart';
import 'controller.dart';
import 'step.dart';
import 'desktop.dart';
import 'model.dart';
import 'palette.dart';
import 'stock_axis.dart';

Future<void> showRabbets(BuildContext context, Editor editor, Beam part) async {
  final result = await showDeskDialog<Beam>(
    context: context,
    builder: (_) => _RabbetDialog(part, editor.lengthInput),
  );
  if (result != null &&
      context.mounted &&
      identical(editor.project.byId[part.id], part) &&
      !mapEquals(part.rabbets, result.rabbets)) {
    editor.commit(editor.project.edit({part.id}, (_) => result));
  }
}

class _RabbetDialog extends StatefulWidget {
  const _RabbetDialog(this.part, this.input);
  final Beam part;
  final LengthInput input;
  @override
  State<_RabbetDialog> createState() => _RabbetDialogState();
}

class _RabbetDialogState extends State<_RabbetDialog> {
  late var edge = widget.part.rabbets.keys.firstOrNull ?? RabbetEdge.topLeft;
  late final fields = {
    for (final e in RabbetEdge.values)
      e: (
        width: LengthEditingController(
          widget.input,
          widget.part.rabbets[e]?.width,
        ),
        depth: LengthEditingController(
          widget.input,
          widget.part.rabbets[e]?.depth,
        ),
      ),
  };

  @override
  void dispose() {
    for (final f in fields.values) {
      f.width.dispose();
      f.depth.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings, unit = widget.input.unit, part = widget.part;
    final cuts = <RabbetEdge, Rabbet>{};
    final errors = <LengthEditingController, String>{};
    final invalidEdges = <RabbetEdge>{};
    bool emptyOrZero(LengthEditingController input) =>
        input.text.trim().isEmpty || input.millimeters == 0;

    double? measure(LengthEditingController field, double section) {
      final value = field.millimeters;
      if (value == null || !value.isFinite || value <= 0) {
        errors[field] = s.rabbetPositiveSize;
        return null;
      }
      if (value + minimumRabbetWeb > section) {
        errors[field] = s.rabbetSizeLimit(
          '${unit.format(section)} ${unit.symbol}',
        );
        return null;
      }
      return value;
    }

    for (final e in fields.entries) {
      final (width: w, depth: d) = e.value;
      if (emptyOrZero(w) && emptyOrZero(d)) continue;
      final width = measure(w, part.size.y), depth = measure(d, part.size.z);
      if (width != null && depth != null) {
        cuts[e.key] = (width: width, depth: depth);
      } else {
        invalidEdges.add(e.key);
      }
    }
    final draft = part.copy(rabbets: cuts);
    final geometryFits = draft.cutsFit;
    if (!geometryFits) {
      for (final edge in cuts.keys) {
        final f = fields[edge]!;
        for (final (dim, field) in [(1, f.width), (2, f.depth)]) {
          if (draft.requiredRabbetSection(edge, dim) > part.size[dim]) {
            invalidEdges.add(edge);
            errors[field] = s.rabbetOverlappingSize;
          }
        }
      }
    }
    final valid = errors.isEmpty && geometryFits;
    final current = fields[edge]!;

    Widget field(String label, LengthEditingController input, StockAxis axis) =>
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: context.colors.diagramColor(axis.color),
                ),
              ),
              const SizedBox(height: 4),
              Semantics(
                label: label,
                child: DraftLengthField(
                  input,
                  () => setState(() {}),
                  error: errors[input],
                  key: ObjectKey(input),
                ),
              ),
            ],
          ),
        );

    return DeskDialog(
      title: Text(s.rabbetTitle),
      maxWidth: 440,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(
            '${part.name} · ${widget.input.format(part.size.y)} × ${widget.input.format(part.size.z)} ${unit.symbol}',
          ),
          Text(s.rabbetView, style: TextStyle(color: context.colors.muted)),
          _SectionPicker(
            part: geometryFits ? draft : part,
            measurement: geometryFits ? cuts[edge] : null,
            input: widget.input,
            selected: edge,
            invalidEdges: invalidEdges,
            onChanged: (value) => setState(() => edge = value),
          ),
          Row(
            spacing: 12,
            children: [
              field(s.width, current.width, StockAxis.width),
              field(s.rabbetDepth, current.depth, StockAxis.thickness),
            ],
          ),
        ],
      ),
      leadingActionRowWidth: 335,
      leadingAction: DeskButton(
        plain: true,
        onPressed: emptyOrZero(current.width) && emptyOrZero(current.depth)
            ? null
            : () => setState(() {
                current.width.setMillimeters(null);
                current.depth.setMillimeters(null);
              }),
        child: Text(s.rabbetRemove),
      ),
      actions: [
        DeskButton(
          plain: true,
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        DeskButton(
          primary: true,
          onPressed: valid ? () => Navigator.pop(context, draft) : null,
          child: Text(s.apply),
        ),
      ],
    );
  }
}

class _SectionPicker extends StatelessWidget {
  const _SectionPicker({
    required this.part,
    required this.measurement,
    required this.input,
    required this.selected,
    required this.invalidEdges,
    required this.onChanged,
  });

  final Beam part;
  final Rabbet? measurement;
  final LengthInput input;
  final RabbetEdge selected;
  final Set<RabbetEdge> invalidEdges;
  final ValueChanged<RabbetEdge> onChanged;

  Widget marker(RabbetEdge edge, EditorPalette colors) {
    final active = selected == edge;
    final fill = invalidEdges.contains(edge)
        ? colors.danger
        : active
        ? colors.accent
        : colors.field;
    return Tooltip(
      message: edge.label,
      excludeFromSemantics: true,
      child: Semantics(
        label: edge.label,
        selected: active,
        child: DeskControl(
          borderRadius: BorderRadius.circular(14),
          onPressed: () => onChanged(edge),
          child: Container(
            width: active ? 11 : 8,
            height: active ? 11 : 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: fill,
              border: Border.all(
                color: active ? colors.field : colors.muted,
                width: 1.5,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final scaler = MediaQuery.textScalerOf(context);
    final s = context.strings;
    String length(double value) =>
        '${input.format(value)} ${input.unit.symbol}';
    return LayoutBuilder(
      builder: (_, box) {
        final sideMargin = math.min(box.maxWidth / 3, scaler.scale(60) + 14);
        final verticalMargin = scaler.scale(16) + 15;
        final available = box.maxWidth - 2 * sideMargin;
        final target = math.min(28.0, available / 2);
        final scale = math.min(
          (available - target) / part.size.y,
          94 / part.size.z,
        );
        final section = Size(part.size.y * scale, part.size.z * scale);
        final pickSize = Size(
          math.max(section.width, target) + target,
          math.max(section.height, target) + target,
        );
        final size = Size(box.maxWidth, pickSize.height + 2 * verticalMargin);
        final center = size.center(Offset.zero);
        final pickBounds = Rect.fromCenter(
          center: center,
          width: pickSize.width,
          height: pickSize.height,
        );
        final rect = Rect.fromCenter(
          center: center,
          width: section.width,
          height: section.height,
        );
        final handles = pickBounds.deflate(target / 2);
        final cut = measurement;
        final width = cut == null ? null : length(cut.width);
        final depth = cut == null ? null : length(cut.depth);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: colors.paper,
            border: Border.all(color: colors.line),
            borderRadius: BorderRadius.circular(8),
          ),
          child: SizedBox.fromSize(
            size: size,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  child: Semantics(
                    label: width == null
                        ? null
                        : '${s.width} $width, ${s.rabbetDepth} $depth',
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _SectionDiagram(
                          part,
                          selected,
                          colors,
                          rect,
                          handles,
                          width: width,
                          depth: depth,
                          scaler: scaler,
                          labelStyle: DefaultTextStyle.of(context).style,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fromRect(
                  rect: pickBounds,
                  child: GestureDetector(
                    key: const ValueKey('rabbet-section'),
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTapUp: (tap) => onChanged(
                      RabbetEdge.values.firstWhere(
                        (e) =>
                            e.right ==
                                (tap.localPosition.dx >= pickSize.width / 2) &&
                            e.top ==
                                (tap.localPosition.dy < pickSize.height / 2),
                      ),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
                for (final edge in RabbetEdge.values)
                  Positioned.fromRect(
                    rect: Rect.fromCenter(
                      center: _corner(handles, edge),
                      width: target,
                      height: target,
                    ),
                    child: marker(edge, colors),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

Offset _corner(Rect rect, RabbetEdge edge) => Offset(
  edge.right ? rect.right : rect.left,
  edge.top ? rect.top : rect.bottom,
);

class _SectionDiagram extends CustomPainter {
  const _SectionDiagram(
    this.part,
    this.selected,
    this.colors,
    this.rect,
    this.handles, {
    required this.width,
    required this.depth,
    required this.scaler,
    required this.labelStyle,
  });
  final Beam part;
  final RabbetEdge selected;
  final EditorPalette colors;
  final Rect rect, handles;
  final String? width, depth;
  final TextScaler scaler;
  final TextStyle labelStyle;

  void _dimension(
    Canvas canvas,
    Size size,
    Offset from,
    Offset to,
    Offset shift,
    String value,
    StockAxis axis,
  ) {
    final start = from + shift, end = to + shift;
    final color = colors.diagramColor(axis.color);
    final pen = Paint()..color = color;
    final guide = Paint()..color = color.withValues(alpha: .55);
    canvas.drawLine(from, start, guide);
    canvas.drawLine(to, end, guide);
    canvas.drawLine(start, end, pen);
    for (final point in [start, end]) {
      canvas.drawLine(point.translate(-2, 2), point.translate(2, -2), pen);
    }
    final middle = (start + end) / 2;
    final horizontal = shift.dx == 0;
    final room = horizontal
        ? size.width - 8
        : shift.dx > 0
        ? size.width - middle.dx - 9
        : middle.dx - 9;
    if (room <= 0) return;
    final label = TextPainter(
      text: TextSpan(
        text: value,
        style: labelStyle.copyWith(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: room);
    final x = horizontal
        ? (middle.dx - label.width / 2).clamp(4.0, size.width - label.width - 4)
        : shift.dx > 0
        ? middle.dx + 5
        : middle.dx - label.width - 5;
    final y = horizontal
        ? (shift.dy < 0 ? middle.dy - label.height - 3 : middle.dy + 3)
        : middle.dy - label.height / 2;
    label.paint(canvas, Offset(x, y));
    label.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(double y, double z) =>
        Offset(rect.left + y * rect.width, rect.bottom - z * rect.height);
    final shape = Path()
      ..addPolygon([for (final p in part.sectionOutline) at(p.y, p.z)], true);
    canvas.drawRect(rect, Paint()..color = colors.chrome);
    canvas.drawPath(
      shape,
      Paint()..color = colors.diagramColor(const Color(0xffdfbd91)),
    );
    canvas.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = colors.ink,
    );
    final corner = _corner(rect, selected);
    if (part.rabbets[selected] case final cut?) {
      final scale = rect.width / part.size.y;
      final inset =
          corner +
          Offset(
            (selected.right ? -1 : 1) * cut.width * scale,
            (selected.top ? 1 : -1) * cut.depth * scale,
          );
      canvas.drawRect(
        Rect.fromPoints(corner, inset),
        Paint()..color = colors.accent.withValues(alpha: .20),
      );
      canvas.drawPath(
        Path()
          ..moveTo(corner.dx, inset.dy)
          ..lineTo(inset.dx, inset.dy)
          ..lineTo(inset.dx, corner.dy),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = colors.accent,
      );
      if (width case final label?) {
        final y = selected.top ? handles.top - 16 : handles.bottom + 16;
        _dimension(
          canvas,
          size,
          corner,
          Offset(inset.dx, corner.dy),
          Offset(0, y - corner.dy),
          label,
          StockAxis.width,
        );
      }
      if (depth case final label?) {
        final x = selected.right ? handles.right + 16 : handles.left - 16;
        _dimension(
          canvas,
          size,
          corner,
          Offset(corner.dx, inset.dy),
          Offset(x - corner.dx, 0),
          label,
          StockAxis.thickness,
        );
      }
    }
    if (rect != handles) {
      final guide = Paint()..color = colors.muted;
      for (final edge in RabbetEdge.values) {
        canvas.drawLine(_corner(rect, edge), _corner(handles, edge), guide);
      }
    }
  }

  @override
  bool shouldRepaint(_SectionDiagram old) =>
      old.part != part ||
      old.selected != selected ||
      old.colors != colors ||
      old.rect != rect ||
      old.handles != handles ||
      old.width != width ||
      old.depth != depth ||
      old.scaler != scaler ||
      old.labelStyle != labelStyle;
}
