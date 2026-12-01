import 'dart:math' as math;
import 'dart:ui' as ui show Vertices, VertexMode;
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'model.dart';
import 'palette.dart';
import 'scene.dart';

part 'fitting_mesh.dart';

/// Both canvases inspect the original installation, projected onto the displayed parts.
class ConnectionInspection extends StatefulWidget {
  const ConnectionInspection({
    super.key,
    required this.scene,
    required this.project,
    required this.showAll,
    this.selected,
    required this.child,
  });
  final Scene scene;
  final Project project;
  final bool showAll;
  final Widget child;
  final InstalledConnection? selected;
  @override
  State<ConnectionInspection> createState() => ConnectionInspectionState();
}

class ConnectionInspectionState extends State<ConnectionInspection>
    with WidgetsBindingObserver {
  bool alt = false;
  Offset? pointer;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(keysChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(keysChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool keysChanged(KeyEvent event) {
    final kb = HardwareKeyboard.instance;
    final active =
        ModalRoute.isCurrentOf(context) == true &&
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() ==
            null;
    final inspect =
        active && kb.isAltPressed && !kb.isMetaPressed && !kb.isControlPressed;
    if (alt != inspect) setState(() => alt = inspect);
    return false;
  }

  void clear() {
    if (alt) setState(() => alt = false);
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.state == ViewFocusState.unfocused) clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) clear();
  }

  void track(Offset? at) {
    if (at == pointer) return;
    pointer = at;
    if (alt) setState(() {});
  }

  List<_FittingMesh> projectHardware() => [
    for (final f in widget.project.installedConnections)
      if (f.drills.keys.every(widget.scene.project.byId.containsKey))
        _FittingMesh(widget.scene, f, widget.project),
  ];
  @override
  void didUpdateWidget(ConnectionInspection old) {
    super.didUpdateWidget(old);
    if (widget.scene != old.scene || widget.project != old.project)
      _cached = null;
  }

  List<_FittingMesh>? _cached;
  List<_FittingMesh> get geometry => _cached ??= projectHardware();

  InstalledConnection? pick(Offset at) {
    final scene = widget.scene;
    InstalledConnection? best;
    var rank = double.infinity;
    // Prefer the displayed hardware; the mating hole remains selectable in an exploded view.
    for (final mesh in geometry) {
      final bounds = mesh.bounds;
      if (bounds == null || !bounds.inflate(3).contains(at)) continue;
      for (final (a, b, c) in mesh.triangles) {
        double cross(Offset p, Offset q) =>
            (q.dx - p.dx) * (at.dy - p.dy) - (q.dy - p.dy) * (at.dx - p.dx);
        final x = cross(a.at, b.at),
            y = cross(b.at, c.at),
            z = cross(c.at, a.at);
        if ((x >= 0 && y >= 0 && z >= 0) || (x <= 0 && y <= 0 && z <= 0)) {
          final depth = -(a.depth + b.depth + c.depth) / 3;
          if (depth < rank) {
            best = mesh.fitting;
            rank = depth;
          }
        }
      }
    }
    if (best != null) return best;
    final front = scene.hit(at)?.beam.id;
    for (final mesh in geometry) {
      for (final entry in mesh.fitting.drills.entries) {
        final part = scene.project.byId[entry.key]!;
        Vector3 world(Vector3 p) =>
            part.origin + part.along * p.x + part.across * p.y + part.up * p.z;
        for (final d in entry.value) {
          final line = scene.camera.clipLine(world(d.entry), world(d.stop));
          if (line == null) continue;
          final a = scene.camera.project(line.$1, scene.size),
              b = scene.camera.project(line.$2, scene.size);
          final dist = (b - a).distanceSquared < .0001
              ? (at - a).distance
              : math.sqrt(segmentDistanceSquared(at, a, b));
          final r = math.max(
            2.0,
            d.diameter *
                scene.camera.scale *
                scene.camera.projectionFactor(line.$1) /
                2,
          );
          final score =
              math.max(0.0, dist - r) +
              (front == part.id ? 0 : 2) +
              dist * .001;
          if (dist <= r + 3 && score < rank) {
            best = mesh.fitting;
            rank = score;
          }
        }
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final active = ModalRoute.isCurrentOf(context) == true;
    final at = active && alt ? pointer : null;
    final hover = at == null ? null : pick(at);
    final all = widget.showAll;
    return MouseRegion(
      opaque: false,
      onEnter: (e) => track(e.localPosition),
      onHover: (e) => track(e.localPosition),
      onExit: (_) => track(null),
      child: Listener(
        onPointerDown: (_) => track(null),
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (active && (all || hover != null || widget.selected != null))
              IgnorePointer(
                child: CustomPaint(
                  key: const ValueKey('connection-highlight'),
                  painter: _InspectionPainter(
                    geometry,
                    all,
                    hover ?? widget.selected,
                  ),
                ),
              ),
            if (at != null && hover != null)
              IgnorePointer(
                child: CustomSingleChildLayout(
                  delegate: _FittingLabelPosition(at),
                  child: DecoratedBox(
                    key: const ValueKey('connection-hover-label'),
                    decoration: BoxDecoration(
                      color: context.colors.field,
                      border: Border.all(color: context.colors.line),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        hover.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: context.colors.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InspectionPainter extends CustomPainter {
  const _InspectionPainter(this.geometry, this.all, this.selected);
  final List<_FittingMesh> geometry;
  final bool all;
  final InstalledConnection? selected;
  @override
  void paint(Canvas canvas, Size size) {
    final viewport = Offset.zero & size;
    for (final mesh in [
      for (final mesh in geometry)
        if (all && mesh.fitting != selected) mesh,
      for (final mesh in geometry)
        if (mesh.fitting == selected) mesh,
    ]) {
      final bounds = mesh.bounds?.inflate(2).intersect(viewport);
      if (bounds == null || bounds.isEmpty || mesh.triangles.isEmpty) continue;
      canvas.saveLayer(
        bounds,
        Paint()
          ..color = Color.fromRGBO(
            255,
            255,
            255,
            mesh.fitting == selected ? .77 : .44,
          ),
      );
      canvas.drawVertices(
        mesh.vertices,
        BlendMode.src,
        Paint()..color = const Color(0xffffffff),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_InspectionPainter old) =>
      geometry != old.geometry || selected != old.selected || all != old.all;
}

class _FittingLabelPosition extends SingleChildLayoutDelegate {
  const _FittingLabelPosition(this.at);
  final Offset at;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, constraints.maxWidth - 16),
        maxHeight: constraints.maxHeight,
      );
  @override
  Offset getPositionForChild(Size size, Size childSize) => positionDependentBox(
    size: size,
    childSize: childSize,
    target: at,
    preferBelow: false,
    verticalOffset: 16,
  );
  @override
  bool shouldRelayout(_FittingLabelPosition old) => old.at != at;
}
