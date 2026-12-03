part of 'edge_banding_dialog.dart';

bool canBandSelection(List<Beam> parts) =>
    parts.length > 1 && parts.any((p) => p.supportsEdgeBanding);

Future<void> showGroupEdgeBanding(
  BuildContext context,
  Editor editor, {
  int? referenceId,
}) async {
  final parts = editor.selected;
  final ids = {...editor.selection};
  final project = editor.project;
  final bands = await editGroupEdgeBanding(
    context,
    parts,
    editor.displayUnit,
    referenceId: referenceId,
  );
  if (!context.mounted ||
      bands == null ||
      !identical(project, editor.project) ||
      !setEquals(editor.selection, ids)) {
    return;
  }
  editor.commit(
    project.edit(bands.keys.toSet(), (b) => b.copy(banding: bands[b.id]!)),
  );
}

Future<Map<int, EdgeBanding>?> editGroupEdgeBanding(
  BuildContext context,
  List<Beam> parts,
  LengthUnit unit, {
  int? referenceId,
}) async {
  if (!canBandSelection(parts)) return null;
  return showDeskDialog<Map<int, EdgeBanding>>(
    context: context,
    builder: (_) => _GroupBandingDialog(parts, unit, referenceId),
  );
}

class _GroupBandingDialog extends StatefulWidget {
  const _GroupBandingDialog(this.parts, this.unit, this.referenceId);
  final List<Beam> parts;
  final LengthUnit unit;
  final int? referenceId;

  @override
  State<_GroupBandingDialog> createState() => _GroupBandingDialogState();
}

class _GroupBandingDialogState extends State<_GroupBandingDialog> {
  late final panels = widget.parts.where((p) => p.supportsEdgeBanding).toList();
  late final model = Project('', widget.parts);
  late Beam reference =
      panels.where((p) => p.id == widget.referenceId).firstOrNull ??
      panels.first;
  PanelEdge? referenceEdge;
  final excluded = <int>{};
  final camera = Camera();
  final duplicateNames = <String>{};

  @override
  void initState() {
    super.initState();
    final names = <String>{};
    for (final part in widget.parts) {
      if (!names.add(part.name)) duplicateNames.add(part.name);
    }
  }

  void pick(Beam part, PanelEdge edge, {bool faceEdge = false}) {
    setState(() {
      reference = part;
      referenceEdge = edge;
      if (faceEdge) {
        // Look slightly across the chosen edge so a rear or underside pick
        // is visible in the preview too.
        final normal = part.faceNormal(edge.faceIndex);
        final tangent = edge.alongWidth ? part.across : part.along;
        final eye = (normal + tangent * .32 + part.up * .28).normalized();
        camera.yaw = math.atan2(eye.x, -eye.y);
        camera.pitch = math.asin(eye.z.clamp(-1.0, 1.0));
      }
    });
  }

  String partLabel(Beam part) => duplicateNames.contains(part.name)
      ? '${part.name} · №${part.id}'
      : part.name;

  void selectReference(Beam part) {
    if (part.id == reference.id) return;
    setState(() {
      reference = part;
      referenceEdge = null;
    });
  }

  void pickOnModel(Scene scene, Offset at) {
    final face = scene.hit(at);
    if (face == null || !face.beam.supportsEdgeBanding) return;
    final part = face.beam;
    if (face.face < 4 && face.isOuterFace) {
      pick(part, PanelEdge.values.firstWhere((e) => e.faceIndex == face.face));
      return;
    }
    // Also accept the perimeter of the broad face on thin or distant shelves.
    if (face.face >= 4 && face.isOuterFace) {
      PanelEdge? nearest;
      var distance = 8.0 * 8.0;
      for (final edge in PanelEdge.values) {
        final corners = faceCorners[edge.faceIndex].where(
          faceCorners[face.face].contains,
        );
        final d = segmentDistanceSquared(
          at,
          camera.project(part.corner(corners.first), scene.size),
          camera.project(part.corner(corners.last), scene.size),
        );
        if (d < distance) {
          distance = d;
          nearest = edge;
        }
      }
      if (nearest != null) {
        pick(
          part,
          nearest,
          faceEdge: part.faceNormal(nearest.faceIndex).dot(camera.eye) <= 0,
        );
        return;
      }
    }
    selectReference(part);
  }

