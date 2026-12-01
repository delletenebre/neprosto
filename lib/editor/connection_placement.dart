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
  _ConnectionPlacement(this.scene, this.contact, this.editor, this.pointer);
  final Scene scene;
  final PartContact contact;
  final Editor editor;
  final Offset? pointer;
  late final fitting = editor.connectionFittings[_connectionClick]!;
  late final center = contact.rowCenter(fitting, editor.connectionBack);
  late final limits = contact.limits(center, contact.along);
  late final start = center + contact.along * (limits?.$1 ?? 0);
  late final end = center + contact.along * (limits?.$2 ?? 0);
  late final double pitch = editor.connectionRuler.pitch;
  late final Vector3 base =
      editor.connectionDatum ??
      (contact.isSurface
          ? contact.overlap.reduce(
              (a, b) =>
                  (a - b).dot(contact.along + contact.across) <= 0 ? a : b,
            )
          : start);
  Offset screen(Vector3 point) => scene.camera.project(point, scene.size);

  /// Project the mouse onto an edge centreline in screen space, correcting
  /// the interpolation for perspective. A broad face uses both coordinates.
  Vector3? pick(Offset? at, {bool choosingDatum = false}) {
    if (at == null || limits == null) return null;
    if (contact.isSurface) {
      final plane = WorkPlane('', center, contact.along, contact.across);
      final p = scene.camera.onPlane(at, scene.size, plane);
      return p != null && contact.contains(p) ? p : null;
    }
    final a = screen(start), b = screen(end), line = b - a;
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
      if ((at - a).distance <= 8) return start;
      if ((at - b).distance <= 8) return end;
    }
    final f0 = scene.camera.projectionFactor(start),
        f1 = scene.camera.projectionFactor(end);
    return start + (end - start) * (t * f0 / (t * f0 + (1 - t) * f1));
  }

  Vector3? _target() {
    final p = pick(pointer);
    if (p == null || _freeConnection) return p;
    final custom = editor.connectionDatum != null;
    double snap(Vector3 axis) {
      final d = (p - base).dot(axis);
      if (custom) return (d / pitch).round() * pitch - d;
      final first = editor.connectionRuler.first;
      // On angled overlaps either axis can extend below the default datum.
      final n = math.max(0, ((d.abs() - first) / pitch).round());
      return (d < 0 ? -1 : 1) * (first + n * pitch) - d;
    }

    final result = p + contact.along * snap(contact.along);
    if (contact.isSurface) result.add(contact.across * snap(contact.across));
    return result;
  }

  late final point = _target();
  late final drilling = point == null
      ? null
      : contact.bore(fitting, point!, back: editor.connectionBack);
  double distance(Vector3 a, Vector3 b) =>
      contact.isSurface ? a.distanceTo(b) : (a - b).dot(contact.along).abs();
  late final nearest = point == null || contact.marks.isEmpty
      ? null
      : contact.marks.reduce(
          (a, b) => distance(point!, a) <= distance(point!, b) ? a : b,
        );

  List<double> get edgeDistances => [
    for (final axis in [contact.along, if (contact.isSurface) contact.across])
      if (contact.limits(point!, axis) case final bounds?) ...[
        bounds.$1.abs(),
        bounds.$2.abs(),
      ],
  ];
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
      Paint()..color = colors.accent.withValues(alpha: .18),
    );
    final pen = Paint()
      ..color = colors.accent
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    canvas.drawPath(outline, pen);
    final start = view.screen(view.start), end = view.screen(view.end);
    if (!contact.isSurface) {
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
    final base = view.screen(view.base);
    canvas.drawRect(
      Rect.fromCenter(center: base, width: 8, height: 8),
      Paint()..color = colors.field,
    );
    canvas.drawRect(Rect.fromCenter(center: base, width: 8, height: 8), pen);
    for (final p in contact.marks) {
      canvas.drawCircle(view.screen(p), 4, Paint()..color = colors.field);
      canvas.drawCircle(view.screen(p), 4, pen);
    }
    final p = view.point;
    if (p == null) return;
    final at = view.screen(p);
    if (view.nearest case final near?) {
      canvas.drawLine(at, view.screen(near), pen..strokeWidth = 3);
    }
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

class _ConnectionReadout extends StatelessWidget {
  const _ConnectionReadout(this.view);
  final _ConnectionPlacement view;

  @override
  Widget build(BuildContext context) {
    final s = context.strings, unit = view.editor.displayUnit;
    final p = view.point;
    String measure(double n) => '${unit.format(n, digits: 2)} ${unit.symbol}';
    return DecoratedBox(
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
              Text(
                '${s.connectionEdges} · ${view.edgeDistances.map(measure).join(' / ')}',
              ),
              Text(
                '${s.baseDistance} · ${measure(view.distance(p, view.base))}',
              ),
              Text(
                '${s.connectionNearest} · ${view.nearest == null ? '—' : measure(view.distance(p, view.nearest!))}',
              ),
              if (view.drilling?.issue case final issue?)
                Text(issue, style: TextStyle(color: context.colors.danger)),
            ],
          ],
        ),
      ),
    );
  }
}

class _SelectedConnectionActions extends StatelessWidget {
  const _SelectedConnectionActions(this.editor, this.fitting);
  final Editor editor;
  final InstalledConnection fitting;
  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.field,
        border: Border.all(color: context.colors.line),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Wrap(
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
              onPressed: editor.deleteFitting,
              child: Text(s.delete),
            ),
            DeskButton(
              plain: true,
              onPressed: () {
                if (editor.selectedContact != null) {
                  chooseConnection(context, editor);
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
          ],
        ),
      ),
    );
  }
}
