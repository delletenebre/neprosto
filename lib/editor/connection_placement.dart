part of 'viewport.dart';

ConnectionClick get _connectionClick {
  final keys = HardwareKeyboard.instance;
  return keys.isAltPressed
      ? ConnectionClick.alt
      : keys.isShiftPressed
      ? ConnectionClick.shift
      : ConnectionClick.plain;
}

bool get _freeConnection =>
    HardwareKeyboard.instance.isMetaPressed ||
    HardwareKeyboard.instance.isControlPressed;

class _ConnectionPlacement {
  _ConnectionPlacement(
    this.scene,
    this.contact,
    this.editor,
    this.pointer, {
    this.inspected,
  });
  final InstalledConnection? inspected;
  final Scene scene;
  final PartContact contact;
  final Editor editor;
  final Offset? pointer;
  late final fitting =
      inspected?.choice(editor.project, editor.fittingLibrary) ??
      editor.connectionFittings[_connectionClick]!;
  late final twoAxes = contact.usesBothAxes(fitting);
  late final center = contact.rowCenter(fitting, editor.connectionBack);
  late final limits = contact.limits(center, contact.along);
  late final start = center + contact.along * (limits?.$1 ?? 0);
  late final end = center + contact.along * (limits?.$2 ?? 0);
  late final double pitch = editor.connectionRuler.pitch;
  late final Vector3? rowAxis = _rowAxis();
  Vector3? _rowAxis() {
    if (!twoAxes || !editor.snapConnectionCenters || _freeConnection) {
      return null;
    }
    final u = limits, v = contact.limits(center, contact.across);
    if (u == null || v == null) return null;
    final w = u.$2 - u.$1, h = v.$2 - v.$1;
    if (w >= 2 * h) return contact.along;
    if (h >= 2 * w) return contact.across;
    return null;
  }

  Vector3 get rowOrigin {
    final last = editor.connectionRowOrigin;
    return (last != null &&
                contact.marks.any((m) => m.distanceToSquared(last) < 1e-8)
            ? last
            : contact.marks.lastOrNull) ??
        center;
  }

  late final Vector3 base =
      editor.connectionDatum ??
      contact.defaultBase(fitting, editor.connectionBack);
  Offset screen(Vector3 point) => scene.camera.project(point, scene.size);

  /// Project the mouse onto an edge centreline in screen space, correcting
  /// the interpolation for perspective. A broad face uses both coordinates.
  Vector3? pick(Offset? at, {bool choosingDatum = false}) {
    if (at == null || limits == null) return null;
    final axis = choosingDatum ? null : rowAxis;
    if (twoAxes &&
        axis == null &&
        contact.normal.dot(scene.camera.towardEye(center)).abs() > .015) {
      final plane = WorkPlane('', center, contact.along, contact.across);
      final p = scene.camera.onPlane(at, scene.size, plane);
      return p != null && contact.contains(p) ? p : null;
    }
    final rowLimits = axis == null ? null : contact.limits(rowOrigin, axis);
    final from = rowLimits == null ? start : rowOrigin + axis! * rowLimits.$1;
    final to = rowLimits == null ? end : rowOrigin + axis! * rowLimits.$2;
    final a = screen(from), b = screen(to), line = b - a;
    if (line.distanceSquared < 4) return null;
    final delta = at - a;
    final t = ((delta.dx * line.dx + delta.dy * line.dy) / line.distanceSquared)
        .clamp(0.0, 1.0);
    final polygon = Path()
      ..addPolygon(contact.overlap.map(screen).toList(), true);
    if ((at - (a + line * t)).distance > 14 && !polygon.contains(at)) {
      return null;
    }
    if (choosingDatum) {
      if ((at - a).distance <= 8) return from;
      if ((at - b).distance <= 8) return to;
    }
    final f0 = scene.camera.projectionFactor(from),
        f1 = scene.camera.projectionFactor(to);
    return from + (to - from) * (t * f1 / ((1 - t) * f0 + t * f1));
  }

