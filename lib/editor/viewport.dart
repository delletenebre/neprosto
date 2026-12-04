import '../l10n/strings.dart';
import 'palette.dart';

import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart'
    show PhosphorIconsRegular;

import 'assembly.dart';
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
import 'part_drag.dart';
import 'part_menu.dart';
import 'platform_ui.dart';
import 'scene.dart';
import 'stock_sketch.dart';
import 'size_dialog.dart';
import 'stock_axis.dart';
import 'step.dart';
import 'view_cube.dart';

part 'connection_placement.dart';
part 'move_gap_input.dart';

class _PartPlacementDrag {
  final Project project;
  final Beam draft, base;
  final WorkPlane plane;
  late final MoveSnap snap = MoveSnap(
    project.copy(beams: [...project.visibleGeometry.beams, base]),
    {base.id},
    plane,
    clock: GestureBinding.instance.samplingClock.stopwatch(),
  );
  (Vector3, bool, bool)? lastTarget;
  late Beam preview;

  _PartPlacementDrag(this.project, this.draft, this.plane, Vector3 origin)
    : base = draft.copy(id: project.nextId, origin: origin);

  Beam update(
    Vector3 point,
    Camera camera, {
    required bool sticky,
    required bool anchored,
  }) {
    final target = (point, sticky, anchored);
    if (lastTarget == target) return preview;
    lastTarget = target;
    var delta = point - base.origin;
    final pointer = delta;
    if (sticky) {
      if (!anchored && snap.contactGap != null) {
        delta = snap.apply(delta, delta, camera).delta;
      }
      delta = snap.constrain(
        delta,
        camera,
        planeNormal: plane.normal,
        pointerDelta: pointer,
      );
    } else {
      snap.moveFreely(delta);
    }
    return preview = base.copy(origin: base.origin + delta);
  }
}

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
  int? measurementAxis;
  ({Dimension dimension, DimensionEndpoint? endpoint})? pressedDimension;
  bool get _canvasSelection => e.tool == Tool.select || e.tool == Tool.ruler;

  ({Dimension dimension, DimensionEndpoint? endpoint})? _dimensionHit(
    Offset pos,
  ) {
    final keys = HardwareKeyboard.instance;
    if (!e.dimensionsVisible ||
        keys.isSpacePressed ||
        !e.dimensionTabHeld &&
            (keys.isAltPressed ||
                keys.isShiftPressed ||
                keys.isControlPressed ||
                keys.isMetaPressed)) {
      return null;
    }
    final drawing = painted;
    final endpoint = drawing?.dimensionEndpointAt(pos);
    final dimension = endpoint == null
        ? drawing?.dimensionAt(pos)
        : drawing?.selectedDimension;
    return dimension == null
        ? null
        : (dimension: dimension, endpoint: endpoint);
  }

  MapEntry<StockAxis, Rect>? sizeLabel(Offset pos) {
    final drawing = painted;
    if (drawing == null || drawing.selection.singleOrNull != e.single?.id) {
      return null;
    }
    return drawing.stockLabels.entries
        .where((item) => item.value.inflate(2).contains(pos))
        .firstOrNull;
  }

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
  PartDrag? partDrag;
  ({Project document, Set<int> parts, MoveRulerReference ref})? lastRuler;
  SceneFace? grabbedFace;
  WorkPlane? moveToolPlane;
  MoveSnap? moveSnap;
  _PartPlacementDrag? _partPlacement;
  _GapInput? _gapInput;
  List<MoveGuide> moveGuides = [];
  ({int id, bool individual})? modifierClick;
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
    if (_gapInput != null) {
      if (!command || ev is! KeyDownEvent) return false;
      _cancelGapInput();
    }
    final shift =
        key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight;
    final alt =
        key == LogicalKeyboardKey.altLeft || key == LogicalKeyboardKey.altRight;
    if ((alt || shift && HardwareKeyboard.instance.isAltPressed) &&
        canEnterGap) {
      e.refresh();
      return false;
    }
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
        (e.tool == Tool.beam && (e.first != null || e.partToPlace != null) ||
            e.pickingRulerPoint &&
                (e.first != null || e.editedDimensionEndpoint != null)) &&
        hoverPosition != null &&
        ModalRoute.of(context)?.isCurrent == true) {
      hover(hoverPosition!);
      return false;
    }
    if ((command ||
            shift ||
            key == LogicalKeyboardKey.altLeft ||
            key == LogicalKeyboardKey.altRight ||
            key == LogicalKeyboardKey.space) &&
        _canvasSelection &&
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
    } else if ((e.pickingRulerPoint || e.tool == Tool.move) &&
        hoverPosition != null) {
      hover(hoverPosition!);
    }
    return false;
  }

  ResizeEdge? resizeEdge;
  int? resizeGroup;
  WorkPlane? dragPlane;
  Contact? stop;
  MoveSnap? resizeSnap;

  bool get shiftResize =>
      HardwareKeyboard.instance.isShiftPressed &&
      !HardwareKeyboard.instance.isSpacePressed &&
      !HardwareKeyboard.instance.isAltPressed;

  bool get _groupMemberModifier {
    final keys = HardwareKeyboard.instance;
    return !keys.isShiftPressed &&
        !keys.isSpacePressed &&
        !keys.isAltPressed &&
        (keys.isMetaPressed || keys.isControlPressed);
  }

  bool get _inspectGroupMember =>
      e.tool == Tool.select && down == null && _groupMemberModifier;

  bool canResizePart(Beam part) =>
      e.selection.isEmpty ? part.group == null : e.single?.id == part.id;

  bool canResizeEdge(ResizeEdge edge) =>
      canResizePart(edge.face.beam) && edge.canResize(e.camera);

  int? _groupToResize(Offset? pos) {
    if (e.selection.isNotEmpty || pos == null) return e.selectedGroup;
    final part =
        (scene.hit(pos) ?? scene.edgeAt(pos, surface: null)?.face)?.beam;
    if (part == null || e.project.assembly(part.id).length < 2) return null;
    return part.group;
  }

  List<SceneFace> _groupResizeFaces(int? group) {
    if (group == null) return const [];
    final members = e.project.groupMembers(group).toList();
    if (members.isEmpty) return const [];
    final bounds = Bounds3.points(members.expand((b) => b.corners));
    var locks = 0;
    for (var i = 0; i < 3; i++) {
      if (!canResizeAssembly(members, axis(i))) locks |= 1 << i;
    }
    final box = Beam(
      0,
      '',
      bounds.low,
      bounds.high - bounds.low,
      axis(0),
      axis(1),
      locks: locks,
    );
    return scene.boxFaces(box).toList();
  }

  ResizeEdge? _groupResizeEdge(Offset pos, List<SceneFace> faces) {
    final surface = faces.where((face) => face.path.contains(pos)).firstOrNull;
    final edge = scene.edgeAt(pos, surface: surface, candidates: faces);
    return edge != null && edge.canResize(e.camera) ? edge : null;
  }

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
  selectionFeedback(List<SceneFace> groupFaces) {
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
        !e.pickingPocketFace &&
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
    if (!_canvasSelection || e.editedDimensionEndpoint != null) {
      return (
        move: const {},
        resize: null,
        edge: null,
        cursor: SystemMouseCursors.precise,
      );
    }
    if (down != null) {
      final edge = resizeEdge;
      if (edge != null && resizeGroup != null) {
        final face = groupFaces
            .where((f) => f.face == edge.face.face)
            .firstOrNull;
        return (
          move: const {},
          resize: null,
          edge: face == null ? null : ResizeEdge(face, edge.index),
          cursor: resizeCursor(edge),
        );
      }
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
    if (pos != null && _dimensionHit(pos) != null) {
      return (
        move: const {},
        resize: null,
        edge: null,
        cursor: SystemMouseCursors.click,
      );
    }
    if (groupFaces.isNotEmpty) {
      final edge = pos == null ? null : _groupResizeEdge(pos, groupFaces);
      return (
        move: const {},
        resize: null,
        edge: edge,
        cursor: edge == null ? SystemMouseCursors.basic : resizeCursor(edge),
      );
    }
    final surface = pos == null ? null : scene.hit(pos);
    final edge = pos != null && (shiftResize || surface == null)
        ? scene.edgeAt(pos, surface: surface)
        : null;
    final part = surface?.beam ?? edge?.face.beam;
    if (!shiftResize) {
      if (part == null) return idle;
      final ids = _inspectGroupMember && part.group != null
          ? {part.id}
          : e.selection.contains(part.id)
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
    final extent = part.size[dim];
    ({Project project, double change, String? error}) resize(double change) {
      if (resizeGroup case final group?) {
        final result = resizeAssembly(
          initial,
          initial.groupMembers(group).map((b) => b.id).toSet(),
          edge.direction,
          extent + change,
          displayUnit: e.displayUnit,
        );
        return (
          project: result.project,
          change: identical(result.project, initial) ? 0 : change,
          error: result.error,
        );
      }
      final resized = resizeEnd(part, dim, edge.positive, change, stop: stop);
      final actual = resized.size[dim] - extent;
      return (
        project: actual == 0
            ? initial
            : initial.edit({part.id}, (_) => resized),
        change: actual,
        error: null,
      );
    }

    final stepped = e.step.round(extent + travel, e.displayUnit) - extent;
    ({Project project, double change, String? error})? aligned;
    moveGuides = [];
    final snapping = resizeSnap!;
    if (e.resizeSnapping) {
      final direction = edge.direction;
      final limit = stop?.travel ?? double.infinity;
      final snap = snapping.apply(
        direction * travel,
        direction * stepped,
        e.camera,
        maxTravel: limit,
      );
      final snapped = snap.delta.dot(direction);
      if (snap.guides.isNotEmpty && snapped <= limit + 1e-7) {
        final target = resize(math.min(snapped, limit));
        if (target.error == null && (target.change - snapped).abs() < 1e-7) {
          aligned = target;
          moveGuides = snap.guides;
        }
      }
    }
    if (aligned == null) snapping.release();
    final result = aligned ?? resize(stepped);
    final guide = moveGuides.firstOrNull;
    e.project = result.project;
    e.message =
        result.error ??
        (guide?.onWorkspace == true
            ? context.strings.projectBounds
            : stop != null && result.change >= stop!.travel - 1e-7
            ? context.strings.stop(initial.byId[stop!.obstacle]!.name)
            : guide == null
            ? ''
            : context.strings.edgeAligned);
  }

  bool dragged = false;
  ({StockSketch sketch, bool pickedStart})? sketchDrag;
  double pinchScale = 1;

  ({Beam preview, Anchor? anchor})? placementAt(Offset at, Beam draft) {
    final sticky = e.movementSnapping;
    var drag = _partPlacement;
    if (drag?.draft != draft ||
        drag?.project != e.project ||
        drag?.plane != e.plane) {
      drag = null;
    }
    if (drag != null && _gapInput?.move == drag.snap) {
      return (preview: drag.preview, anchor: null);
    }
    var anchor = sticky && e.snap ? scene.snap(at, mode: e.snapMode) : null;
    var plane = e.plane;
    if (sticky &&
        drag != null &&
        (drag.snap.onContact || drag.snap.directionLocked)) {
      plane = plane.through(drag.preview.origin);
      if (drag.snap.directionLocked ||
          (anchor != null &&
              (anchor.point - plane.origin).dot(plane.normal).abs() > 1e-7)) {
        anchor = null;
      }
    }
    final point = anchor?.point ?? pointOnWorkPlane(at, plane);
    if (point == null) return null;
    drag ??= _partPlacement = _PartPlacementDrag(
      e.project,
      draft,
      e.plane,
      point,
    );
    final preview = drag.update(
      point,
      e.camera,
      sticky: sticky,
      anchored: anchor != null,
    );
    return (
      preview: preview,
      anchor: preview.origin.distanceToSquared(point) < 1e-10 ? anchor : null,
    );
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
    if (first != null && !e.movementSnapping) {
      final point = pointOnWorkPlane(
        at,
        moveToolPlane ?? e.plane.through(first.resolve(e.project)),
      );
      return point == null ? null : Anchor(point);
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
    final point = pointOnWorkPlane(
      at,
      moveToolPlane ?? e.plane.through(first.resolve(e.project)),
    );
    return point == null ? null : Anchor(point);
  }

  (Anchor, Anchor) moveEndpoints(Anchor first, Anchor second) =>
      e.selection.contains(first.beam) ? (first, second) : (second, first);

  Project moveToAnchors(Anchor from, Anchor to) =>
      mate(e.project, e.selection, from, to);

  void hover(Offset pos) {
    hoverPosition = pos;
    if (e.pickingPocketFace) {
      e.faceHover = _pocketFaceAt(pos);
      e.refresh();
      return;
    }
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
    if (e.editedDimensionEndpoint != null) {
      _updateDimensionAnchorHover(pos);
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
    final isMove = e.tool == Tool.move || e.tool == Tool.align;
    e.faceHover = e.tool == Tool.face || e.tool == Tool.beam && e.first == null
        ? scene.hit(pos)
        : null;
    e.hover = switch (e.tool) {
      Tool.connection || Tool.face || Tool.rotate || Tool.gap => null,
      Tool.select || Tool.ruler => null,
      Tool.measure => measurePoint(pos, e.first),
      Tool.beam => beamPoint(pos),
      Tool.move || Tool.align => movePoint(pos),
    };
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
          fitSection:
              HardwareKeyboard.instance.isShiftPressed ||
              e.hover!.beam != null && e.hover!.beam != e.first!.beam,
        );
      } else if (isMove && e.selection.isNotEmpty) {
        final (from, to) = moveEndpoints(e.first!, e.hover!);
        e.preview = moveToAnchors(from, to).byId[from.beam];
      }
    }
    e.refresh();
  }

  SceneFace? _pocketFaceAt(Offset at) {
    final face = scene.hit(at);
    if (face == null ||
        !face.isOuterFace ||
        e.pocketFaceFor(face.beam.id, face.face) == null) {
      return null;
    }
    return face;
  }

  Anchor? beamPoint(Offset pos) {
    final sketch = e.sketch;
    final Anchor? hit;
    if (e.snap && e.snapMode == SnapMode.auto) {
      hit = scene.partTarget(pos, scene.hit(pos), true, e.snapMode)?.anchor;
    } else {
      hit = e.snap ? scene.snap(pos, mode: e.snapMode) : null;
    }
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
    if (sketch != null && HardwareKeyboard.instance.isShiftPressed) {
      final useFace =
          e.snapMode == SnapMode.auto || e.snapMode == SnapMode.surface;
      return sketch.axisEnd(
        e.camera,
        size,
        pos,
        hit,
        useFace ? scene.project.byId[hit?.beam] : null,
      );
    }
    if (hit != null) return hit;
    final face = e.faceHover;
    if (sketch == null && face != null) {
      final anchor = facePoint(pos, face);
      if (anchor != null) return anchor;
    }
    final point = pointOnWorkPlane(pos, sketch?.plane ?? e.plane);
    return point == null ? null : Anchor(point);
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

  Anchor? measurePoint(Offset pos, Anchor? first, {int? projectionAxis}) {
    final start = first?.resolve(e.project);
    final plane = start == null || e.camera.orthographicDepthAxis == null
        ? e.plane
        : e.plane.through(start);
    rulerTarget = scene.rulerTarget(
      pos,
      sticky: e.rulerSnapping,
      mode: e.snapMode,
      planeOrigin: plane.origin,
    );
    final anchor = rulerTarget?.anchor;
    measurementAxis = null;
    if (start != null && HardwareKeyboard.instance.isShiftPressed) {
      final projected = e.camera.pointOnNearestAxis(
        pos,
        size,
        start,
        projectionAxis == null
            ? [axis(0), axis(1), axis(2)]
            : [axis(projectionAxis)],
      );
      if (projected != null) {
        final index = projectionAxis ?? projected.index;
        measurementAxis = index;
        if (anchor != null) return anchor;
        final direction = axis(index);
        final workPlane = e.plane;
        final normal = workPlane.normal, approach = direction.dot(normal);
        if (e.rulerSnapping && approach.abs() > 1e-6) {
          final onGrid =
              start +
              direction * ((workPlane.origin - start).dot(normal) / approach);
          if ((e.camera.project(onGrid, size) - pos).distance < 8) {
            return Anchor(onGrid);
          }
        }
        final travel = scene.input.round(projected.point[index] - start[index]);
        return Anchor(start + direction * travel);
      }
    }
    if (anchor != null) return anchor;
    final point = e.camera.onPlane(pos, size, plane);
    return point == null
        ? null
        : Anchor(plane.quantize(point, scene.input.stepMm));
  }

  void _updateDimensionAnchorHover(Offset pos) {
    final dimension = e.selectedDimension!;
    e.message = '';
    if (dimension.clearance) {
      e.faceHover = scene.hit(pos);
      return;
    }
    final fixed = e.editedDimensionEndpoint == DimensionEndpoint.first
        ? dimension.b
        : dimension.a;
    e.hover = measurePoint(
      pos,
      fixed,
      projectionAxis: dimension.projectionAxis,
    );
  }

  Dimension? get _dimensionAnchorPreview {
    final dimension = e.selectedDimension;
    final endpoint = e.editedDimensionEndpoint;
    if (dimension == null || endpoint == null) return null;
    final first = endpoint == DimensionEndpoint.first;
    final original = first ? dimension.a : dimension.b;
    Anchor? target;
    if (dimension.clearance) {
      final picked = e.faceHover?.beam;
      final fixed = e.project.byId[(first ? dimension.b : dimension.a).beam];
      if (picked == null || fixed == null) return null;
      final gap = first
          ? shelfClearance(picked, fixed, secondFace: dimension.b.face)
          : shelfClearance(fixed, picked, firstFace: dimension.a.face);
      if (gap == null) return null;
      target = first ? gap.a : gap.b;
      if (target.beam == original.beam && target.face == original.face) {
        return dimension;
      }
    } else {
      target = e.hover;
      if (target == null) return null;
      if (target.beam == original.beam &&
          target.corner == original.corner &&
          target.face == original.face &&
          target.local == original.local &&
          target.point == original.resolve(e.project)) {
        return dimension;
      }
    }
    final updated = first
        ? dimension.copy(a: target)
        : dimension.copy(b: target);
    final minimum = dimension.clearance ? 0 : .001;
    return updated.length(e.project) >= minimum ? updated : null;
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
      if (e.pickingPocketFace) {
        if (_pocketFaceAt(pos) case final face?) {
          e.selectPocketFace(face.beam.id, face.face);
        }
        return;
      }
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
      if (e.editedDimensionEndpoint != null) {
        _updateDimensionAnchorHover(pos);
        final updated = _dimensionAnchorPreview;
        if (updated != null) {
          e.finishDimensionAnchorEdit(updated);
        } else if (e.selectedDimension?.clearance == true) {
          e.message = context.strings.chooseParallelShelf;
        }
      } else {
        e.selectDimension(null);
      }
      return;
    }
    if (e.partToPlace case final part?) {
      final placed = placementAt(pos, part);
      if (placed != null) insertPart(placed.preview);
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
        moveToolPlane = PartDrag.grabPlane(
          camera: e.camera,
          grab: a.resolve(e.project),
          fixedPlane: e.automaticDragPlane ? null : e.plane,
          face: scene.hit(pos),
        );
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
        final dimension = Dimension(start, a, projectionAxis: measurementAxis);
        if (dimension.length(e.project) >= .001) e.addDimension(dimension);
      default:
        break;
    }
  }

  Future<void> handleTap(SerialTapUpDetails tap) async {
    final at = tap.localPosition;
    final kb = HardwareKeyboard.instance;
    if (e.tool != Tool.select ||
        kb.isAltPressed ||
        kb.isShiftPressed ||
        kb.isSpacePressed) {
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

  Vector3? pointOnWorkPlane(Offset at, [WorkPlane? plane]) {
    plane ??= e.plane;
    final point = e.camera.onPlane(at, size, plane);
    return point == null ? null : plane.quantize(point, scene.input.stepMm);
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

  bool _startResize(ResizeEdge edge, {int? group}) {
    final anchor = e.camera.onPlane(down!, size, edge.face.plane);
    if (anchor == null) return false;
    if (e.tool == Tool.ruler) e.setTool(Tool.select);
    final part = edge.face.beam, direction = edge.direction;
    resizeEdge = edge;
    resizeGroup = group;
    before = e.project;
    modifierClick = group == null ? (id: part.id, individual: false) : null;
    dragPlane = WorkPlane(
      '',
      anchor,
      direction,
      e.camera.towardEye(anchor).cross(direction).normalized(),
    );
    stop = group == null
        ? firstContact(part, edge.axis, edge.positive, scene.project.beams)
        : null;
    final ids = group == null
        ? {part.id}
        : {for (final member in before!.groupMembers(group)) member.id};
    resizeSnap = MoveSnap(scene.project, ids, dragPlane!, resizeEdge: edge);
    e.refresh();
    return true;
  }

  void start(PointerDownEvent ev) {
    if (_gapInput != null) _cancelGapInput();
    FocusManager.instance.primaryFocus?.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    down = last = hoverPosition = ev.localPosition;
    orbitPivot = null;
    buttons = ev.buttons;
    dragged = false;
    sketchDrag = null;
    before = null;
    moving = {};
    resizeEdge = null;
    resizeGroup = null;
    resizeSnap = null;
    source = null;
    partDrag = null;
    grabbedFace = null;
    moveSnap = null;
    moveGuides = [];
    modifierClick = null;
    pressedDimension = null;
    pressedFitting = null;
    fittingDragDocument = null;
    if (buttons == kPrimaryMouseButton &&
        !e.pickingPocketFace &&
        !HardwareKeyboard.instance.isSpacePressed &&
        (e.tool == Tool.connection ||
            (e.tool == Tool.select &&
                HardwareKeyboard.instance.isAltPressed))) {
      final hit = inspectionKey.currentState?.pick(ev.localPosition);
      if (hit != null && (!_precisionConnection || hit == e.selectedFitting)) {
        pressedFitting = hit;
        fittingDragDocument = e.project;
        final anchor = hit.kind == EdgeHoleKind.pocket
            ? hit.pocketEntryPoint(e.project)
            : hit.position;
        grabOffset = scene.camera.project(anchor, size) - ev.localPosition;
        return;
      }
    }
    if (buttons != kPrimaryMouseButton ||
        !_canvasSelection ||
        e.editedDimensionEndpoint != null) {
      return;
    }
    selectionAtPress = e.selection;
    pressedDimension = _dimensionHit(down!);
    if (pressedDimension != null) return;
    if (e.tool == Tool.ruler && HardwareKeyboard.instance.isSpacePressed) {
      return;
    }
    final part = e.single;
    if (e.tool == Tool.select &&
        part != null &&
        !shiftResize &&
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed) &&
        sizeLabel(down!) != null) {
      return;
    }
    final face = scene.hit(down!);
    final edge = shiftResize || face == null
        ? scene.edgeAt(down!, surface: face)
        : null;
    if (shiftResize) {
      final group = _groupToResize(down);
      if (group != null) {
        final groupEdge = _groupResizeEdge(down!, _groupResizeFaces(group));
        if (groupEdge != null && _startResize(groupEdge, group: group)) {
          if (e.selection.isEmpty) e.select((face ?? edge?.face)?.beam.id);
          return;
        }
      } else if (edge != null && canResizeEdge(edge) && _startResize(edge)) {
        return;
      }
    }
    final alt = HardwareKeyboard.instance.isAltPressed;
    final snapped = e.snap && face == null && edge == null
        ? scene.snap(down!, mode: e.snapMode)
        : null;
    int? id = face?.beam.id ?? edge?.face.beam.id ?? snapped?.beam;
    if (alt && face != null) {
      final hits = <int>{
        for (final f in scene.faces.reversed)
          if (f.path.contains(down!)) f.beam.id,
      }.toList();
      id = hits[(hits.indexOf(e.single?.id ?? -1) + 1) % hits.length];
    }
    if (e.tool == Tool.ruler) {
      if (id == null) return;
      e.setTool(Tool.select);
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
      modifierClick = (
        id: id,
        individual: _groupMemberModifier && e.project.byId[id]?.group != null,
      );
    } else if (id == null ||
        !e.selection.contains(id) ||
        e.individualSelection ||
        alt) {
      e.select(id, individual: alt);
    }
    if (id == null || multi) return;
    before = e.project;
    moving = e.selection.contains(id)
        ? {...e.selection}
        : e.project.visibleGeometry.assembly(id);
    grabbedFace = face?.beam.id == id ? face : edge?.face;
    if (grabbedFace?.beam.id != id) {
      grabbedFace = scene.faces.reversed
          .where((f) => f.beam.id == id && f.path.contains(down!))
          .firstOrNull;
    }
    final surface = grabbedFace?.plane;
    source = e.snap && e.movementSnapping
        ? snapped ??
              scene.snap(
                down!,
                only: {id},
                mode: e.snapMode,
                inPlane: surface,
                radius: 6,
              )
        : null;
    final hitPoint = surface == null
        ? null
        : e.camera.onPlane(down!, size, surface);
    source ??= Anchor(hitPoint ?? snapped?.point ?? e.project.byId[id]!.origin);
  }

  void translate(Offset pos) {
    final initial = before!, anchor = source!.resolve(initial);
    final drag = partDrag!, plane = drag.plane;
    final target = drag.target(
      e.camera,
      size,
      pos - down!,
      sticky: e.movementSnapping,
    );
    final point = e.camera.onPlane(target, size, plane);
    if (point == null) return;
    final free = plane.quantize(point, scene.input.stepMm) - anchor;
    var delta = free;
    moveGuides = [];
    e.hover = null;
    e.message = '';
    if (e.movementSnapping) {
      final guided = drag.guide != null;
      final snap = moveSnap!.apply(
        point - anchor,
        free,
        e.camera,
        alongGuide: guided,
      );
      delta = snap.delta;
      moveGuides = snap.guides;
      if (!guided &&
          e.snap &&
          !moveSnap!.onContact &&
          !moveSnap!.directionLocked &&
          source!.beam != null &&
          (moveGuides.isEmpty || e.snapMode != SnapMode.auto)) {
        final hit = scene.snap(
          target,
          exclude: moving,
          mode: e.snapMode,
          inPlane: plane,
          radius: 6,
        );
        if (hit != null && moveSnap!.canSnapTo(hit.point - anchor)) {
          delta = hit.point - anchor;
          e.hover = hit;
          moveGuides = [];
        }
      }
      final limited = moveSnap!.constrain(
        delta,
        e.camera,
        planeNormal: plane.normal,
        pointerDelta: point - anchor,
        alongGuide: guided,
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
      if (guided) {
        moveGuides = [...moveGuides, MoveGuide((anchor, anchor + delta))];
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
    if (down == null || _gapInput != null) return;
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
      cancelSketchDrag();
      e.camera.pan += delta;
      e.refresh();
      return;
    }
    if (e.partToPlace != null) {
      e.refresh();
      return;
    }
    if (buttons == kPrimaryMouseButton && e.tool == Tool.beam) {
      if (starting) {
        final pickedStart = e.first == null;
        if (pickedStart) clickTool(down!);
        if (e.sketch case final sketch?) {
          sketchDrag = (sketch: sketch, pickedStart: pickedStart);
        }
      }
      if (sketchDrag != null &&
          sketchDrag!.sketch == e.sketch &&
          hoverPosition != null) {
        hover(pos);
      }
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
      if (modifierClick case final click?
          when !e.selection.contains(click.id)) {
        e.select(click.id);
      }
      modifierClick = null;
      if (moveSnap == null) {
        final project = before!.visibleGeometry;
        final drag = partDrag = PartDrag.start(
          project: project,
          moving: moving,
          camera: e.camera,
          grab: source!.resolve(before!),
          motion: pos - down!,
          fixedPlane: e.automaticDragPlane ? null : e.plane,
          face: grabbedFace,
          sticky: e.movementSnapping,
        );
        final saved = lastRuler;
        moveSnap = MoveSnap(
          project,
          moving,
          drag.plane,
          stepMm: scene.input.stepMm,
          guide: drag.guide,
          reference:
              saved != null &&
                  identical(saved.document, before) &&
                  saved.parts.length == moving.length &&
                  saved.parts.containsAll(moving)
              ? saved.ref
              : null,
          clock: GestureBinding.instance.samplingClock.stopwatch(),
        );
      }
      translate(pos);
    }
    e.refresh();
  }

  void finish(PointerUpEvent ev) {
    if (down == null) return;
    if (_gapInput != null) {
      down = null;
      e.refresh();
      return;
    }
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
    if (sketchDrag != null) {
      if (e.tool == Tool.beam &&
          e.sketch == sketchDrag!.sketch &&
          (Offset.zero & size).contains(ev.localPosition)) {
        clickTool(ev.localPosition);
      } else {
        cancelSketchDrag();
      }
    } else if (down != null && !dragged && buttons == kSecondaryMouseButton) {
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
    } else if (pressedDimension case final hit?
        when !dragged && _canvasSelection) {
      if (e.dimensionsVisible && e.project.dimensions.contains(hit.dimension)) {
        if (hit.endpoint case final endpoint?
            when e.selectedDimension == hit.dimension) {
          e.beginDimensionAnchorEdit(endpoint);
        } else {
          e.selectDimension(hit.dimension);
        }
      }
    } else if (modifierClick case final click? when !dragged) {
      e.select(
        click.id,
        multi: !click.individual,
        individual: click.individual,
      );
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
      _rememberRuler(e.project);
      e.hover = null;
      e.message = '';
    }
    _endDrag();
    e.refresh();
  }

  void _rememberRuler(Project document) {
    if (moveSnap?.rulerReference case final ref?) {
      lastRuler = (document: document, parts: moving, ref: ref);
    }
  }

  void _endDrag() {
    sketchDrag = null;
    down = null;
    before = null;
    resizeEdge = null;
    resizeGroup = null;
    resizeSnap = null;
    moveSnap = null;
    moveGuides = [];
    modifierClick = null;
    pressedDimension = null;
    moving = {};
  }

  void cancelSketchDrag() {
    final drag = sketchDrag;
    sketchDrag = null;
    if (drag == null || drag.sketch != e.sketch) return;
    if (drag.pickedStart) e.resetTransient();
    e.preview = null;
    e.hover = null;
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
        e.rotationBase,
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
            final points = [...contact.overlap];
            if (e.selectedFitting case final fitting?
                when fitting.kind == EdgeHoleKind.pocket) {
              points.add(fitting.pocketEntryPoint(e.project));
            }
            if (e.pickingPocketFace) {
              for (final joint in e.selectedContacts) {
                for (final face in joint.pocketEntryFaces) {
                  points.addAll(joint.pocketEntryEnds(face));
                }
              }
            } else if (e.pocketPlacementFace case (final joint, final face)
                when e.connectionFittings[ConnectionClick.plain]?.kind ==
                    ConnectionKind.pocket) {
              points.addAll(joint.pocketEntryEnds(face));
            }
            e.camera.fitPoints(points, size);
            if (points.length == contact.overlap.length) {
              e.camera.target = (e.selectedFitting?.position ?? contact.center)
                  .clone();
            }
            e.camera.pan = Offset.zero;
          }
          e.fitRequested = false;
        }
        final c = e.camera;
        final positionPreview = e.positionPreview;
        final sig = (
          e.rotationBase,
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
        if (sceneChanged && hoverPosition != null) {
          if (e.pickingPocketFace) {
            e.faceHover = _pocketFaceAt(hoverPosition!);
          } else if (e.editedDimensionEndpoint != null) {
            _updateDimensionAnchorHover(hoverPosition!);
          } else if (e.tool == Tool.measure) {
            e.hover = measurePoint(hoverPosition!, e.first);
          }
        }
        final placement = e.previewPlacement, option = e.visibleAlignment;
        final partToPlace = e.partToPlace;
        if (partToPlace == null) _partPlacement = null;
        final placed = partToPlace != null && hoverPosition != null
            ? placementAt(hoverPosition!, partToPlace)
            : null;
        final activeMove = _activeMove;
        final input = _gapInput;
        if (input != null &&
            (input.move != activeMove || input.document != e.project)) {
          _gapInput = null;
        }
        final measurements = activeMove?.measure(
          _gapInput?.datum ?? _moveDatum,
        );
        final resizeTarget =
            _canvasSelection && e.editedDimensionEndpoint == null
            ? resizeGroup ??
                  (shiftResize && down == null
                      ? _groupToResize(hoverPosition)
                      : null)
            : null;
        final groupFaces = _groupResizeFaces(resizeTarget);
        final feedback = selectionFeedback(groupFaces);
        final inspectingPart =
            _inspectGroupMember &&
            scene.project.byId[feedback.move.singleOrNull]?.group != null;
        final drawingSelection = inspectingPart ? feedback.move : e.selection;
        final drag = _fittingDragAt(hoverPosition);
        final connection =
            drag ??
            (contact != null && !e.pickingPocketFace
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
            if (e.editedDimensionEndpoint != null ||
                e.tool == Tool.measure ||
                e.tool == Tool.connection) {
              hover(ev.localPosition);
            } else if (_canvasSelection || e.partToPlace != null) {
              e.refresh();
            }
          },
          onHover: (ev) => hover(ev.localPosition),
          onExit: (_) {
            if (_gapInput != null) return;
            hoverPosition = null;
            _partPlacement = null;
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
              cancelSketchDrag();
              _gapInput = null;
              resizeEdge = null;
              resizeGroup = null;
              resizeSnap = null;
              moveSnap = null;
              _partPlacement = null;
              moveGuides = [];
              modifierClick = null;
              pressedDimension = null;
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
                        selection: contact == null
                            ? drawingSelection
                            : const {},
                        selectedDimension: e.selectedDimension,
                        dimensionPreview: _dimensionAnchorPreview,
                        referenceId: e.firstShelf,
                        alignmentSupport: e.alignmentSupport,
                        gapPreview: e.gapPreview,
                        first: measurementStart,
                        hover: placed?.anchor ?? e.hover,
                        measurementAxis: e.tool == Tool.measure
                            ? measurementAxis
                            : null,
                        preview:
                            placed?.preview ??
                            (placement != null && option != null
                                ? placement.placed(option, e.manualOffset)
                                : e.preview),
                        previewColor: option == null
                            ? context.colors.accent
                            : context.colors.diagramColor(
                                alignmentColors[option]!,
                              ),
                        activeFace: e.faceHover,
                        rulerTarget:
                            e.pickingRulerPoint &&
                                e.hover == rulerTarget?.anchor
                            ? rulerTarget
                            : null,
                        showRise: raising,
                        sketchLength: e.sketch == null
                            ? null
                            : e.preview?.size.x,
                        dimensionsVisible:
                            contact == null && e.dimensionsVisible,
                        showAllStockSizes: e.rulerActive,
                        individualDimensions:
                            inspectingPart || e.individualSelection,
                        showPartAngle:
                            e.tool == Tool.select || e.tool == Tool.rotate,
                        dimensions:
                            e.rulerActive ||
                            (e.tool != Tool.rotate ||
                                    e.highlightedSize != null) &&
                                moveGuides.isEmpty &&
                                measurements == null,
                        overlaps: contact != null
                            ? const {}
                            : e.tool == Tool.rotate || e.tool == Tool.align
                            ? scene.project.overlaps
                            : e.overlaps,
                        moveHighlight: feedback.move,
                        resizePart: feedback.resize,
                        resizeGroupFaces: groupFaces,
                        activeEdge: feedback.edge,
                        edgePointer: hoverPosition,
                        original: e.tool == Tool.rotate ? e.project : null,
                        rotationAxis: e.rotationAxis,
                        rotationBasis: e.rotationBasis,
                        localRotation: e.localRotation && e.single != null,
                        highlightedSize: e.highlightedSize,
                        positionGuide: e.positionGuide,
                        moveGuides: [
                          ...moveGuides,
                          ?activeMove?.directionGuide,
                        ],
                        moveMeasurements: measurements,
                        selectionClearances:
                            activeMove == null &&
                                resizeEdge == null &&
                                e.tool == Tool.select &&
                                contact == null &&
                                e.dimensionsVisible &&
                                drawingSelection.length > 1
                            ? scene.clearancesFor(
                                drawingSelection,
                                datum: _moveDatum,
                              )
                            : const [],
                        moveInputLabel: _gapInput?.label(context),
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
