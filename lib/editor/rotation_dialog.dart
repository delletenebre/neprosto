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
            PartOrientationFields(
              preview,
              onInclination: (v) => editor.previewOrientation(inclination: v),
              onPlanAngle: (v) => editor.previewOrientation(planAngle: v),
              onSubmitted: editor.applyRotation,
            ),
            DeskSegments(
              editor.localRotation,
              {false: s.projectAxes, true: s.partAxes},
              (local) {
                if (local == editor.localRotation) return;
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