  final centeredAxes = <Vector3>[];
  Vector3? _target() {
    final p = pick(pointer);
    if (p == null || _freeConnection) return p;
    final custom = editor.connectionDatum != null;
    double snap(Vector3 axis) {
      if (rowAxis != null && axis != rowAxis) return 0;
      final d = (p - base).dot(axis);
      final toCenter = (center - p).dot(axis);
      final first = editor.connectionRuler.first;
      // On angled overlaps either axis can extend below the default datum.
      final n = math.max(0, ((d.abs() - first) / pitch).round());
      final stepOffset = custom
          ? (d / pitch).round() * pitch - d
          : (d < 0 ? -1 : 1) * (first + n * pitch) - d;
      if (editor.snapConnectionCenters) {
        final near = (screen(p + axis * toCenter) - screen(p)).distance <= 10;
        final bounds = contact.limits(p, axis);
        final halfWidth = fitting is ConnectionFitting
            ? contact.diameterFor(fitting as ConnectionFitting) / 2
            : 0.0;
        // A narrow rail can be entirely before the first ruler mark.
        final noMark =
            !custom &&
            bounds != null &&
            d + bounds.$2 < first + halfWidth &&
            d + bounds.$1 > -first - halfWidth;
        if (near || noMark) {
          centeredAxes.add(axis);
          return toCenter;
        }
      }
      return stepOffset;
    }

    final result = p + contact.along * snap(contact.along);
    if (twoAxes) result.add(contact.across * snap(contact.across));
    return result;
  }

  late final point = _target();
  late final drilling = point == null
      ? null
      : contact.bore(fitting, point!, back: editor.connectionBack);
  double distance(Vector3 a, Vector3 b) =>
      twoAxes ? a.distanceTo(b) : (a - b).dot(contact.along).abs();
  Vector3? nearestTo(Vector3 p, {required bool installed}) {
    final marks = contact.marks.where(
      (m) => !installed || m.distanceToSquared(p) > 1e-8,
    );
    return marks.isEmpty
        ? null
        : marks.reduce((a, b) => distance(p, a) <= distance(p, b) ? a : b);
  }

  List<String> measurements(Vector3 at, {bool installed = false}) {
    final unit = editor.displayUnit;
    String measure(double n) => '${unit.format(n, digits: 2)} ${unit.symbol}';
    final edges = [
      for (final axis in [contact.along, if (twoAxes) contact.across])
        if (contact.limits(at, axis) case final bounds?) ...[
          measure(bounds.$1.abs()),
          measure(bounds.$2.abs()),
        ],
    ];
    final distances = contact.marks
        .where((p) => !installed || p.distanceToSquared(at) > 1e-8)
        .map((p) => distance(p, at));
    return [
      '${editorStrings.connectionEdges} · ${edges.join(' / ')}',
      '${editorStrings.baseDistance} · ${measure(distance(at, base))}',
      '${editorStrings.connectionNearest} · ${distances.isEmpty ? '—' : measure(distances.reduce(math.min))}',
    ];
  }
}

class _ConnectionScalePainter extends CustomPainter {
  const _ConnectionScalePainter(this.view, this.colors);
  final _ConnectionPlacement view;
  final EditorPalette colors;

  @override
  void paint(Canvas canvas, Size size) {
    final contact = view.contact;
    final outline = Path()
      ..addPolygon(contact.overlap.map(view.screen).toList(), true);
    canvas.drawPath(
      outline,
      Paint()..color = colors.accent.withValues(alpha: .05),
    );
    final pen = Paint()
      ..color = colors.accent.withValues(alpha: .65)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    canvas.drawPath(outline, pen);
    final start = view.screen(view.start), end = view.screen(view.end);
    if (!view.twoAxes) {
      canvas.drawLine(start, end, pen);
      final axis = end - start;
      if (axis.distance > 2) {
        final normal = Offset(-axis.dy, axis.dx) / axis.distance;
        final origin =
            (view.base - view.start).dot(contact.along) +
            (view.editor.connectionDatum == null
                ? view.editor.connectionRuler.first
                : 0);
        final length = view.start.distanceTo(view.end);
        final stride = math.max(
          1,
          (8 * length / (axis.distance * view.pitch)).ceil(),
        );
        final step =
            view.pitch * math.max(stride, (length / view.pitch / 2000).ceil());
        final first = view.editor.connectionDatum == null
            ? origin
            : origin + (-origin / step).ceil() * step;
        for (var d = first; d <= length; d += step) {
          final at = view.screen(view.start + contact.along * d);
          canvas.drawLine(at - normal * 3, at + normal * 3, pen);
        }
      }
    }
    final p = view.point;
    if (view.rowAxis case final axis?) {
      final range = contact.limits(view.rowOrigin, axis);
      if (range != null) {
        canvas.drawLine(
          view.screen(view.rowOrigin + axis * range.$1),
          view.screen(view.rowOrigin + axis * range.$2),
          Paint()
            ..color = colors.accent
            ..strokeWidth = 1.4,
        );
      }
    }
    if (view.editor.snapConnectionCenters && !_freeConnection) {
      for (final axis in [contact.along, if (view.twoAxes) contact.across]) {
        final other = axis == contact.along ? contact.across : contact.along;
        final interval = contact.limits(view.center, other);
        if (interval == null) continue;
        final snapped = view.centeredAxes.contains(axis);
        final guide = Paint()
          ..color = colors.accent.withValues(alpha: snapped ? .95 : .35)
          ..strokeWidth = snapped ? 1.75 : 1;
        canvas.drawLine(
          view.screen(view.center + other * interval.$1),
          view.screen(view.center + other * interval.$2),
          guide,
        );
      }
      canvas.drawCircle(view.screen(view.center), 3, pen);
    }
    final base = view.screen(view.base);
    canvas.drawRect(
      Rect.fromCenter(center: base, width: 8, height: 8),
      Paint()..color = colors.field,
    );
    canvas.drawRect(Rect.fromCenter(center: base, width: 8, height: 8), pen);
    if (p == null || view.editor.selectedFitting != null) return;
    final at = view.screen(p);
    final drilling = view.drilling!;
    pen
      ..color = drilling.issue == null ? colors.accent : colors.danger
      ..strokeWidth = 2;
    for (final part in [contact.part, contact.mate]) {
      final layout = drilling.layouts[part.id]!;
      Offset project(Vector3 local) => view.screen(
        part.origin +
            part.along * local.x +
            part.across * local.y +
            part.up * local.z,
      );
      for (final drill in [
        for (final h in layout.faces) ...h.drills(part.size),
        for (final h in layout.edges) ...h.drills(part.size),
      ]) {
        canvas.drawLine(project(drill.entry), project(drill.stop), pen);
      }
    }
    canvas.drawCircle(at, 7, pen);
    canvas.drawLine(at - const Offset(10, 0), at + const Offset(10, 0), pen);
    canvas.drawLine(at - const Offset(0, 10), at + const Offset(0, 10), pen);
  }

