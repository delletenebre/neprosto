import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'controller.dart';
import 'controls.dart';
import 'desktop.dart';
import 'grid_plane_icon.dart';
import 'model.dart';
import 'palette.dart';
import 'part_dialog_placement.dart';
import 'scene.dart';
import 'stock_axis.dart';

Vector3 _direction(Beam beam, StockAxis stockAxis) => switch (stockAxis) {
  StockAxis.length => beam.along,
  StockAxis.width => beam.across,
  StockAxis.thickness => beam.up,
};

class RotationDialog extends StatelessWidget {
  const RotationDialog(this.editor, {super.key});

  final Editor editor;

  // Anchor to the original geometry so the controls stay put during a turn.
  Rect _anchor(Size size) {
    final camera = editor.camera;
    final corners = [for (final part in editor.selected) ...part.corners];
    final dial = RotationDial.project(
      camera,
      size,
      Bounds3.points(corners).center,
      editor.rotationBasis[editor.rotationAxis],
    );
    final outline = Path()
      ..addPolygon([for (final p in corners) camera.project(p, size)], false)
      ..addPolygon(dial.ring, false);
    for (final arrow in dial.arrows) {
      outline.addRect(arrow.labelBounds);
    }
    return outline.getBounds();
  }

  Widget _orientation(BuildContext context, Beam preview, StockAxis axis) {
    final direction = _direction(preview, axis);
    final axes = [
      for (var i = 0; i < 3; i++)
        if (direction[i].abs() > .00001) 'XYZ'[i],
    ].join();
    return Expanded(
      child: MouseRegion(
        onEnter: (_) => editor.markSize(axis.index, true),
        onExit: (_) => editor.markSize(axis.index, false),
        child: Tooltip(
          message: '${axis.label} · $axes',
          child: Text(
            '${axis.letter} · $axes',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.colors.diagramColor(axis.color),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final part = editor.single;
    final preview = part == null ? null : editor.displayed.byId[part.id];
    void cancel() => editor.setTool(Tool.select);
    final dialog = DeskDialog(
      compact: true,
      title: Text(s.rotation),
      onClose: cancel,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: controlGap,
        children: [
          if (preview != null) ...[
            Row(
              children: [
                for (final axis in StockAxis.values)
                  _orientation(context, preview, axis),
              ],
            ),
            MenuChoice<bool>(
              expanded: true,
              selected: editor.localRotation,
              label: editor.localRotation ? s.partAxes : s.projectAxes,
              items: [(false, s.projectAxes), (true, s.partAxes)],
              change: (local) {
                editor.localRotation = local;
                editor.chooseRotationAxis(editor.rotationAxis);
              },
            ),
          ],
          if (editor.localRotation && part != null)
            DeskSegments(editor.rotationAxis, {
              0: s.length,
              1: s.width,
              2: s.thickness,
            }, editor.chooseRotationAxis)
          else
            RotationPlanePicker(editor.rotationAxis, editor.chooseRotationAxis),
          if (part != null && !editor.localRotation)
            _ProjectAngle(editor, part),
          Row(
            spacing: controlGap,
            children: [
              Text(
                s.rotationBy,
                style: TextStyle(fontSize: 12, color: context.colors.muted),
              ),
              Expanded(
                flex: 3,
                child: ValueBox(
                  editor.angle > 180 ? editor.angle - 360 : editor.angle,
                  editor.setAngle,
                  key: const Key('angle'),
                  angle: true,
                  exactAngle: true,
                  signed: true,
                  live: true,
                  autofocus: true,
                  onSubmitted: editor.applyRotation,
                ),
              ),
              for (final (delta, label) in const [(-90, '−90°'), (90, '+90°')])
                Expanded(
                  flex: 2,
                  child: DeskButton(
                    plain: true,
                    onPressed: () => editor.setAngle(editor.angle + delta),
                    child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
                  ),
                ),
            ],
          ),
        ],
      ),
      actions: [
        DeskButton(plain: true, onPressed: cancel, child: Text(s.cancel)),
        DeskButton(
          primary: true,
          onPressed: editor.canApplyRotation ? editor.applyRotation : null,
          child: Text(s.apply),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (_, box) =>
          PartDialogPlacement(_anchor(box.biggest), child: dialog),
    );
  }
}

class _ProjectAngle extends StatefulWidget {
  const _ProjectAngle(this.editor, this.part);

  final Editor editor;
  final Beam part;

  @override
  State<_ProjectAngle> createState() => _ProjectAngleState();
}

class _ProjectAngleState extends State<_ProjectAngle> {
  Editor get editor => widget.editor;
  StockAxis _reference = StockAxis.length;

  WorkPlane get _projectPlane => switch (editor.rotationAxis) {
    0 => WorkPlane.yz(),
    1 => WorkPlane.xz(),
    _ => WorkPlane.xy(),
  };

  // A line has the same orientation when read from either end.
  double _lineAngle(double degrees) {
    final angle = degrees % 180;
    return angle > 90 ? angle - 180 : angle;
  }

  double? _projectedAngle(Vector3 direction, WorkPlane plane) {
    final u = direction.dot(plane.u), v = direction.dot(plane.v);
    return u * u + v * v < 1e-12
        ? null
        : _lineAngle(math.atan2(v, u) * 180 / math.pi);
  }

  @override
  Widget build(BuildContext context) {
    final part = widget.part;
    final plane = _projectPlane;
    final angles = {
      for (final reference in StockAxis.values)
        reference: ?_projectedAngle(_direction(part, reference), plane),
    };
    final reference = angles.containsKey(_reference)
        ? _reference
        : angles.keys.first;
    final current = angles[reference]!;
    final sign = plane.normal.dot(editor.rotationBasis[editor.rotationAxis]);
    final zeroAxis = editor.rotationAxis == 0 ? 'Y' : 'X';
    final label = context.strings.rotationAngleToAxis(zeroAxis);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 12, color: context.colors.muted),
        ),
        Row(
          spacing: controlGap,
          children: [
            Expanded(
              child: MenuChoice<StockAxis>(
                label: reference.label,
                title: label,
                selected: reference,
                expanded: true,
                items: [for (final axis in angles.keys) (axis, axis.label)],
                change: (next) => setState(() => _reference = next),
              ),
            ),
            SizedBox(
              width: 100,
              child: Semantics(
                label: label,
                child: ValueBox(
                  _lineAngle(current + editor.angle * sign),
                  (value) =>
                      editor.setAngle(_lineAngle(value - current) * sign),
                  key: ValueKey((
                    'absolute-angle',
                    editor.rotationAxis,
                    reference,
                  )),
                  angle: true,
                  exactAngle: true,
                  signed: true,
                  live: true,
                  onSubmitted: editor.applyRotation,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
