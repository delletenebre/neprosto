import '../l10n/strings.dart';
import 'palette.dart';

import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'contact.dart';
import 'controller.dart';
import 'connection_picker.dart';
import 'connection_inspection.dart';
import 'desktop.dart';
import 'hole_dialog.dart';
import 'drawing.dart';
import 'grid_painter.dart';
import 'model.dart';
import 'move_snap.dart';
import 'part_menu.dart';
import 'platform_ui.dart';
import 'scene.dart';
import 'stock_sketch.dart';
import 'size_dialog.dart';
import 'stock_axis.dart';
import 'step.dart';
import 'view_cube.dart';

part 'connection_placement.dart';

class DrawingViewport extends StatefulWidget {
  const DrawingViewport(
    this.editor, {
    super.key,
    required this.axes,
    this.connectionInspectorVisible = false,
  });
  final bool connectionInspectorVisible;
  final Widget axes;
  final Editor editor;
  @override
  State<DrawingViewport> createState() => DrawingViewportState();
}

class DrawingViewportState extends State<DrawingViewport> {
  Editor get e => widget.editor;
  final inspectionKey = GlobalKey<ConnectionInspectionState>();
  InstalledConnection? pressedFitting;
  Project? fittingDragDocument;
  Offset grabOffset = Offset.zero;

  _ConnectionPlacement? _fittingDragAt(Offset? at) {
    final joint = e.selectedContact, fit = pressedFitting;
    if (!dragged ||
        fit == null ||
        e.selectedFitting != fit ||
        joint == null ||
        !e.placingConnections ||
        !identical(e.project, fittingDragDocument)) {
      return null;
    }
    return _ConnectionPlacement(
      scene,
      joint,
      e,
      at == null ? null : at + grabOffset,
      inspected: fit,
      moving: true,
    );
  }

  Scene? cached;
  Object? signature;
  Scene get scene => cached!;
  Size size = Size.zero;
  Offset? down, last;
  Vector3? orbitPivot;
  Offset? hoverPosition;
  Set<int> selectionAtPress = const {}, selectionAtFirstTap = const {};
  bool? firstTapWithCommand;
  DrawingPainter? painted;
  RulerTarget? rulerTarget;
  int? firstBoundaryDepthAxis;
  MapEntry<StockAxis, Rect>? sizeLabel(Offset pos) => painted
      ?.stockLabels
      .entries
      .where((item) => item.value.inflate(2).contains(pos))
      .firstOrNull;
  DialogSource? partDialogSource(Beam? part) {
    if (part == null) return null;
    final bounds = scene.faces
        .where((face) => face.beam.id == part.id)
        .map((face) => face.bounds)
        .fold<Rect?>(null, (rect, face) => rect?.expandToInclude(face) ?? face);
    return bounds == null
        ? null
        : DialogSource.of(context, bounds.intersect(Offset.zero & size));
  }