  Widget preview(Map<int, PanelEdge> targets) => SizedBox(
    height: 210,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.paper,
        border: Border.all(color: context.colors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: LayoutBuilder(
        builder: (_, box) {
          final size = box.biggest;
          camera.fit(model, size);
          camera.scale *= 1.22;
          final scene = Scene(model, camera, size);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (event) =>
                setState(() => camera.orbit(event.delta, camera.target)),
            onTapUp: (event) => pickOnModel(scene, event.localPosition),
            child: CustomPaint(
              key: const ValueKey('group-band-preview'),
              painter: DrawingPainter(
                scene: scene,
                selection: const {},
                dimensions: false,
                colors: context.colors,
                referenceId: referenceEdge == null ? reference.id : null,
                bandingPreview: targets,
              ),
            ),
          );
        },
      ),
    ),
  );

  Widget partRow(Beam part, PanelEdge? edge) {
    final s = context.strings;
    final already = edge != null && part.banding.edges.contains(edge);
    final enabled = edge != null && !already;
    final detail = switch (edge) {
      _ when !part.supportsEdgeBanding => s.bandingPanelsOnly,
      null => s.noMatchingEdge,
      _ when already => s.edgeAlreadyBanded,
      _ => part.bandingEdgeLabel(edge),
    };
    void toggle() => setState(() {
      if (!excluded.remove(part.id)) excluded.add(part.id);
    });
    return MergeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? toggle : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 26),
          child: Row(
            spacing: controlGap,
            children: [
              Checkbox.adaptive(
                key: ValueKey('band-include-${part.id}'),
                value: enabled && !excluded.contains(part.id),
                activeColor: EditorPalette.highlight,
                checkColor: EditorPalette.onHighlight,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: enabled ? (_) => toggle() : null,
              ),
              Expanded(
                child: Text(
                  '${partLabel(part)} · $detail',
                  style: TextStyle(
                    color: enabled ? context.colors.ink : context.colors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final direction = referenceEdge == null
        ? null
        : reference.bandingDirection(referenceEdge!);
    final matches = <int, PanelEdge>{
      if (direction != null)
        for (final part in panels) part.id: ?part.bandingEdgeFacing(direction),
    };
    final targets = <int, PanelEdge>{
      for (final part in panels)
        if (matches[part.id] case final edge?)
          if (!part.banding.edges.contains(edge) && !excluded.contains(part.id))
            part.id: edge,
    };
    final length = targets.entries.fold<double>(
      0,
      (sum, e) => sum + e.value.length(model.byId[e.key]!.size),
    );
    final diagram = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: controlGap,
      children: [
        MenuChoice<int>(
          expanded: true,
          title: s.referencePart,
          label: partLabel(reference),
          selected: reference.id,
          items: [for (final p in panels) (p.id, partLabel(p))],
          change: (id) => selectReference(model.byId[id]!),
        ),
        _EdgeDiagram(
          part: reference,
          edges: {?referenceEdge},
          rgb: EditorPalette.highlight.toARGB32() & 0xffffff,
          toggle: (edge) => pick(reference, edge, faceEdge: true),
        ),
      ],
    );
    return DeskDialog(
      maxWidth: 740,
      title: Text(s.groupBanding),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(s.pickBandingEdge),
          LayoutBuilder(
            builder: (_, box) => box.maxWidth >= 540
                ? Row(
                    spacing: 12,
                    children: [
                      Expanded(child: preview(targets)),
                      Expanded(child: diagram),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [diagram, preview(targets)],
                  ),
          ),
          if (referenceEdge != null) ...[
            sectionTitle(
              s.groupBandingSummary(
                targets.length,
                widget.unit.format(length),
                widget.unit.symbol,
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: ListView.builder(
                primary: false,
                shrinkWrap: true,
                itemCount: widget.parts.length,
                itemBuilder: (_, i) {
                  final part = widget.parts[i];
                  return partRow(part, matches[part.id]);
                },
              ),
            ),
            Text(
              s.groupBandingTape(widget.unit.format(1), widget.unit.symbol),
              style: TextStyle(fontSize: 12, color: context.colors.muted),
            ),
          ],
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
          onPressed: targets.isEmpty
              ? null
              : () => Navigator.pop(context, {
                  for (final entry in targets.entries)
                    entry.key: model.byId[entry.key]!.withBandedEdge(
                      entry.value,
                    ),
                }),
          child: Text(s.apply),
        ),
      ],
    );
  }
}
