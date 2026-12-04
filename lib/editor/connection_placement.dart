part of 'viewport.dart';

ConnectionClick get _connectionClick {
  final keys = HardwareKeyboard.instance;
  return keys.isAltPressed
      ? ConnectionClick.alt
      : keys.isShiftPressed && !_precisionConnection
      ? ConnectionClick.shift
      : ConnectionClick.plain;
}

bool get _precisionConnection =>
    HardwareKeyboard.instance.isMetaPressed ||
    HardwareKeyboard.instance.isControlPressed;

class _ConnectionPlacement {
  _ConnectionPlacement(
    this.scene,
    this.joint,
    this.editor,
    this.pointer, {
    this.inspected,
    this.moving = false,
  });
  final InstalledConnection? inspected;
  final bool moving;
  final Scene scene;
  final PartContact joint;
  final Editor editor;
  final Offset? pointer;
  final click = _connectionClick;
  final precise = _precisionConnection;
  final lockAngle =
      _precisionConnection && HardwareKeyboard.instance.isShiftPressed;
  late final fitting =
      inspected?.choice(editor.project, editor.fittingLibrary) ??
      editor.connectionFittings[click]!;
  late final pocket = fitting.kind != ConnectionKind.pocket
      ? null
      : inspected == null
      ? editor.pocketPlacementFace
      : (joint, inspected!.pocketEntryFace(editor.project));
  PartContact get contact => pocket?.$1 ?? joint;
  late final along = pocket == null
      ? contact.along
      : contact.pocketAxis(pocket!.$2);
  late final twoAxes = pocket == null && contact.usesBothAxes(fitting);
  late final center = moving && !twoAxes
      ? pocket == null
            ? contact.center +
                  contact.across *
                      (inspected!.position - contact.center).dot(contact.across)
            : inspected!.position
      : pocket == null
      ? contact.rowCenter(fitting, editor.connectionBack)
      : contact.pocketRow(pocket!.$2);
  late final limits = contact.limits(center, along);
  late final start = center + along * (limits?.$1 ?? 0);
  late final end = center + along * (limits?.$2 ?? 0);
  late final pocketLayout = pocket == null || limits == null
      ? null
      : editor.pocketSpacing.layout(
          limits!.$2 - limits!.$1,
          ConnectionFitting.pocket.diameter,
          editor.pocketCustomStep,
          unit: editor.displayUnit,
        );
  late final double pitch = editor.connectionRuler.pitch;
  late final Vector3? rowAxis = _rowAxis();
  Vector3? _rowAxis() {
    if (!twoAxes || !editor.snapConnectionCenters || precise) {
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
    if (moving) return inspected!.position;
    final last = editor.connectionRowOrigin;
    return (last != null &&
                contact.marks.any((m) => m.distanceToSquared(last) < 1e-8)
            ? last
            : contact.marks.lastOrNull) ??
        center;
  }

  late final Vector3 base = editor.connectionDatum ?? edgeBase;
  Vector3 get edgeBase => pocket == null
      ? contact.defaultBase(fitting, editor.connectionBack)
      : start;
  Offset screen(Vector3 point) => scene.camera.project(point, scene.size);
  late final _entryOffset = pocket == null
      ? Vector3.zero()
      : inspected == null
      ? contact.pocketEntryOffset(pocket!.$2)
      : inspected!.pocketEntryPoint(editor.project) - inspected!.position;
  Offset rowScreen(Vector3 point) => screen(point + _entryOffset);
  bool get rowVisible =>
      pocket == null ||
      inspected != null ||
      contact.part
              .faceNormal(pocket!.$2)
              .dot(scene.camera.towardEye(center + _entryOffset)) >
          .015;

  /// Project the mouse onto an edge centreline in screen space, correcting
  /// the interpolation for perspective. A broad face uses both coordinates.
  Vector3? pick(Offset? at, {bool choosingDatum = false}) {
    if (at == null || limits == null || !rowVisible) return null;
    final axis = choosingDatum ? null : rowAxis;
    if (twoAxes &&
        axis == null &&
        contact.normal.dot(scene.camera.towardEye(center)).abs() > .015) {
      final plane = WorkPlane('', center, contact.along, contact.across);
      final p = scene.camera.onPlane(at, scene.size, plane);
      return p != null && (moving || contact.contains(p)) ? p : null;
    }
    final rowLimits = axis == null ? null : contact.limits(rowOrigin, axis);
    final from = rowLimits == null ? start : rowOrigin + axis! * rowLimits.$1;
    final to = rowLimits == null ? end : rowOrigin + axis! * rowLimits.$2;
    final a = rowScreen(from), b = rowScreen(to), line = b - a;
    if (line.distanceSquared < 4) return null;
    final delta = at - a;
    final fraction =
        (delta.dx * line.dx + delta.dy * line.dy) / line.distanceSquared;
    final t = moving ? fraction : fraction.clamp(0.0, 1.0);
    if (!moving && (at - (a + line * t)).distance > 14) {
      if (pocket != null ||
          !(Path()..addPolygon(contact.overlap.map(screen).toList(), true))
              .contains(at)) {
        return null;
      }
    }
    if (choosingDatum) {
      if ((at - a).distance <= 8) return from;
      if ((at - b).distance <= 8) return to;
    }
    final f0 = scene.camera.projectionFactor(from + _entryOffset),
        f1 = scene.camera.projectionFactor(to + _entryOffset);
    return from + (to - from) * (t * f1 / ((1 - t) * f0 + t * f1));
  }

  final centeredAxes = <Vector3>[];
  late final raw = pick(pointer);

  // The same reference drives the guide, the dimension and the committed bore.
  late final Vector3 fineOrigin = switch (editor.connectionMeasure) {
    ConnectionMeasure.nearest when raw != null =>
      nearestTo(raw!, installed: false) ??
          (moving ? inspected!.position : base),
    ConnectionMeasure.edges => edgeBase,
    _ => base,
  };
  Vector3 onRow(Vector3 p) => center + along * (p - center).dot(along);
  late final Vector3 guideStart = twoAxes ? fineOrigin : onRow(fineOrigin);
  late final int octant = twoAxes && raw != null
      ? (math.atan2(
                  (raw! - guideStart).dot(contact.across),
                  (raw! - guideStart).dot(contact.along),
                ) /
                (math.pi / 4))
            .round()
      : 0;

  Vector3 fineTarget(Vector3 p) {
    final delta = p - guideStart;
    final input = editor.lengthInput;
    if (!twoAxes) {
      return guideStart + along * input.round(delta.dot(along));
    }
    if (!lockAngle && editor.connectionMeasure == ConnectionMeasure.edges) {
      return WorkPlane(
        '',
        guideStart,
        contact.along,
        contact.across,
      ).quantize(p, input.stepMm);
    }
    final length = delta.length;
    if (length < 1e-9) return guideStart;
    final angle = octant * math.pi / 4;
    final direction = lockAngle
        ? contact.along * math.cos(angle) + contact.across * math.sin(angle)
        : delta / length;
    return guideStart + direction * input.round(length);
  }

  Vector3? _target() {
    final p = raw;
    if (p == null) return null;
    if (precise) return fineTarget(p);
    final custom = editor.connectionDatum != null;
    if (pocketLayout case final layout?) {
      final distance = (p - start).dot(along);
      if (custom) {
        final offset = (p - base).dot(along);
        return onRow(base) +
            along * ((offset / layout.step).round() * layout.step);
      }
      if (layout.count == 0) return null;
      final index = ((distance - layout.inset) / layout.step).round().clamp(
        0,
        layout.count - 1,
      );
      return start + along * (layout.inset + index * layout.step);
    }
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

    final result = p + along * snap(along);
    if (twoAxes) result.add(contact.across * snap(contact.across));
    return result;
  }

  late final point = _target();
  late final drilling = point == null
      ? null
      : contact.bore(
          fitting,
          point!,
          back: editor.connectionBack,
          pocketFace: pocket?.$2,
        );
  late final FittingMove? move = moving && point != null
      ? FittingMove(editor.project, inspected!, contact, point!)
      : null;
  String? get issue => moving ? move?.issue : drilling?.issue;
  late final Map<int, List<PanelDrill>> conflicts = moving
      ? move?.collisions ?? {}
      : drilling?.issue == null
      ? {}
      : {
          for (final part in [contact.part, contact.mate])
            part.id: collidingDrills(
              part,
              drilling!.layouts[part.id]!,
            ).toList(),
        };
  String formatDistance(double n) {
    final unit = editor.displayUnit;
    final value = pocket != null
        ? unit.formatStockLength(n)
        : unit.format(n, digits: precise ? unit.precision : 2);
    return '$value ${unit.symbol}';
  }

  double distance(Vector3 a, Vector3 b) =>
      twoAxes ? a.distanceTo(b) : (a - b).dot(along).abs();
  Vector3? nearestTo(Vector3 p, {required bool installed}) {
    final marks = contact.marks.where(
      (m) =>
          (!moving || m.distanceToSquared(inspected!.position) > 1e-8) &&
          (!installed || m.distanceToSquared(p) > 1e-8),
    );
    return marks.isEmpty
        ? null
        : marks.reduce((a, b) => distance(p, a) <= distance(p, b) ? a : b);
  }

  List<String> measurements(Vector3 at, {bool installed = false}) {
    final edges = [
      for (final axis in [along, if (twoAxes) contact.across])
        if (contact.limits(at, axis) case final bounds?) ...[
          formatDistance(bounds.$1.abs()),
          formatDistance(bounds.$2.abs()),
        ],
    ];
    final distances = contact.marks
        .where(
          (p) =>
              (!moving || p.distanceToSquared(inspected!.position) > 1e-8) &&
              (!installed || p.distanceToSquared(at) > 1e-8),
        )
        .map((p) => distance(p, at));
    return [
      '${editorStrings.connectionEdges} · ${edges.join(' / ')}',
      '${editorStrings.baseDistance} · ${formatDistance(distance(at, base))}',
      '${editorStrings.connectionNearest} · ${distances.isEmpty ? '—' : formatDistance(distances.reduce(math.min))}',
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
    if (!view.rowVisible) return;
    final outline = Path()
      ..addPolygon(contact.overlap.map(view.screen).toList(), true);
    final pen = Paint()
      ..color = colors.accent.withValues(alpha: .65)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    if (view.pocket == null) {
      canvas.drawPath(
        outline,
        Paint()..color = colors.accent.withValues(alpha: .05),
      );
      canvas.drawPath(outline, pen);
    }
    final start = view.rowScreen(view.start), end = view.rowScreen(view.end);
    if (!view.twoAxes) {
      canvas.drawLine(start, end, pen);
      final axis = end - start;
      if (view.pocketLayout case final layout?) {
        final stride = math.max(
          1,
          (8 * layout.count / math.max(1, axis.distance)).ceil(),
        );
        for (var i = 0; i < layout.count; i += stride) {
          final at = view.start + view.along * (layout.inset + i * layout.step);
          canvas.drawCircle(view.rowScreen(at), 3, pen);
        }
      } else if (axis.distance > 2) {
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
    if (view.pocket == null &&
        view.editor.snapConnectionCenters &&
        !view.precise) {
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
    final base = view.rowScreen(view.base);
    canvas.drawRect(
      Rect.fromCenter(center: base, width: 8, height: 8),
      Paint()..color = colors.field,
    );
    canvas.drawRect(Rect.fromCenter(center: base, width: 8, height: 8), pen);
    if (p == null || view.editor.selectedFitting != null && !view.moving) {
      return;
    }
    final at = view.rowScreen(p);
    if (view.lockAngle) {
      final origin = view.screen(view.guideStart);
      canvas.drawLine(origin, at, pen);
      canvas.drawCircle(origin, 3, pen);
    }
    pen
      ..color = view.issue == null ? colors.accent : colors.danger
      ..strokeWidth = 2;
    if (!view.moving) {
      for (final part in [contact.part, contact.mate]) {
        final layout = view.drilling!.layouts[part.id]!;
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
    }
    canvas.drawCircle(at, 7, pen);
    canvas.drawLine(at - const Offset(10, 0), at + const Offset(10, 0), pen);
    canvas.drawLine(at - const Offset(0, 10), at + const Offset(0, 10), pen);
  }

  @override
  bool shouldRepaint(_ConnectionScalePainter oldDelegate) => true;
}

class _ConnectionCollisionPainter extends CustomPainter {
  const _ConnectionCollisionPainter(this.scene, this.conflicts, this.color);
  final Scene scene;
  final Map<int, List<PanelDrill>> conflicts;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    for (final entry in conflicts.entries) {
      final part = scene.project.byId[entry.key]!;
      Vector3 world(Vector3 p) =>
          part.origin + part.along * p.x + part.across * p.y + part.up * p.z;
      for (final drill in entry.value) {
        final start = world(drill.entry);
        final a = scene.camera.project(start, size),
            b = scene.camera.project(world(drill.stop), size);
        final radius = math.max(
          3.0,
          drill.diameter *
              scene.camera.scale *
              scene.camera.projectionFactor(start) /
              2,
        );
        canvas.drawLine(
          a,
          b,
          Paint()
            ..color = color.withValues(alpha: .55)
            ..strokeWidth = radius * 2
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          a,
          radius,
          Paint()
            ..color = color
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ConnectionCollisionPainter old) => true;
}

class _ConnectionDimensionPainter extends CustomPainter {
  const _ConnectionDimensionPainter(
    this.view,
    this.colors,
    this.textStyle,
    this.fittingLabel,
  );
  final _ConnectionPlacement view;
  final EditorPalette colors;
  final TextStyle textStyle;
  final Rect? Function() fittingLabel;
  @override
  void paint(Canvas canvas, Size size) {
    final p = view.point, contact = view.contact;
    final pen = Paint()
      ..color = colors.accent
      ..strokeWidth = 1;
    final selected = view.moving ? null : view.editor.selectedFitting;
    final measured = selected?.position ?? p;
    final occupied = <Rect>[if (fittingLabel() case final r?) r.inflate(3)];
    void dimension(Vector3 p, Vector3 near) {
      final previous = view.rowScreen(near);
      final at = view.rowScreen(p);
      final span = at - previous;
      if (span.distance >= 1) {
        var normal = Offset(-span.dy, span.dx) / span.distance;
        if (normal.dx < 0 || normal.dx == 0 && normal.dy > 0) normal = -normal;
        final offset = normal * 14;
        canvas.drawLine(at + offset, previous + offset, pen);
        for (final end in [at, previous]) {
          canvas.drawLine(end + normal * 5, end + normal * 18, pen);
        }
        final label = TextPainter(
          text: TextSpan(
            text: view.formatDistance(p.distanceTo(near)),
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
          final neighbor = view.precise && selected == null
              ? view.guideStart
              : view.nearestTo(measured, installed: selected != null);
          if (neighbor != null) {
            dimension(measured, view.twoAxes ? neighbor : view.onRow(neighbor));
          }
        case ConnectionMeasure.datum:
          dimension(measured, view.twoAxes ? view.base : view.onRow(view.base));
        case ConnectionMeasure.edges:
          for (final axis in [view.along, if (view.twoAxes) contact.across]) {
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
                view.moving
                    ? view.inspected!.label
                    : '${view.click.label} · ${view.fitting.label}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (p != null) ...[
                if (view.precise)
                  Text(
                    [
                      context.strings.step(
                        view.editor.step.label(view.editor.displayUnit),
                      ),
                      if (view.lockAngle) '${(view.octant % 4) * 45}°',
                    ].join(' · '),
                  ),
                if (view.centeredAxes.isNotEmpty)
                  Text(
                    view.centeredAxes.length == (view.twoAxes ? 2 : 1)
                        ? context.strings.jointCenter
                        : context.strings.jointCenterline,
                    style: TextStyle(color: context.colors.accent),
                  ),

                if (view.issue case final issue?)
                  Text(
                    issue == context.strings.boreCollision
                        ? context.strings.fittingOverlap
                        : issue,
                    style: TextStyle(color: context.colors.danger),
                  ),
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
  const _ConnectionModeBar(
    this.editor,
    this.inspectorVisible, {
    required this.moving,
  });
  final Editor editor;
  final bool inspectorVisible;
  final bool moving;
  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final title = editor.pickingPocketFace
        ? s.selectWorkPlaneFace
        : moving
        ? s.movingFitting
        : editor.selectedFitting != null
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
            if (!inspectorVisible &&
                (editor.selectedFitting?.kind == EdgeHoleKind.pocket ||
                    editor.selectedFitting == null &&
                        editor.placingConnections &&
                        editor.connectionFittings.values.any(
                          (f) => f.kind == ConnectionKind.pocket,
                        )))
              DeskIcon(
                PhosphorIconsRegular.crosshair,
                s.drillingFace,
                editor.togglePocketFacePick,
                active: editor.pickingPocketFace,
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