  int buttons = 0;
  Project? before;
  Set<int> moving = {};
  Anchor? source;
  MoveSnap? moveSnap;
  List<MoveGuide> moveGuides = [];
  int? modifierClick;
  bool get raising =>
      e.tool == Tool.beam &&
      e.first != null &&
      (HardwareKeyboard.instance.isMetaPressed ||
          HardwareKeyboard.instance.isControlPressed);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(modifierChanged);
  }

  bool modifierChanged(KeyEvent ev) {
    final key = ev.logicalKey;
    final command = {
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.controlRight,
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.metaRight,
    }.contains(key);
    final shift =
        key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight;
    if (e.placingConnections &&
        (command ||
            shift ||
            key == LogicalKeyboardKey.altLeft ||
            key == LogicalKeyboardKey.altRight) &&
        ModalRoute.of(context)?.isCurrent == true) {
      e.refresh();
      return false;
    }
    if ((command || shift) &&
        e.tool == Tool.beam &&
        e.first != null &&
        hoverPosition != null &&
        ModalRoute.of(context)?.isCurrent == true) {
      hover(hoverPosition!);
      return false;
    }
    if ((shift ||
            key == LogicalKeyboardKey.altLeft ||
            key == LogicalKeyboardKey.altRight ||
            key == LogicalKeyboardKey.space) &&
        e.tool == Tool.select &&
        down == null &&
        ModalRoute.of(context)?.isCurrent == true) {
      e.refresh();
    }
    if (!command) return false;
    final kb = HardwareKeyboard.instance;
    final held = appleControls ? kb.isMetaPressed : kb.isControlPressed;
    final wasPicking = e.pickingAlignmentSupport;
    if (!held || (down == null && ModalRoute.of(context)?.isCurrent == true)) {
      e.holdReferencePick(held);
    }
    if (wasPicking != e.pickingAlignmentSupport && hoverPosition != null) {
      hover(hoverPosition!);
    }
    if (moveSnap != null && dragged && last != null && e.tool == Tool.select) {
      translate(last!);
      e.refresh();
    } else if (resizeEdge != null && dragged && last != null) {
      stretch(resizeEdge!, last!);
      e.refresh();
    } else if ((e.tool == Tool.measure || e.tool == Tool.move) &&
        hoverPosition != null) {
      hover(hoverPosition!);
    }
    return false;
  }

  ResizeEdge? resizeEdge;
  WorkPlane? dragPlane;
  Contact? stop;
  WorkspaceSnap? resizeWorkspace;

  bool get shiftResize =>
      HardwareKeyboard.instance.isShiftPressed &&
      !HardwareKeyboard.instance.isSpacePressed &&
      !HardwareKeyboard.instance.isAltPressed;

  bool canResizePart(Beam part) =>
      e.selection.isEmpty ? part.group == null : e.single?.id == part.id;

  bool canResizeEdge(ResizeEdge edge) =>
      canResizePart(edge.face.beam) && edge.canResize(e.camera);

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(modifierChanged);
    super.dispose();
  }

  MouseCursor resizeCursor(ResizeEdge edge) {
    final origin = edge.face.world[edge.index];
    final line =
        e.camera.project(origin + edge.direction, size) -
        e.camera.project(origin, size);
    return switch ((line.direction / (math.pi / 4)).round() % 4) {
      0 => SystemMouseCursors.resizeLeftRight,
      1 => SystemMouseCursors.resizeUpLeftDownRight,
      2 => SystemMouseCursors.resizeUpDown,
      _ => SystemMouseCursors.resizeUpRightDownLeft,
    };
  }

  ({Set<int> move, int? resize, ResizeEdge? edge, MouseCursor cursor})
  selectionFeedback() {
    const idle = (
      move: <int>{},
      resize: null,
      edge: null,
      cursor: SystemMouseCursors.basic,
    );
    if (pressedFitting != null && dragged && down != null) {
      return (
        move: const {},
        resize: null,
        edge: null,
        cursor: SystemMouseCursors.grabbing,
      );
    }
    if (down == null &&
        !_precisionConnection &&
        hoverPosition != null &&
        (e.tool == Tool.connection ||
            e.tool == Tool.select && HardwareKeyboard.instance.isAltPressed) &&
        inspectionKey.currentState?.pick(hoverPosition!) != null) {
      return (
        move: const {},
        resize: null,
        edge: null,
        cursor: e.placingConnections
            ? SystemMouseCursors.grab
            : SystemMouseCursors.click,
      );
    }
    if (e.tool != Tool.select) {
      if (e.tool == Tool.ruler) {
        final pos = hoverPosition;
        if (pos == null || painted?.dimensionAt(pos) == null) return idle;
        return (
          move: const {},
          resize: null,
          edge: null,
          cursor: SystemMouseCursors.click,
        );
      }
      return (
        move: const {},
        resize: null,
        edge: null,
        cursor: SystemMouseCursors.precise,
      );
    }
    if (down != null) {
      final edge = resizeEdge;
      if (edge != null && scene.project.byId.containsKey(edge.face.beam.id)) {
        return (
          move: const {},
          resize: edge.face.beam.id,
          edge: edge,
          cursor: resizeCursor(edge),
        );
      }
      if (source == null) return idle;
      return (
        move: moving,
        resize: null,
        edge: null,
        cursor: SystemMouseCursors.move,
      );
    }
    final pos = hoverPosition;
    final surface = pos == null ? null : scene.hit(pos);
    final edge = pos != null && (shiftResize || surface == null)
        ? scene.edgeAt(pos, surface: surface)
        : null;
    final part = surface?.beam ?? edge?.face.beam;
    if (!shiftResize) {
      if (part == null) return idle;
      final ids = e.selection.contains(part.id)
          ? e.selection
          : scene.project.assembly(part.id);
      return (
        move: ids,
        resize: null,
        edge: null,
        cursor: SystemMouseCursors.move,
      );
    }
    final marked = part ?? e.single;
    if (marked == null || !canResizePart(marked)) return idle;
    final active = edge != null && edge.canResize(e.camera) ? edge : null;
    return (
      move: const {},
      resize: marked.id,
      edge: active,
      cursor: active == null ? SystemMouseCursors.basic : resizeCursor(active),
    );
  }

  void stretch(ResizeEdge edge, Offset pos) {
    final plane = dragPlane!;
    final point = e.camera.onPlane(pos, size, plane);
    if (point == null) return;
    final initial = before!, part = edge.face.beam;
    final dim = edge.axis, travel = (point - plane.origin).dot(plane.u);
    final stepped =
        e.step.round(part.size[dim] + travel, e.displayUnit) - part.size[dim];
    var change = stepped;
    Beam? atWall;
    moveGuides = [];
    final workspace = resizeWorkspace;
    if (workspace != null && e.movementSnapping) {
      final direction = edge.direction;
      final limit = math.min(
        workspace.travelLimit(direction),
        stop?.travel ?? double.infinity,
      );
      change = math.min(stepped, limit);
      final snap = workspace.apply(
        direction * math.min(travel, limit),
        direction * change,
        [direction],
        e.camera,
      );
      final snapped = snap.delta.dot(direction);
      if (snap.guides.isNotEmpty && snapped <= limit + 1e-7) {
        final target = resizeEnd(
          part,
          dim,
          edge.positive,
          math.min(snapped, limit),
          stop: stop,
        );
        if ((target.size[dim] - part.size[dim] - snapped).abs() < 1e-7) {
          atWall = target;
          moveGuides = snap.guides;
        }
      }
      if (atWall == null) workspace.release();
    } else {
      workspace?.release();
    }
    final resized =
        atWall ?? resizeEnd(part, dim, edge.positive, change, stop: stop);
    e.project = resized.size[dim] == part.size[dim]
        ? initial
        : initial.edit({part.id}, (_) => resized);
    e.message = moveGuides.isNotEmpty
        ? context.strings.projectBounds
        : stop != null &&
              resized.size[dim] - part.size[dim] >= stop!.travel - 1e-7
        ? context.strings.stop(initial.byId[stop!.obstacle]!.name)
        : '';
  }

  bool dragged = false;
  double pinchScale = 1;

  Anchor? pick(Offset at) {
    if (e.snap) {
      final a = scene.snap(at, mode: e.snapMode);
      if (a != null) return a;
    }
    final point = pointOnWorkPlane(at);
    return point == null ? null : Anchor(point);
  }

  Anchor? facePoint(Offset at, SceneFace face) {
    final point = scene.pointOnFace(at, face);
    return point == null
        ? null
        : Anchor(
            point,
            face.beam.id,
            0,
            face.beam.localAt(point),
            'Грань',
            face.face,
          );
  }

  Anchor? partPoint(Offset at, {Set<int>? only, Set<int> exclude = const {}}) {
    if (e.snap) {
      final hit = scene.snap(
        at,
        only: only,
        exclude: exclude,
        mode: e.snapMode,
      );
      if (hit != null || e.snapMode == SnapMode.surface) return hit;
    }
    if (!e.snap || e.snapMode == SnapMode.auto) {
      final face = scene.hit(at, exclude: exclude);
      if (face != null && (only == null || only.contains(face.beam.id))) {
        return facePoint(at, face);
      }
    }
    return null;
  }

  Anchor? movePoint(Offset at) {
    final first = e.first;
    if (e.tool == Tool.align) {
      if (e.pickingAlignmentSupport ||
          (first != null && e.selection.contains(first.beam))) {
        return partPoint(at, exclude: e.selection);
      }
      return partPoint(at, only: first == null ? null : e.selection);
    }
    final hit = partPoint(
      at,
      only: first == null && e.selection.isNotEmpty ? e.selection : null,
      exclude: first == null ? const {} : e.selection,
    );
    if (hit != null ||
        first == null ||
        (e.snap && e.snapMode == SnapMode.surface)) {
      return hit;
    }
    if (e.snap && e.movementSnapping) {
      final boundary = scene.workspaceTarget(
        at,
        e.snapMode,
        first.resolve(e.project),
        exclude: e.selection,
      );
      if (boundary != null) return boundary.anchor;
    }
    final point = pointOnWorkPlane(at);
    return point == null ? null : Anchor(point);
  }

  (Anchor, Anchor) moveEndpoints(Anchor first, Anchor second) =>
      e.selection.contains(first.beam) ? (first, second) : (second, first);

  Project moveToAnchors(Anchor from, Anchor to) => mate(
    e.project,
    e.selection,
    from,
    to,
    withinWorkspace: e.tool == Tool.move && e.movementSnapping,
  );

  void hover(Offset pos) {
    hoverPosition = pos;
    if (e.partToPlace != null) {
      e.refresh();
      return;
    }
    if (e.pickingAlignmentSupport) {
      e.hover = movePoint(pos);
      final hit = scene.hit(pos, exclude: e.selection);
      e.faceHover = e.hover == null || hit?.beam.id == e.hover?.beam
          ? hit
          : null;
      e.preview = null;
      e.refresh();
      return;
    }
    if (e.tool == Tool.gap) {
      final hit = scene.hit(pos);
      e.faceHover = hit;
      final first = e.project.byId[e.firstShelf];
      e.gapPreview = first != null && hit != null && first.id != hit.beam.id
          ? shelfClearance(first, hit.beam)
          : null;
      e.refresh();
      return;
    }
    final stage = e.first != null;
    final isMove = e.tool == Tool.move || e.tool == Tool.align;
    e.faceHover = e.tool == Tool.face || (e.tool == Tool.beam && !stage)
        ? scene.hit(pos)
        : null;
    e.hover = switch (e.tool) {
      Tool.connection || Tool.face || Tool.rotate || Tool.gap => null,
      Tool.select || Tool.ruler => null,
      Tool.measure => measurePoint(pos),
      Tool.beam => beamPoint(pos),
      Tool.move || Tool.align => movePoint(pos),
    };
    if (e.tool == Tool.beam &&
        e.first != null &&
        e.hover != null &&
        !raising &&
        HardwareKeyboard.instance.isShiftPressed) {
      final delta = e.hover!.point - e.first!.point;
      final plane = e.sketch!.plane;
      final direction = delta.dot(plane.u).abs() >= delta.dot(plane.v).abs()
          ? plane.u
          : plane.v;
      e.hover = Anchor(e.first!.point + direction * delta.dot(direction));
    }
    if (e.tool == Tool.beam &&
        e.first != null &&
        e.hover != null &&
        e.hover!.beam == null) {
      final base = e.first!.point, delta = e.hover!.point - base;
      if (delta.length > 1e-7) {
        e.hover = Anchor(
          base + delta.normalized() * e.step.round(delta.length, e.displayUnit),
        );
      }
    }
    e.preview = null;
    if (e.first != null && e.hover != null) {
      final start = e.first!.resolve(e.project),
          finish = e.hover!.resolve(e.project);
      if (e.tool == Tool.beam && start.distanceTo(finish) >= 1) {
        e.preview = e.sketch!.make(
          e.project.nextId,
          start,
          finish,
          raised: raising,
        );
      } else if (isMove && e.selection.isNotEmpty) {
        final (from, to) = moveEndpoints(e.first!, e.hover!);
        e.preview = moveToAnchors(from, to).byId[from.beam];
      }
    }
    e.refresh();
  }

  Anchor? beamPoint(Offset pos) {
    final sketch = e.sketch;
    final hit = e.snap ? scene.snap(pos, mode: e.snapMode) : null;
    if (raising && sketch != null) {
      return sketch.raisedEnd(
        e.camera,
        size,
        pos,
        e.first!.resolve(e.project),
        hit,
        verticalOnly: HardwareKeyboard.instance.isShiftPressed,
      );
    }
    final plane = sketch?.plane ?? e.plane;
    if (hit != null &&
        (sketch?.reference == null ||
            (hit.point - plane.origin).dot(plane.normal).abs() < .001)) {
      return hit;
    }
    final face = e.faceHover;
    if (sketch == null && face != null) {
      final anchor = facePoint(pos, face);
      if (anchor != null) return anchor;
    }
    final point = e.camera.onPlane(pos, size, plane);
    if (point == null) return null;
    return Anchor(plane.quantize(point, scene.input.stepMm));
  }

  StockSketch beginSketch(Anchor start) {
    final ref = e.project.byId[start.beam];
    var plane = e.plane.through(start.point);
    if (ref != null && e.activeView?.projectionPlane == null) {
      final visible = scene.faces.reversed.where(
        (f) =>
            f.beam.id == ref.id &&
            (start.point - f.world.first).dot(f.normal).abs() < .001,
      );
      final clicked = e.faceHover;
      final face = clicked != null && visible.contains(clicked)
          ? clicked
          : visible.firstOrNull;
      if (face != null) {
        final n = face.normal;
        final u = ref.along.dot(n).abs() < .00001 ? ref.along : face.plane.u;
        plane = WorkPlane('Грань', start.point, u, n.cross(u));
      }
    }
    return StockSketch(plane, ref);
  }

  Anchor? measurePoint(Offset pos) {
    final first = e.first;
    final plane = first == null
        ? e.plane
        : e.plane.through(first.resolve(e.project));
    rulerTarget = scene.rulerTarget(
      pos,
      sticky: e.movementSnapping,
      mode: e.snapMode,
      planeOrigin: plane.origin,
    );
    if (rulerTarget case final target?) return target.anchor;
    final point = e.camera.onPlane(pos, size, plane);
    return point == null
        ? null
        : Anchor(plane.quantize(point, scene.input.stepMm));
  }

  Anchor? get measurementStart {
    final start = e.first, end = e.hover;
    if (start == null || !start.onWorkspace) return start;
    final room = e.project.workspaceSize;
    if (room == null) return Anchor(start.point);
    final axis = firstBoundaryDepthAxis;
    if (e.tool != Tool.measure ||
        axis == null ||
        end == null ||
        end.beam == null ||
        e.camera.orthographicDepthAxis != axis) {
      return start;
    }
    // A boundary picked first has the same projected position at every depth.
    // Once a part supplies the measurement plane, use it for both endpoints.
    final point = start.resolve(e.project)
      ..[axis] = end.point[axis].clamp(0.0, room[axis]);
    return Anchor.workspace(point, room, start.label);
  }

  void clickTool(Offset pos) {
    if (e.tool == Tool.connection) {
      if (!e.placingConnections) {
        final part = scene.hit(pos)?.beam;
        if (part != null) pickConnectionPart(context, e, part.id);
        return;
      }
      final contact = e.selectedContact!;
      final view = _ConnectionPlacement(scene, contact, e, pos);
      final drilling = view.drilling;
      if (drilling != null && drilling.issue == null) {
        e.connectionRowOrigin = view.point;
        e.commit(
          e.project.edit(e.selection, (part) {
            final layout = drilling.layouts[part.id]!;
            return layout.faces.isEmpty && layout.edges.isEmpty
                ? part
                : withDrillLayout(part, layout);
          }),
        );
      }
      return;
    }
    if (e.tool == Tool.ruler) {
      e.selectDimension(painted?.dimensionAt(pos));
      return;
    }
    if (e.partToPlace case final part?) {
      final anchor = pick(pos);
      if (anchor != null) {
        insertPart(part.copy(id: e.project.nextId, origin: anchor.point));
      }
      return;
    }
    if (e.tool == Tool.gap) {
      hover(pos);
      final target = e.faceHover?.beam;
      if (target == null) return;
      if (e.firstShelf == null) {
        e.firstShelf = target.id;
        e.message = context.strings.selectTheSecondShelf;
        e.refresh();
        return;
      }
      if (e.gapPreview == null) {
        e.message = context.strings.chooseParallelShelf;
        e.refresh();
        return;
      }
      final gap = e.gapPreview!;
      e.addDimension(gap);
      return;
    }
    if (e.pickingAlignmentSupport) {
      hover(pos);
      final anchor = e.hover;
      final target = anchor?.beam ?? e.faceHover?.beam.id;
      if (target != null) {
        e.chooseSupport(target);
        if (e.pickingAlignmentSupport) {
          hover(pos);
        } else {
          e.first = anchor;
          e.refresh();
        }
      }
      return;
    }
    hover(pos);
    if (e.tool == Tool.face) {
      final face = e.faceHover;
      if (face != null) e.setPlane(face.plane);
      return;
    }
    final a = e.hover;
    if (a == null) {
      e.message = e.tool == Tool.move || e.tool == Tool.align
          ? ''
          : context.strings.selectAnAnchorOnThePart;
      e.refresh();
      return;
    }
    if (e.first == null) {
      if (e.tool == Tool.align) {
        if (!e.selection.contains(a.beam)) e.chooseSupport(a.beam!);
        e.hasPlacementChoice = false;
        e.hoverAlignment = null;
        e.hover = null;
      }
      if (e.tool == Tool.move) {
        if (a.beam == null) return;
        if (!e.selection.contains(a.beam)) e.select(a.beam);
      }
      e.first = a;
      firstBoundaryDepthAxis = e.tool == Tool.measure && a.onWorkspace
          ? e.camera.orthographicDepthAxis
          : null;
      e.message = '';
      if (e.tool == Tool.beam) {
        e.sketch = beginSketch(a);
        if (e.sketch!.reference case final part?) {
          final units = e.displayUnit;
          e.message = context.strings.sketchEndHint(
            part.name,
            e.lengthInput.format(part.size.y),
            e.lengthInput.format(part.size.z),
            units.symbol,
          );
        }
      }
      e.refresh();
      return;
    }
    final start = measurementStart!,
        from = start.resolve(e.project),
        to = a.resolve(e.project);
    if (from.distanceTo(to) < .001 &&
        e.tool != Tool.move &&
        e.tool != Tool.align) {
      return;
    }
    switch (e.tool) {
      case Tool.move || Tool.align:
        final (source, target) = moveEndpoints(start, a);
        final next = moveToAnchors(source, target);
        e.setTool(Tool.select);
        e.commit(next);
      case Tool.beam:
        if (from.distanceTo(to) < 1) return;
        final beam = e.preview;
        if (beam == null) return;
        insertPart(beam);
      case Tool.measure:
        e.addDimension(Dimension(start, a));
      default:
        break;
    }
  }

  Future<void> handleTap(SerialTapUpDetails tap) async {
    final at = tap.localPosition;
    final kb = HardwareKeyboard.instance;
    if (kb.isAltPressed || kb.isShiftPressed || kb.isSpacePressed) {
      firstTapWithCommand = null;
      return;
    }
    final command = kb.isControlPressed || kb.isMetaPressed;
    if (tap.count == 1 || firstTapWithCommand != command) {
      selectionAtFirstTap = selectionAtPress;
      firstTapWithCommand = command;
      return;
    }
    firstTapWithCommand = null;
    if (command) {
      final label = sizeLabel(at), part = e.single;
      if (label == null || part == null) return;
      final index = label.key.index;
      if (part.locked(index)) {
        e.message = context.strings.dimensionLocked;
        e.refresh();
        return;
      }
      final value = await editDimensionLabel(
        context,
        part,
        label.key,
        label.value,
      );
      if (mounted &&
          value != null &&
          part.size[index] != value &&
          e.project.byId[part.id] == part) {
        e.commit(
          e.project.edit({
            part.id,
          }, (b) => b.copy(size: b.size.clone()..[index] = value)),
        );
      }
      return;
    }
    final partAtPointer = scene.hit(at)?.beam;
    if (partAtPointer == null) return;
    if (selectionAtFirstTap.length < 2 ||
        !selectionAtFirstTap.contains(partAtPointer.id) ||
        !e.selection.contains(partAtPointer.id)) {
      e.select(
        partAtPointer.id,
        individual:
            selectionAtFirstTap.length == 1 &&
            selectionAtFirstTap.contains(partAtPointer.id),
      );
    }
    final box = context.findRenderObject()! as RenderBox;
    await showPartProperties(
      context,
      e,
      box.localToGlobal(at),
      source: partDialogSource(partAtPointer),
    );
  }

  Beam newPart(Vector3 origin) {
    final id = e.project.nextId;
    return Beam(
      id,
      Beam.defaultName(id),
      origin,
      Vector3(300, StockSketch.defaultWidth, StockSketch.defaultThickness),
      e.plane.u,
      e.plane.v,
    );
  }

  Vector3? pointOnWorkPlane(Offset at) {
    final point = e.camera.onPlane(at, size, e.plane);
    return point == null ? null : e.plane.quantize(point, scene.input.stepMm);
  }

  void insertPart(Beam part) {
    e.tool = Tool.select;
    e.resetTransient();
    e.selection = {part.id};
    e.commit(e.project.copy(beams: [...e.project.beams, part]));
  }

  void addPartAt(Offset at) {
    final origin = pointOnWorkPlane(at);
    if (origin != null) insertPart(newPart(origin));
  }

  Future<void> addWithDimensions() async {
    if (down != null) return;
    final document = e.project;
    final at = hoverPosition ?? size.center(Offset.zero);
    final sketch = e.tool == Tool.beam ? e.sketch : null;
    final start = sketch == null ? null : e.first?.resolve(document);
    final draft =
        e.partToPlace ??
        (sketch != null && start != null
            ? e.preview ??
                  sketch.make(
                    document.nextId,
                    start,
                    start + sketch.plane.u * 300,
                  )
            : newPart(e.plane.origin));
    final box = context.findRenderObject()! as RenderBox;
    final preview = painted?.preview;
    final previewBounds = preview == null
        ? null
        : (Path()..addPolygon([
            for (final p in preview.corners) e.camera.project(p, size),
          ], true));
    final part = await editPartSize(
      context,
      e,
      draft,
      box.localToGlobal(at),
      creating: true,
      source: previewBounds == null
          ? null
          : DialogSource.of(
              context,
              previewBounds.getBounds().intersect(Offset.zero & size),
            ),
    );
    if (!mounted || !identical(document, e.project)) return;
    e.hoveredSize = e.focusedSize = null;
    if (part != null) {
      e.beginPlacing(part);
    } else {
      e.refresh();
    }
  }

  void start(PointerDownEvent ev) {
    FocusManager.instance.primaryFocus?.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    down = last = hoverPosition = ev.localPosition;
    orbitPivot = null;
    buttons = ev.buttons;
    dragged = false;
    before = null;
    moving = {};
    resizeEdge = null;
    resizeWorkspace = null;
    source = null;
    moveSnap = null;
    moveGuides = [];
    modifierClick = null;
    pressedFitting = null;
    fittingDragDocument = null;
    if (buttons == kPrimaryMouseButton &&
        !HardwareKeyboard.instance.isSpacePressed &&
        (e.tool == Tool.connection ||
            (e.tool == Tool.select &&
                HardwareKeyboard.instance.isAltPressed))) {
      final hit = inspectionKey.currentState?.pick(ev.localPosition);
      if (hit != null && (!_precisionConnection || hit == e.selectedFitting)) {
        pressedFitting = hit;
        fittingDragDocument = e.project;
        grabOffset =
            scene.camera.project(hit.position, size) - ev.localPosition;
        return;
      }
    }
    if (buttons != kPrimaryMouseButton || e.tool != Tool.select) return;
    selectionAtPress = e.selection;
    final part = e.single;
    if (part != null &&
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed) &&
        sizeLabel(down!) != null) {
      return;
    }
    final face = scene.hit(down!);
    final edge = shiftResize || face == null
        ? scene.edgeAt(down!, surface: face)
        : null;
    if (shiftResize && edge != null && canResizeEdge(edge)) {
      final anchor = e.camera.onPlane(down!, size, edge.face.plane);
      if (anchor != null) {
        resizeEdge = edge;
        before = e.project;
        modifierClick = edge.face.beam.id;
        final direction = edge.direction;
        dragPlane = WorkPlane(
          '',
          anchor,
          direction,
          e.camera.towardEye(anchor).cross(direction).normalized(),
        );
        stop = firstContact(
          edge.face.beam,
          edge.axis,
          edge.positive,
          scene.project.beams,
        );
        if (before!.workspaceSize case final room?) {
          final face = faceCorners[edge.axis * 2 + (edge.positive ? 1 : 0)];
          resizeWorkspace = WorkspaceSnap(
            room,
            face.map(edge.face.beam.corner),
          );
        }
        e.refresh();
        return;
      }
    }
    final alt = HardwareKeyboard.instance.isAltPressed;
    final snapped = e.snap ? scene.snap(down!, mode: e.snapMode) : null;
    int? id = face?.beam.id ?? edge?.face.beam.id ?? snapped?.beam;
    if (alt && face != null) {
      final hits = <int>{
        for (final f in scene.faces.reversed)
          if (f.path.contains(down!)) f.beam.id,
      }.toList();
      id = hits[(hits.indexOf(e.single?.id ?? -1) + 1) % hits.length];
    }
    final multi = HardwareKeyboard.instance.isShiftPressed;
    if (multi && alt) {
      e.select(id, multi: true, individual: true);
      return;
    }
    if (id != null &&
        (multi ||
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed)) {
      modifierClick = id;
    } else if (id == null || !e.selection.contains(id) || alt) {
      e.select(id, individual: alt);
    }
    if (id == null || multi) return;
    before = e.project;
    moving = e.selection.contains(id)
        ? {...e.selection}
        : e.project.visibleGeometry.assembly(id);
    source = snapped != null && moving.contains(snapped.beam) ? snapped : null;
    final hitPoint = face == null
        ? null
        : e.camera.onPlane(down!, size, face.plane);
    source ??= Anchor(hitPoint ?? e.project.byId[id]!.origin);
  }

  void translate(Offset pos) {
    final initial = before!, anchor = source!.resolve(initial);
    final plane = e.plane.through(anchor);
    final target = e.camera.project(anchor, size) + pos - down!;
    final point = e.camera.onPlane(target, size, plane);
    if (point == null) return;
    final free = plane.quantize(point, scene.input.stepMm) - anchor;
    var delta = free;
    moveGuides = [];
    e.hover = null;
    e.message = '';
    if (e.movementSnapping) {
      final snap = moveSnap!.apply(point - anchor, free, e.camera);
      delta = snap.delta;
      moveGuides = snap.guides;
      if (e.snap &&
          source!.beam != null &&
          (moveGuides.isEmpty || e.snapMode != SnapMode.auto)) {
        final hit = scene.snap(target, exclude: moving, mode: e.snapMode);
        if (hit != null) {
          delta = hit.point - anchor;
          e.hover = hit;
          moveGuides = [];
        }
      }
      final limited = moveSnap!.constrain(
        delta,
        planeNormal: e.hover == null ? plane.normal : null,
      );
      if ((limited - delta).length2 > 1e-14) {
        moveGuides = [];
        moveSnap!.release();
        e.hover = null;
      }
      delta = limited;
      final gap = moveGuides.map((g) => g.gap).nonNulls.firstOrNull;
      if (gap != null) {
        e.message = context.strings.equalGapValue(
          e.lengthInput.format(gap),
          e.displayUnit.symbol,
        );
      } else if (moveGuides.isNotEmpty) {
        e.message = context.strings.edgeAligned;
      }
    } else {
      moveSnap!.moveFreely(delta);
    }
    e.project = delta.length2 < 1e-14 ? initial : initial.move(moving, delta);
  }

  Vector3 pivotAt(Offset position) {
    if (e.selectedFitting case final fitting?) return fitting.position;
    if (e.placingConnections) return e.selectedContact!.center;
    final face = scene.hit(position);
    if (face != null) {
      final point = e.camera.onPlane(position, size, face.plane);
      if (point != null) return point;
    }
    if (e.selection.isEmpty) {
      return e.framedProject.partBounds?.center ?? e.camera.target.clone();
    }
    return Bounds3.points(e.selected.expand((b) => b.corners)).center;
  }

  void move(PointerMoveEvent ev) {
    if (down == null) return;
    final pos = ev.localPosition, delta = pos - last!;
    last = pos;
    hoverPosition = (Offset.zero & size).contains(pos) ? pos : null;
    if (!dragged &&
        (pos - down!).distance < (buttons == kSecondaryMouseButton ? 5 : 3)) {
      return;
    }
    final starting = !dragged;
    dragged = true;
    if (pressedFitting case final fitting?) {
      if (starting &&
          identical(fittingDragDocument, e.project) &&
          e.selectedFitting != fitting) {
        final previous = e.camera.copy();
        e.inspectConnection(fitting);
        e.camera = previous;
        e.fitRequested = false;
      }
      e.refresh();
      return;
    }
    if (buttons == kSecondaryMouseButton) {
      orbitPivot ??= pivotAt(down!);
      e.orbit(delta, orbitPivot!);
      e.refresh();
      return;
    }
    if (buttons == kMiddleMouseButton ||
        (buttons == kPrimaryMouseButton &&
            HardwareKeyboard.instance.isSpacePressed)) {
      e.camera.pan += delta;
      e.refresh();
      return;
    }
    if (e.partToPlace != null) {
      e.refresh();
      return;
    }
    if (e.tool != Tool.select || before == null) return;
    if (resizeEdge case final edge?) {
      if (modifierClick != null && e.single?.id != edge.face.beam.id) {
        e.select(edge.face.beam.id);
      }
      modifierClick = null;
      stretch(edge, pos);
    } else if (source != null) {
      if (modifierClick != null && !e.selection.contains(modifierClick)) {
        e.select(modifierClick);
      }
      modifierClick = null;
      moveSnap ??= MoveSnap(before!.visibleGeometry, moving, e.plane);
      translate(pos);
    }
    e.refresh();
  }

  void finish(PointerUpEvent ev) {
    if (pressedFitting case final fitting?) {
      final move = _fittingDragAt(
        (Offset.zero & size).contains(ev.localPosition)
            ? ev.localPosition
            : null,
      )?.move;
      pressedFitting = null;
      fittingDragDocument = null;
      if (!dragged && down != null) e.inspectConnection(fitting);
      if (move != null) e.applyFittingMove(move);
      down = null;
      e.refresh();
      return;
    }
    if (down != null && !dragged && buttons == kSecondaryMouseButton) {
      final at = ev.localPosition;
      if (e.placingConnections) {
        if (_precisionConnection) {
          final view = _ConnectionPlacement(scene, e.selectedContact!, e, at);
          final point = view.pick(at, choosingDatum: true);
          if (point != null) e.connectionDatum = point;
        }
        down = null;
        e.refresh();
        return;
      }
      final hit = scene.hit(at);
      unawaited(
        showDrawingMenu(
          context,
          e,
          ev.position,
          partId: hit?.beam.id,
          source: partDialogSource(hit?.beam),
          facePlane: hit?.plane,
          end: switch (hit?.face) {
            0 => false,
            1 => true,
            _ => null,
          },
          addHere: () => addPartAt(at),
        ),
      );
    } else if (!dragged && modifierClick != null) {
      e.select(modifierClick, multi: true);
    } else if (!dragged &&
        buttons == kPrimaryMouseButton &&
        e.tool == Tool.rotate &&
        e.selection.isNotEmpty) {
      final pivot = Bounds3.points(e.selected.expand((b) => b.corners)).center;
      final dial = RotationDial.project(
        e.camera,
        size,
        pivot,
        e.rotationBasis[e.rotationAxis],
      );
      final sign = dial.hit(ev.localPosition);
      if (sign != null) e.setAngle(e.angle + sign * 90);
    } else if (!dragged &&
        buttons == kPrimaryMouseButton &&
        e.tool != Tool.select &&
        e.tool != Tool.rotate) {
      clickTool(ev.localPosition);
    } else if (dragged && before != null && !identical(e.project, before)) {
      e.commit(e.project, before: before);
    }
    if (before != null && dragged) {
      e.hover = null;
      e.message = '';
    }
    down = null;
    before = null;
    resizeEdge = null;
    resizeWorkspace = null;
    moveSnap = null;
    moveGuides = [];
    modifierClick = null;
    moving = {};
    e.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final motion = e.doorSwing;
    if (motion != null &&
        e.tool == Tool.select &&
        identical(e.project, motion.to) &&
        !MediaQuery.disableAnimationsOf(context)) {
      return TweenAnimationBuilder<double>(
        key: ObjectKey(motion.to),
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeInOut,
        builder: (_, t, _) => _viewport(0, doorFrame: motion.frame, swing: t),
        onEnd: () {
          if (e.doorSwing == motion) e.doorSwing = null;
        },
      );
    }
    if (e.tool != Tool.rotate || e.selection.isEmpty) return _viewport(0);
    if (MediaQuery.disableAnimationsOf(context)) return _viewport(e.angle);
    return TweenAnimationBuilder<double>(
      key: ValueKey((
        e.project,
        e.rotationAxis,
        e.localRotation,
        Object.hashAllUnordered(e.selection),
      )),
      tween: Tween(begin: e.rotationDegrees, end: e.rotationDegrees),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeInOut,
      builder: (_, degrees, _) => _viewport(degrees),
    );
  }

  Widget _viewport(
    double previewAngle, {
    Project Function(double)? doorFrame,
    double swing = 1,
  }) {
    return LayoutBuilder(
      builder: (context, box) {
        size = box.biggest;
        final contact = e.placingConnections ? e.selectedContact : null;
        if (e.fitRequested) {
          if (contact == null) {
            e.camera.fit(e.framedProject, size);
          } else {
            e.camera.fitPoints(contact.overlap, size);
            e.camera.target = (e.selectedFitting?.position ?? contact.center)
                .clone();
            e.camera.pan = Offset.zero;
          }
          e.fitRequested = false;
        }
        final c = e.camera;
        final positionPreview = e.positionPreview;
        final sig = (
          e.project,
          positionPreview,
          e.lengthInput,
          e.tool,
          contact,
          e.referenceId,
          e.alignment,
          e.alignThickness,
          e.manualOffset,
          e.rotationAxis,
          e.localRotation,
          previewAngle,
          swing,
          e.tool == Tool.rotate ? Object.hashAll(e.selection) : 0,
          c.yaw,
          c.perspective,
          c.eyeDistance,
          c.pitch,
          c.scale,
          c.pan,
          c.target.x,
          c.target.y,
          c.target.z,
          size,
        );
        final sceneChanged = signature != sig;
        if (sceneChanged) {
          var document = e.tool == Tool.rotate
              ? e.rotationPreview(previewAngle)
              : e.project;
          if (doorFrame != null && swing < 1) document = doorFrame(swing);
          if (positionPreview != null) document = positionPreview;
          if (contact != null) {
            document = Project(document.name, [contact.part, contact.mate]);
          }
          cached = Scene(document, c, size, input: e.lengthInput);
          signature = sig;
        }
        if (sceneChanged && e.tool == Tool.measure && hoverPosition != null) {
          e.hover = measurePoint(hoverPosition!);
        }
        final placement = e.previewPlacement, option = e.visibleAlignment;
        final partToPlace = e.partToPlace;
        final anchor = partToPlace != null && hoverPosition != null
            ? pick(hoverPosition!)
            : null;
        final feedback = selectionFeedback();
        final drag = _fittingDragAt(hoverPosition);
        final connection =
            drag ??
            (contact != null
                ? _ConnectionPlacement(
                    scene,
                    contact,
                    e,
                    dragged && down != null ||
                            feedback.cursor == SystemMouseCursors.click ||
                            feedback.cursor == SystemMouseCursors.grab
                        ? null
                        : hoverPosition,
                    inspected: e.selectedFitting,
                  )
                : null);
        final drawing = MouseRegion(
          cursor: feedback.cursor,
          onEnter: (ev) {
            hoverPosition = ev.localPosition;
            if (e.tool == Tool.measure || e.tool == Tool.connection) {
              hover(ev.localPosition);
            } else if (e.tool == Tool.select || e.partToPlace != null) {
              e.refresh();
            }
          },
          onHover: (ev) => hover(ev.localPosition),
          onExit: (_) {
            hoverPosition = null;
            e.hover = null;
            e.preview = null;
            e.faceHover = null;
            e.refresh();
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: start,
            onPointerMove: move,
            onPointerUp: finish,
            onPointerCancel: (_) {
              resizeEdge = null;
              resizeWorkspace = null;
              moveSnap = null;
              moveGuides = [];
              modifierClick = null;
              pressedFitting = null;
              fittingDragDocument = null;
              e.hover = null;
              e.message = '';
              if (before != null) {
                e.project = before!;
              }
              before = null;
              down = null;
              e.refresh();
            },
            onPointerSignal: (ev) {
              if (ev is PointerScrollEvent) {
                if (HardwareKeyboard.instance.isControlPressed ||
                    HardwareKeyboard.instance.isMetaPressed) {
                  e.camera.zoom(
                    math.exp(-ev.scrollDelta.dy.clamp(-400, 400) * .0035),
                    ev.localPosition,
                    size,
                  );
                } else {
                  e.camera.pan -= ev.scrollDelta;
                }
                e.refresh();
              }
            },
            onPointerPanZoomStart: (_) {
              orbitPivot = null;
              pinchScale = 1;
            },
            onPointerPanZoomUpdate: (ev) {
              if (HardwareKeyboard.instance.isControlPressed ||
                  HardwareKeyboard.instance.isMetaPressed) {
                e.camera.zoom(
                  math.exp(ev.panDelta.dy.clamp(-400, 400) * .008),
                  ev.localPosition,
                  size,
                );
              } else if (HardwareKeyboard.instance.isAltPressed) {
                orbitPivot ??= pivotAt(ev.localPosition);
                e.orbit(ev.panDelta, orbitPivot!);
              } else {
                e.camera.pan += ev.panDelta;
              }
              e.camera.zoom(ev.scale / pinchScale, ev.localPosition, size);
              pinchScale = ev.scale;
              e.refresh();
            },
            child: RawGestureDetector(
              gestures: {
                if (e.tool == Tool.select)
                  SerialTapGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        SerialTapGestureRecognizer
                      >(
                        () => SerialTapGestureRecognizer(
                          allowedButtonsFilter: (buttons) =>
                              buttons == kPrimaryButton,
                        ),
                        (recognizer) => recognizer.onSerialTapUp = handleTap,
                      ),
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: GridPainter(
                        camera: c,
                        project: e.project,
                        plane: e.plane,
                        visibility: e.gridVisibility,
                        colors: context.colors,
                      ),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      key: const Key('drawing'),
                      size: size,
                      painter: painted = DrawingPainter(
                        colors: context.colors,
                        scene: scene,
                        hiddenOutlines: contact == null && e.showHiddenOutlines
                            ? e.project.beams.where((b) => b.hidden)
                            : const [],
                        selection: contact == null ? e.selection : const {},
                        selectedDimension: e.selectedDimension,
                        referenceId: e.firstShelf,
                        alignmentSupport: e.alignmentSupport,
                        gapPreview: e.gapPreview,
                        first: measurementStart,
                        hover: anchor ?? e.hover,
                        preview: anchor != null
                            ? partToPlace!.copy(origin: anchor.point)
                            : placement != null && option != null
                            ? placement.placed(option, e.manualOffset)
                            : e.preview,
                        previewColor: option == null
                            ? context.colors.accent
                            : context.colors.diagramColor(
                                alignmentColors[option]!,
                              ),
                        activeFace: e.faceHover,
                        rulerTarget:
                            e.tool == Tool.measure &&
                                e.hover == rulerTarget?.anchor
                            ? rulerTarget
                            : null,
                        showRise: raising,
                        dimensionsVisible:
                            contact == null && e.dimensionsVisible,
                        showAllStockSizes: e.rulerActive,
                        dimensions:
                            e.rulerActive ||
                            (e.tool != Tool.rotate ||
                                    e.highlightedSize != null) &&
                                moveGuides.isEmpty,
                        overlaps: contact != null
                            ? const {}
                            : e.tool == Tool.rotate || e.tool == Tool.align
                            ? scene.project.overlaps
                            : e.overlaps,
                        moveHighlight: feedback.move,
                        resizePart: feedback.resize,
                        activeEdge: feedback.edge,
                        edgePointer: hoverPosition,
                        original: e.tool == Tool.rotate ? e.project : null,
                        rotationAxis: e.rotationAxis,
                        rotationBasis: e.rotationBasis,
                        localRotation: e.localRotation && e.single != null,
                        highlightedSize: e.highlightedSize,
                        positionGuide: e.positionGuide,
                        moveGuides: moveGuides,
                        angle: previewAngle,
                      ),
                    ),
                  ),
                  if (connection != null)
                    IgnorePointer(
                      child: CustomPaint(
                        painter: _ConnectionScalePainter(
                          connection,
                          context.colors,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            ConnectionInspection(
              key: inspectionKey,
              selected: e.selectedFitting,
              translation: drag?.move?.delta,
              invalid: drag?.issue != null,
              scene: scene,
              showAll: e.connectionsHighlighted,
              project: e.project,
              child: drawing,
            ),
            if (connection != null)
              Builder(
                builder: (_) {
                  final conflicts = drag != null || e.selectedFitting == null
                      ? connection.conflicts
                      : e.blockedFittingMove?.collisions;
                  if (conflicts == null ||
                      !conflicts.values.any((v) => v.isNotEmpty)) {
                    return const SizedBox.shrink();
                  }
                  return IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('connection-collisions'),
                      painter: _ConnectionCollisionPainter(
                        scene,
                        conflicts,
                        context.colors.danger,
                      ),
                    ),
                  );
                },
              ),
            if (connection != null)
              IgnorePointer(
                child: CustomPaint(
                  painter: _ConnectionDimensionPainter(
                    connection,
                    context.colors,
                    DefaultTextStyle.of(context).style,
                    () => inspectionKey.currentState?.labelBounds,
                  ),
                ),
              ),
            ViewCube(scene, e.setView),
            if (e.tool == Tool.connection)
              Positioned(
                left: 10,
                top: 9,
                right: 78,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _ConnectionModeBar(
                    e,
                    widget.connectionInspectorVisible,
                    moving: drag != null,
                  ),
                ),
              ),
            Positioned(
              left: 14,
              right: 12,
              bottom: 13,
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                verticalDirection: VerticalDirection.up,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IgnorePointer(child: widget.axes),
                  if (drag != null)
                    IgnorePointer(child: _ConnectionReadout(drag))
                  else if (e.selectedFitting case final fitting?) ...[
                    if (!widget.connectionInspectorVisible)
                      _SelectedConnectionActions(e, fitting, connection),
                  ] else if (connection != null)
                    IgnorePointer(child: _ConnectionReadout(connection)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

extension on HardwareKeyboard {
  bool get isSpacePressed => isLogicalKeyPressed(LogicalKeyboardKey.space);
}