  @override
  bool shouldRepaint(_ConnectionScalePainter oldDelegate) => true;
}

class _ConnectionDimensionPainter extends CustomPainter {
  const _ConnectionDimensionPainter(this.view, this.colors, this.textStyle);
  final _ConnectionPlacement view;
  final EditorPalette colors;
  final TextStyle textStyle;
  @override
  void paint(Canvas canvas, Size size) {
    final p = view.point, contact = view.contact;
    final pen = Paint()
      ..color = colors.accent
      ..strokeWidth = 1;
    final selected = view.editor.selectedFitting;
    final measured = selected?.position ?? p;
    final occupied = <Rect>[];
    void dimension(Vector3 p, Vector3 near) {
      final previous = view.screen(near);
      final at = view.screen(p);
      final span = at - previous;
      if (span.distance >= 1) {
        var normal = Offset(-span.dy, span.dx) / span.distance;
        if (normal.dx < 0 || normal.dx == 0 && normal.dy > 0) normal = -normal;
        final offset = normal * 14;
        canvas.drawLine(at + offset, previous + offset, pen);
        for (final end in [at, previous]) {
          canvas.drawLine(end + normal * 5, end + normal * 18, pen);
        }
        final unit = view.editor.displayUnit;
        final label = TextPainter(
          text: TextSpan(
            text:
                '${unit.format(p.distanceTo(near), digits: 2)} ${unit.symbol}',
            style: textStyle.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.ink,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: size.width);
        final extent = Offset(label.width + 10, label.height + 4);
        final target =
            (at + previous) * .5 +
            normal *
                (18 +
                    .5 *
                        (normal.dx.abs() * extent.dx +
                            normal.dy.abs() * extent.dy));
        var origin = Offset(
          (target.dx - extent.dx / 2)
              .clamp(0, math.max(0.0, size.width - extent.dx))
              .toDouble(),
          (target.dy - extent.dy / 2)
              .clamp(0, math.max(0.0, size.height - extent.dy))
              .toDouble(),
        );
        for (final used in occupied) {
          if (used.overlaps(origin & Size(extent.dx, extent.dy))) {
            origin = Offset(
              origin.dx,
              (used.bottom + 3)
                  .clamp(0, math.max(0.0, size.height - extent.dy))
                  .toDouble(),
            );
          }
        }
        occupied.add(origin & Size(extent.dx, extent.dy));
        final rect = RRect.fromRectAndRadius(
          origin & Size(extent.dx, extent.dy),
          const Radius.circular(4),
        );
        canvas.drawRRect(
          rect,
          Paint()..color = colors.field.withValues(alpha: .96),
        );
        label.paint(canvas, origin + const Offset(5, 2));
        label.dispose();
      }
    }

    if (measured != null) {
      switch (view.editor.connectionMeasure) {
        case ConnectionMeasure.nearest:
          final neighbor = view.nearestTo(
            measured,
            installed: selected != null,
          );
          if (neighbor != null) dimension(measured, neighbor);
        case ConnectionMeasure.datum:
          dimension(measured, view.base);
        case ConnectionMeasure.edges:
          for (final axis in [
            contact.along,
            if (view.twoAxes) contact.across,
          ]) {
            final span = contact.limits(measured, axis);
            if (span == null) continue;
            dimension(measured, measured + axis * span.$1);
            dimension(measured, measured + axis * span.$2);
          }
      }
    }
  }

  @override
  bool shouldRepaint(_ConnectionDimensionPainter oldDelegate) => true;
}

class _ConnectionReadout extends StatelessWidget {
  const _ConnectionReadout(this.view);
  final _ConnectionPlacement view;
  @override
  Widget build(BuildContext context) {
    final p = view.point;
    return Semantics(
      label: p == null ? null : view.measurements(p).join('. '),
      child: DecoratedBox(
        key: const ValueKey('connection-readout'),
        decoration: BoxDecoration(
          color: context.colors.field,
          border: Border.all(color: context.colors.line),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_connectionClick.label} · ${view.fitting.label}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (p != null) ...[
                if (view.centeredAxes.isNotEmpty)
                  Text(
                    view.centeredAxes.length == (view.twoAxes ? 2 : 1)
                        ? context.strings.jointCenter
                        : context.strings.jointCenterline,
                    style: TextStyle(color: context.colors.accent),
                  ),

                if (view.drilling?.issue case final issue?)
                  Text(issue, style: TextStyle(color: context.colors.danger)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectedConnectionActions extends StatelessWidget {
  const _SelectedConnectionActions(this.editor, this.fitting, this.view);
  final Editor editor;
  final InstalledConnection fitting;
  final _ConnectionPlacement? view;
  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return DecoratedBox(
      key: const ValueKey('selected-connection'),
      decoration: BoxDecoration(
        color: context.colors.field,
        border: Border.all(color: context.colors.line),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 5,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  fitting.label,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                DeskButton(
                  onPressed: () => editInstalledConnection(context, editor),
                  child: Text(s.editConnection),
                ),
                DeskButton(
                  plain: true,
                  onPressed: () {
                    if (editor.selectedContact != null) {
                      editor.connectionRowOrigin = fitting.position;
                      editor.selectedFitting = null;
                      editor.refresh();
                    } else {
                      showPanelHoles(
                        context,
                        editor,
                        editor.project.byId[fitting.refs.keys.first]!,
                        spatial: true,
                      );
                    }
                  },
                  child: Text(s.addConnectionHere),
                ),
                DeskButton(
                  plain: true,
                  onPressed: editor.deleteFitting,
                  child: Text(
                    s.delete,
                    style: TextStyle(color: context.colors.danger),
                  ),
                ),
              ],
            ),
            if (view != null) ConnectionMeasureControl(editor),
          ],
        ),
      ),
    );
  }
}

class _ConnectionModeBar extends StatelessWidget {
  const _ConnectionModeBar(this.editor, this.inspectorVisible);
  final Editor editor;
  final bool inspectorVisible;
  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final title = editor.selectedFitting != null
        ? s.editConnectionTitle
        : editor.placingConnections
        ? s.placingHardware
        : s.selectJoint;
    return DecoratedBox(
      key: const ValueKey('connection-mode'),
      decoration: BoxDecoration(
        color: EditorPalette.highlight,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            const Icon(Icons.link, size: 16, color: EditorPalette.onHighlight),
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: EditorPalette.onHighlight,
              ),
            ),
            if (!inspectorVisible)
              DeskIcon(
                Icons.tune,
                s.settings,
                () => showDeskDialog<void>(
                  context: context,
                  builder: (ctx) => DeskDialog(
                    title: Text(s.connectionsTool),
                    maxWidth: 340,
                    content: SizedBox(
                      height: math.min(
                        460,
                        MediaQuery.sizeOf(ctx).height * .65,
                      ),
                      child: ListenableBuilder(
                        listenable: editor,
                        builder: (_, _) => ConnectionInspector(editor),
                      ),
                    ),
                    actions: [
                      DeskButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(s.done),
                      ),
                    ],
                  ),
                ),
              ),
            DeskButton(
              onPressed: () => editor.setTool(Tool.select),
              child: Text(s.done),
            ),
          ],
        ),
      ),
    );
  }
}
