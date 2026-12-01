import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/strings.dart';
import 'canvas_navigation.dart';
import 'controller.dart';
import 'connection_inspection.dart';
import 'desktop.dart';
import 'drawing.dart';
import 'hotkeys.dart';
import 'model.dart';
import 'palette.dart';
import 'scene.dart';
import 'view_cube.dart';

Future<void> showExplodedView(BuildContext context, Editor editor) {
  final parts = editor.project.visibleGeometry;
  final selection = Set.of(editor.selection);
  final camera = editor.camera.copy();
  if (camera.orthographicDepthAxis != null) camera.view(ViewAngle.iso);
  return showDeskDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _ExplodedView(
      parts: parts,
      selection: selection,
      camera: camera,
      editor: editor,
    ),
  );
}

/// Keep coincident parts in separate layers, including duplicate panels.
Map<int, Vector3> _explodedOffsets(Project parts, Set<int> selection) {
  final bounds = parts.partBounds!;
  final center = bounds.center;
  final span = bounds.high - bounds.low;
  final gap = math.max(span.x, math.max(span.y, span.z)) * .18;
  final groups = <(int, int, int), List<Beam>>{};
  for (final part in parts.beams) {
    final p = part.pointAt(Vector3.all(.5));
    final key = (
      (p.x * 1000).round(),
      (p.y * 1000).round(),
      (p.z * 1000).round(),
    );
    (groups[key] ??= []).add(part);
  }
  final offsets = <int, Vector3>{};
  for (final group in groups.values) {
    final first = group.first;
    final radial = first.pointAt(Vector3.all(.5)) - center;
    final base = radial.length > .001
        ? radial * .65 + radial.normalized() * gap
        : Vector3.zero();
    final normal = first.up;
    for (final (i, part) in group.indexed) {
      if (selection.isNotEmpty && !selection.contains(part.id)) continue;
      var offset = base;
      if (group.length > 1) {
        offset +=
            normal * ((i - (group.length - 1) / 2) * (first.size.z + gap));
      }
      // A central part has no outward direction. Pull it toward the front.
      offsets[part.id] = offset.length < .001
          ? Vector3(0, -span.y / 2 - gap, 0)
          : offset;
    }
  }
  return offsets;
}

class _ExplodedView extends StatefulWidget {
  const _ExplodedView({
    required this.parts,
    required this.selection,
    required this.camera,
    required this.editor,
  });

  final Project parts;
  final Set<int> selection;
  final Camera camera;
  final Editor editor;

  @override
  State<_ExplodedView> createState() => _ExplodedViewState();
}

class _ExplodedViewState extends State<_ExplodedView> {
  late final offsets = _explodedOffsets(widget.parts, widget.selection);
  late final exploded = frame(1);
  final inspectionKey = GlobalKey<ConnectionInspectionState>();
  Size? framedSize;
  Vector3? pivot;
  Camera get camera => widget.camera;

  Project frame(double t) => Project(
    widget.parts.name,
    [
      for (final part in widget.parts.beams)
        if (offsets[part.id] case final offset?)
          part.copy(origin: part.origin + offset * t)
        else
          part,
    ],
    const [],
    widget.parts.unit,
  );

  Widget canvas(Size size, double t) {
    final scene = Scene(t == 1 ? exploded : frame(t), camera.copy(), size);
    return ColoredBox(
      color: context.colors.paper,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ConnectionInspection(
            key: inspectionKey,
            scene: scene,
            project: widget.editor.project,
            showAll: widget.editor.connectionsHighlighted,
            child: CanvasNavigation(
              orbitOnPrimaryDrag: true,
              beginOrbit: (at) {
                final face = scene.hit(at);
                pivot = face == null ? null : scene.pointOnFace(at, face);
              },
              orbit: (delta) =>
                  setState(() => camera.orbit(delta, pivot ?? camera.target)),
              pan: (delta) => setState(() => camera.pan += delta),
              zoom: (factor, at) =>
                  setState(() => camera.zoom(factor, at, size)),
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: GestureDetector(
                  onTapUp: (tap) {
                    if (!widget.editor.connectionsHighlighted &&
                        !HardwareKeyboard.instance.isAltPressed) {
                      return;
                    }
                    final fitting = inspectionKey.currentState?.pick(
                      tap.localPosition,
                    );
                    if (fitting == null) return;
                    Navigator.of(context).pop();
                    widget.editor.inspectConnection(fitting);
                  },
                  child: CustomPaint(
                    painter: _ExplodedGuides(
                      scene,
                      widget.parts,
                      offsets.keys,
                      context.colors.line,
                    ),
                    foregroundPainter: DrawingPainter(
                      colors: context.colors,
                      scene: scene,
                      selection: widget.selection,
                      dimensions: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
          ViewCube(
            scene,
            (view) => setState(() {
              camera.view(view);
              framedSize = null;
            }),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && !event.synthesized) {
          final chord = chordFor(event);
          if (chord != null) {
            switch (widget.editor.hotkeys.commandFor(chord)) {
              case Command.highlightConnections:
                setState(widget.editor.toggleConnectionHighlights);
                return KeyEventResult.handled;
              case Command.explodedView:
                Navigator.of(context).pop();
                return KeyEventResult.handled;
              case Command.fit:
                setState(() => framedSize = null);
                return KeyEventResult.handled;
              default:
                break;
            }
          }
        }
        return KeyEventResult.ignored;
      },
      child: DeskDialog(
        maxWidth: 1120,
        insetContent: false,
        title: Text(s.explodedView),
        content: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: ClipRect(
            child: LayoutBuilder(
              builder: (_, box) {
                final size = box.biggest;
                if (framedSize != size) {
                  camera.fit(exploded, size);
                  framedSize = size;
                }
                final animation = ModalRoute.of(context)!.animation!;
                return AnimatedBuilder(
                  animation: animation,
                  builder: (_, _) {
                    final t = MediaQuery.disableAnimationsOf(context)
                        ? 1.0
                        : Curves.easeInOutCubic.transform(animation.value);
                    return canvas(size, t);
                  },
                );
              },
            ),
          ),
        ),
        actions: [
          DeskButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.close),
          ),
        ],
      ),
    );
  }
}

class _ExplodedGuides extends CustomPainter {
  const _ExplodedGuides(this.scene, this.original, this.ids, this.color);
  final Scene scene;
  final Project original;
  final Iterable<int> ids;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..color = color;
    final middle = Vector3.all(.5);
    for (final id in ids) {
      final line = scene.camera.clipLine(
        original.byId[id]!.pointAt(middle),
        scene.project.byId[id]!.pointAt(middle),
      );
      if (line == null) continue;
      canvas.drawLine(
        scene.camera.project(line.$1, size),
        scene.camera.project(line.$2, size),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_ExplodedGuides old) =>
      scene != old.scene || color != old.color;
}
