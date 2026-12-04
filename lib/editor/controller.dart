import '../l10n/strings.dart';

import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;

import 'model.dart';
import 'assembly.dart';
import 'grid_visibility.dart';
import 'hotkeys.dart';
import 'joint.dart';
import 'scene.dart';
import 'step.dart';
import 'stock_sketch.dart';
import 'contact.dart';
import 'positioning.dart';

part 'part_transfer.dart';

enum Tool {
  select,
  move,
  beam,
  ruler,
  measure,
  face,
  rotate,
  align,
  gap,
  connection,
}

enum ConnectionMeasure { nearest, edges, datum }

class Editor extends ChangeNotifier {
  Project project;
  EditStep step = EditStep();
  late LengthUnit displayUnit = project.unit;
  LengthInput get lengthInput => step.input(displayUnit);
  EditorHotkeys hotkeys = EditorHotkeys();
  void Function(Project)? onDocumentChange;
  Set<int> _selection = {};
  bool _individualSelection = false;
  Set<int> get selection => _selection;
  set selection(Set<int> ids) {
    _selection = ids;
    _individualSelection = false;
  }

  bool get individualSelection => _individualSelection && selection.length == 1;
  final List<Project> _past = [], _future = [];
  static const _defaultView = ViewAngle.perspective;
  Camera camera = Camera()..view(_defaultView);
  final _savedViews = <ViewAngle, (Camera, WorkPlane?)>{};
  ViewAngle selectedView = _defaultView;
  bool _freeView = false;
  ViewAngle? get activeView => _freeView ? null : selectedView;
  bool get canOrbit =>
      placingConnections || selectedView.projectionPlane == null;

  GridVisibility gridVisibility = const GridVisibility();
  static final _horizontal = WorkPlane.xy(),
      _front = WorkPlane.xz(),
      _side = WorkPlane.yz();
  WorkPlane? _chosenPlane;
  bool get automaticDragPlane =>
      _chosenPlane == null && selectedView.projectionPlane == null;
  WorkPlane get plane =>
      _chosenPlane ??
      switch (selectedView) {
        ViewAngle.front || ViewAngle.back => _front,
        ViewAngle.left || ViewAngle.right => _side,
        _ => _horizontal,
      };
  Tool tool = Tool.select;
  bool snap = true;
  FittingLibrary fittingLibrary = FittingLibrary();
  ConnectionRuler connectionRuler = const ConnectionRuler();
  Map<ConnectionClick, FittingChoice> connectionFittings = defaultFittings;
  bool connectionBack = false;
  PocketSpacing pocketSpacing = PocketSpacing.automatic;
  double pocketCustomStep = PocketSpacing.outer.millimeters!;
  bool pickingPocketFace = false;
  (int, int)? pocketFace;
  (int, int)? pocketEditFace;
  bool snapConnectionCenters = true;
  ConnectionMeasure connectionMeasure = ConnectionMeasure.nearest;
  Vector3? connectionRowOrigin;
  bool hasChosenConnectionFittings = false;
  Vector3? connectionDatum;
  Future<void> Function(double)? persistConnectionPitch;
  (Camera, ViewAngle, bool, bool)? _beforeConnection;
  bool get placingConnections => _beforeConnection != null;
  (Beam, Beam)? _connectionPair;
  List<PartContact> _connectionContacts = const [];
  List<PartContact> get selectedContacts {
    if (selection.length != 2) return const [];
    final first = project.byId[selection.first],
        second = project.byId[selection.last];
    if (first == null || second == null) return const [];
    final pair = (first, second);
    if (pair != _connectionPair) {
      _connectionPair = pair;
      _connectionContacts = connectionContacts([first, second]);
    }
    return _connectionContacts;
  }

  PartContact? get selectedContact =>
      selectedFitting?.contactIn(selectedContacts) ??
      selectedContacts.where((c) => c.face < 4).firstOrNull ??
      selectedContacts.firstOrNull;

  bool supportsConnection(PartContact contact, FittingChoice choice) =>
      choice.kind == ConnectionKind.pocket
      ? selectedContacts.any((c) => c.supports(choice))
      : contact.supports(choice);

  (PartContact, int)? pocketFaceFor(int part, int face) => selectedContacts
      .where((c) => c.part.id == part && c.pocketEntryFaces.contains(face))
      .map((c) => (c, face))
      .firstOrNull;

  (PartContact, int)? get pocketPlacementFace {
    if (pocketFace case (final id, final face)) {
      final picked = pocketFaceFor(id, face);
      if (picked != null) return picked;
    }
    final joints = selectedContacts.where((c) => c.pocketEntryFaces.isNotEmpty);
    final joint = joints.firstOrNull;
    if (joint == null) return null;
    final preferred = connectionBack ? 5 : 4;
    return (
      joint,
      joint.pocketEntryFaces.contains(preferred)
          ? preferred
          : joint.pocketEntryFaces.first,
    );
  }

  void togglePocketFacePick() {
    pickingPocketFace = !pickingPocketFace;
    if (pickingPocketFace) fitRequested = true;
    faceHover = null;
    refresh();
  }

  void selectPocketFace(int part, int face) {
    if (pocketFaceFor(part, face) == null) return;
    if (selectedFitting == null) {
      pocketFace = (part, face);
      connectionDatum = null;
      connectionRowOrigin = null;
    } else {
      pocketEditFace = (part, face);
    }
    togglePocketFacePick();
  }

  bool get canAddConnection => selection.length < 2
      ? project.visibleGeometry.beams.length >= 2
      : selectedContact != null;

  void beginConnection(
    Map<ConnectionClick, FittingChoice> fittings,
    bool back,
    double pitch,
  ) {
    final contact = selectedContact;
    if (contact == null) return;
    if (!placingConnections) {
      resetTransient();
      _beforeConnection = (camera, selectedView, _freeView, fitRequested);
      camera = camera.copy();
      if (contact.isSurface && contact.normal.dot(camera.eye).abs() < .25 ||
          !contact.isSurface && contact.along.dot(camera.eye).abs() > .9) {
        camera.facePlane(
          WorkPlane('', contact.center, contact.along, contact.across),
        );
      }
      _freeView = true;
      fitRequested = true;
    }
    connectionFittings = Map.unmodifiable(fittings);
    connectionBack = back;
    if (connectionRuler.pitch != pitch) {
      connectionRuler = ConnectionRuler(
        first: connectionRuler.first,
        pitch: pitch,
      );
      persistConnectionPitch?.call(pitch).catchError((Object _) {
        message = editorStrings.settingsSaveError;
        refresh();
      });
    }
    tool = Tool.connection;
    refresh();
  }

  InstalledConnection? selectedFitting;
  FittingMove? _blockedMove;
  FittingMove? get blockedFittingMove =>
      _blockedMove?.fitting == selectedFitting &&
          identical(_blockedMove?.document, project)
      ? _blockedMove
      : null;

  bool nudgeFitting(Offset arrow) {
    final fit = selectedFitting, joint = selectedContact;
    if (!placingConnections || fit == null || joint == null) return false;
    final pos = camera.project(fit.position, Size.zero);
    Offset projected(Vector3 axis) {
      final v = camera.project(fit.position + axis, Size.zero) - pos;
      return v / (v.distance < 1e-9 ? 1 : v.distance);
    }

    final pocket = fit.kind == EdgeHoleKind.pocket;
    final along = pocket
        ? joint.pocketAxis(fit.pocketEntryFace(project))
        : joint.along;
    final u = projected(along), v = projected(joint.across);
    final choice = fit.choice(project, fittingLibrary);
    final twoAxes =
        !pocket &&
        (joint.isSurface || choice != null && joint.usesBothAxes(choice));
    // Assign one screen arrow pair to each joint axis, even in an oblique view.
    final horizontalAlong = u.dx.abs() + v.dy.abs() >= u.dy.abs() + v.dx.abs();
    final useAlong = !twoAxes || (arrow.dx != 0) == horizontalAlong;
    final axis = useAlong ? along : joint.across;
    final direction = useAlong ? u : v;
    final dot = arrow.dx * direction.dx + arrow.dy * direction.dy;
    if (dot.abs() > 1e-6) {
      applyFittingMove(
        FittingMove(
          project,
          fit,
          joint,
          fit.position + axis * (dot.sign * step.millimeters(displayUnit)),
        ),
      );
    }
    return true;
  }

  FittingChoice preferredFitting(ConnectionClick click, PartContact contact) {
    if (click == ConnectionClick.plain &&
        contact.timberJoint &&
        !hasChosenConnectionFittings) {
      final screws = ConnectionFitting.values.where(
        (f) => f.kind == ConnectionKind.woodScrew && contact.supports(f),
      );
      final thickness = contact.mate.size[contact.mateFace ~/ 2];
      final screw =
          screws
              .where((f) => f.length - thickness >= f.diameter * 3)
              .firstOrNull ??
          screws.firstOrNull;
      if (screw != null) return screw;
    }
    return connectionFittings[click]!;
  }

  Map<ConnectionClick, FittingChoice> fittingsFor(PartContact contact) {
    final options = [...ConnectionFitting.values, ...fittingLibrary.templates]
        .where((f) => supportsConnection(contact, f))
        .where((f) => f is! FittingTemplate || !f.needsDepth)
        .toList();
    FittingChoice resolve(ConnectionClick click) {
      final preferred = preferredFitting(click, contact);
      if (preferred is ConnectionFitting &&
          supportsConnection(contact, preferred)) {
        return preferred;
      }
      if (preferred is FittingTemplate) {
        final current = fittingLibrary.templates
            .where((t) => t.id == preferred.id && contact.supports(t))
            .firstOrNull;
        if (current != null) return current;
      }
      return options.where((f) => f == defaultFittings[click]).firstOrNull ??
          options.where((f) => f == ConnectionFitting.dowel40).firstOrNull ??
          options.firstOrNull ??
          defaultFittings[click]!;
    }

    return {for (final click in ConnectionClick.values) click: resolve(click)};
  }

  void inspectConnection(InstalledConnection fitting) {
    if (!project.installedConnections.contains(fitting)) return;
    final ids = fitting.drills.keys.toSet();
    if (ids.length == 1) {
      // Pocket screws and one-sided templates can have a single drilled owner.
      final owner = project.byId[ids.single]!;
      for (final mate in project.visibleGeometry.beams) {
        if (mate.id == owner.id) continue;
        final contact = connectionContacts([owner, mate])
            .where(
              (c) =>
                  (fitting.position - c.center).dot(c.normal).abs() < 1e-6 &&
                  c.contains(fitting.position),
            )
            .firstOrNull;
        if (contact != null) {
          ids.add(mate.id);
          break;
        }
      }
    }
    if (!placingConnections || !setEquals(selection, ids)) {
      resetTransient();
      selection = ids;
      final contact = selectedContact;
      if (contact != null) {
        beginConnection(
          fittingsFor(contact),
          connectionBack,
          connectionRuler.pitch,
        );
      }
    }
    tool = Tool.connection;
    selectedFitting = fitting;
    pocketEditFace = null;
    pickingPocketFace = false;
    _blockedMove = null;
    if (selectedContact case final joint?) {
      final existing = FittingMove(project, fitting, joint, fitting.position);
      if (existing.collisions.values.any((bores) => bores.isNotEmpty)) {
        _blockedMove = existing;
      }
    }
    refresh();
  }

  void deleteFitting() {
    final fitting = selectedFitting;
    if (fitting == null || !project.installedConnections.contains(fitting)) {
      return;
    }
    selectedFitting = null;
    commit(fitting.removeFrom(project));
  }

  void applyFittingMove(FittingMove move) {
    final next = move.result;
    if (!identical(project, move.document) || move.fitting != selectedFitting) {
      return;
    }
    _blockedMove = next == null ? move : null;
    if (next == null || move.delta.length2 < 1e-12) {
      refresh();
      return;
    }
    commit(next);
    final moved = next.installedConnections
        .where(
          (f) =>
              f.position.distanceToSquared(move.point) < 1e-8 &&
              f.refs.keys.every(move.fitting.refs.containsKey),
        )
        .firstOrNull;
    if (moved != null) inspectConnection(moved);
  }

  ({Project? project, String? issue, Vector3? point}) fittingReplacement(
    InstalledConnection fitting,
    FittingChoice choice,
    bool back,
    double offset, {
    double acrossOffset = 0,
    (int, int)? pocketEntry,
  }) {
    final contact = selectedContact;
    if (contact == null || !project.installedConnections.contains(fitting)) {
      return (
        project: null,
        issue: editorStrings.connectionDoesNotFit,
        point: null,
      );
    }
    final clean = fitting.removeFrom(project);
    final target = pocketEntry == null
        ? null
        : pocketFaceFor(pocketEntry.$1, pocketEntry.$2)?.$1;
    final requested = target ?? contact;
    final joint =
        connectionContacts([
              clean.byId[requested.part.id]!,
              clean.byId[requested.mate.id]!,
            ])
            .where(
              (c) =>
                  c.face == requested.face &&
                  c.part.id == requested.part.id &&
                  c.mateFace == requested.mateFace,
            )
            .firstOrNull;
    if (joint == null) {
      return (
        project: null,
        issue: editorStrings.connectionDoesNotFit,
        point: null,
      );
    }
    final entry = choice.kind == ConnectionKind.pocket ? pocketEntry?.$2 : null;
    final along = entry == null ? joint.along : joint.pocketAxis(entry);
    final row = entry == null
        ? joint.rowCenter(choice, back)
        : joint.pocketRow(entry);
    final shifted =
        fitting.position + along * offset + joint.across * acrossOffset;
    final pos = entry != null
        ? row + along * (shifted - row).dot(along)
        : joint.usesBothAxes(choice)
        ? shifted
        : shifted + joint.across * (row - shifted).dot(joint.across);
    final replacement = joint.bore(choice, pos, back: back, pocketFace: entry);
    if (replacement.issue != null) {
      return (project: null, issue: replacement.issue, point: null);
    }
    return (
      project: clean.edit({joint.part.id, joint.mate.id}, (p) {
        final layout = replacement.layouts[p.id]!;
        return layout.faces.isEmpty && layout.edges.isEmpty
            ? p
            : withDrillLayout(p, layout);
      }),
      issue: null,
      point: pos,
    );
  }

  void _leaveConnection() {
    _blockedMove = null;
    selectedFitting = null;
    pickingPocketFace = false;
    pocketFace = null;
    pocketEditFace = null;
    if (_beforeConnection case final saved?) {
      camera = saved.$1;
      selectedView = saved.$2;
      _freeView = saved.$3;
      fitRequested = saved.$4;
      _beforeConnection = null;
      connectionDatum = null;
      connectionRowOrigin = null;
      tool = Tool.select;
    }
  }

  bool snapByDefault = true;
  bool get movementSnapping =>
      !HardwareKeyboard.instance.isMetaPressed &&
      (snapByDefault != HardwareKeyboard.instance.isControlPressed);
  bool get resizeSnapping => _snapWithModifier;
  bool get rulerSnapping => _snapWithModifier;
  bool get _snapWithModifier =>
      snapByDefault !=
      (HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed);
  bool dimensionsByDefault = true;
  bool showAssembledModel = true;
  bool showExplodedDimensions = false;
  bool showExplodedCodes = true;
  bool showExplodedLegend = true;
  double explosionAmount = 1;
  bool showHiddenOutlines = false;
  bool showHoleNumbers = true;
  Project get framedProject =>
      showHiddenOutlines ? project : project.visibleGeometry;
  bool connectionsHighlighted = false;

  void toggleConnectionHighlights() {
    connectionsHighlighted = !connectionsHighlighted;
    refresh();
  }

  bool dimensionTabHeld = false;
  bool get rulerActive =>
      tool == Tool.ruler || tool == Tool.measure || tool == Tool.gap;
  bool get dimensionsVisible =>
      (rulerActive || dimensionsByDefault) != dimensionTabHeld;

  void holdDimensionTab(bool held) {
    if (dimensionTabHeld == held) return;
    dimensionTabHeld = held;
    refresh();
  }

  SnapMode snapMode = SnapMode.auto;
  int rotationAxis = 2;
  int? hoveredSize, focusedSize;
  int? _focusedPositionAxis;
  ({int axis, Project project})? _dialogPosition;
  Project? get positionPreview => _dialogPosition?.project;

  void previewDialogPosition(int dim, Project preview) {
    final next = (axis: dim, project: preview);
    if (_dialogPosition == next) return;
    _dialogPosition = next;
    refresh();
  }

  void clearDialogPosition([int? dim]) {
    if (_dialogPosition == null ||
        dim != null && _dialogPosition!.axis != dim) {
      return;
    }
    _dialogPosition = null;
    refresh();
  }

  void focusPositionAxis(int dim, bool focused) {
    if (!focused && _focusedPositionAxis != dim) return;
    final next = focused ? dim : null;
    if (_focusedPositionAxis == next) return;
    _focusedPositionAxis = next;
    refresh();
  }

  ({int axis, Vector3 from, Vector3 to})? get positionGuide {
    final dim = _dialogPosition?.axis ?? _focusedPositionAxis;
    if (dim == null || selection.isEmpty) return null;
    final document = positionPreview ?? project;
    final ids = selectedGroup == null
        ? selection
        : document.assembly(selection.first);
    final corners = [for (final id in ids) ...?document.byId[id]?.corners];
    if (corners.isEmpty) return null;
    final bounds = Bounds3.points(corners);
    final corner = bounds.rearLowerLeft;
    // A rotated part or a group need not touch its bounding box at this corner.
    final to = corners
        .where((p) => p[dim] == corner[dim])
        .reduce(
          (a, b) => a.distanceToSquared(corner) <= b.distanceToSquared(corner)
              ? a
              : b,
        );
    final from = to - offsetDirection(dim) * document.offsetsOf(bounds)[dim];
    return (axis: dim, from: from, to: to);
  }

  int? get highlightedSize => hoveredSize ?? focusedSize;
  void markSize(int axis, bool active, {bool focus = false}) {
    final old = focus ? focusedSize : hoveredSize;
    if (!active && old != axis) return;
    final next = active ? axis : null;
    if (next == old) return;
    if (focus) {
      focusedSize = next;
    } else {
      hoveredSize = next;
    }
    refresh();
  }

  bool localRotation = false;
  Project? _orientationDraft;
  Project get rotationBase => _orientationDraft ?? project;
  List<Vector3> get rotationBasis {
    final part = rotationBase.byId[single?.id];
    return localRotation && part != null
        ? [part.along, part.across, part.up]
        : [axis(0), axis(1), axis(2)];
  }

  double angle = 0;
  // The preview needs a continuous target when a step crosses 0°.
  int _fullTurns = 0;
  double get rotationDegrees => angle + 360 * _fullTurns;

  void previewOrientation({double? inclination, double? planAngle}) {
    final original = single;
    if (tool != Tool.rotate || original == null) return;
    final current = displayed;
    var next = current;
    if (inclination != null) next = next.incline(original.id, inclination);
    if (planAngle != null) next = next.setPlanAngle(original.id, planAngle);
    if (identical(next, current)) return;
    final part = next.byId[original.id]!;
    final restored =
        part.origin.distanceToSquared(original.origin) < 1e-14 &&
        part.along.distanceToSquared(original.along) < 1e-20 &&
        part.across.distanceToSquared(original.across) < 1e-20;
    _orientationDraft = restored ? null : next;
    // The draft already includes the dial turn. Further turns start here.
    angle = 0;
    _fullTurns = 0;
    refresh();
  }

  void setAngle(double next) {
    final previous = angle;
    angle = next % 360;
    if (angle.abs() < 1e-8 || (360 - angle).abs() < 1e-8) angle = 0;
    final delta = angle - previous;
    if (delta > 180 || (delta == 180 && next < previous)) {
      _fullTurns--;
    } else if (delta < -180 || (delta == -180 && next > previous)) {
      _fullTurns++;
    }
    refresh();
  }

  void chooseRotationAxis(int next) {
    rotationAxis = next;
    angle = 0;
    _fullTurns = 0;
    ensureVisibleRotationPlane();
    refresh();
  }

  void ensureVisibleRotationPlane() {
    final n = rotationBasis[rotationAxis];
    if (canOrbit && n.dot(camera.eye).abs() < .20) {
      final u = rotationBasis[(rotationAxis + 1) % 3];
      _rememberView();
      camera.facePlane(WorkPlane('', Vector3.zero(), u, n.cross(u)));
      _freeView = true;
    }
  }

  int? referenceId;
  StockAlignment alignment = StockAlignment.middle;
  StockAlignment? hoverAlignment;
  bool _referencePickHeld = false;
  bool get pickingAlignmentSupport =>
      tool == Tool.align && (_referencePickHeld || referenceId == null);

  void holdReferencePick(bool held) {
    if (tool != Tool.align || _referencePickHeld == held) return;
    _referencePickHeld = held;
    faceHover = null;
    refresh();
  }

  void releaseModifiers() {
    holdReferencePick(false);
    holdDimensionTab(false);
  }

  bool hasPlacementChoice = false;
  Project? _suggestedProject;
  int? _suggestedFor;
  StockPlacement? _suggested;
  bool _useThickness(Beam part) {
    final verticality = part.up.z.abs() - part.across.z.abs();
    return verticality.abs() < .00001
        ? part.size.z < part.size.y
        : verticality < 0;
  }

  StockPlacement? get suggestedPlacement {
    final part = single;
    if (part == null) return null;
    if (!identical(_suggestedProject, project) || _suggestedFor != part.id) {
      _suggestedProject = project;
      _suggestedFor = part.id;
      final ref = adjacentSupport(project.visibleGeometry, part);
      _suggested = ref == null
          ? null
          : StockPlacement(part, ref, _useThickness(part));
    }
    return _suggested;
  }

  StockAlignment? get visibleAlignment =>
      hoverAlignment ?? (hasPlacementChoice ? alignment : null);
  StockPlacement? get previewPlacement =>
      pickingAlignmentSupport || visibleAlignment == null ? null : placement;
  Beam? get alignmentSupport {
    if (tool != Tool.align) return null;
    if (pickingAlignmentSupport) {
      return project.byId[hover?.beam] ?? faceHover?.beam;
    }
    final target = hover?.beam;
    if (first != null && target != null && !selection.contains(target)) {
      return project.byId[target];
    }
    return placement?.reference;
  }

  void hoverPlacement(StockAlignment option, bool over) {
    if (tool != Tool.align || (!over && hoverAlignment != option)) return;
    final next = over ? option : null;
    if (hoverAlignment == next) return;
    hoverAlignment = next;
    refresh();
  }

  void chooseAlignment(StockAlignment option, {double? offset}) {
    if (placement == null) return;
    first = hover = null;
    preview = null;
    hoverAlignment = null;
    hasPlacementChoice = true;
    alignment = option;
    if (offset != null) manualOffset = offset;
    refresh();
  }

  bool alignThickness = false;
  double manualOffset = 0;
  StockPlacement? get placement {
    if (tool != Tool.align) return null;
    final part = single, ref = project.visibleGeometry.byId[referenceId];
    return part == null || ref == null || ref.id == part.id
        ? null
        : StockPlacement(part, ref, alignThickness);
  }

  void beginAlignment({bool pickReference = false}) {
    final part = single;
    if (part == null) return;
    if (project.visibleGeometry.beams.length < 2) {
      message = editorStrings.addASecondPartToAlignThem;
      refresh();
      return;
    }
    resetTransient();
    final initial = pickReference ? null : suggestedPlacement;
    referenceId = initial?.reference.id;
    alignThickness = initial?.alongThickness ?? _useThickness(part);
    manualOffset = initial?.current ?? 0;
    alignment = StockAlignment.offset;
    tool = Tool.align;
    refresh();
  }

  void chooseSupport(int id, {bool? alongThickness}) {
    if (tool != Tool.align ||
        !project.visibleGeometry.byId.containsKey(id) ||
        single == null ||
        id == single!.id) {
      return;
    }
    if (alongThickness != null) alignThickness = alongThickness;
    first = hover = null;
    preview = null;
    referenceId = id;
    hoverAlignment = null;
    hasPlacementChoice = false;
    alignment = StockAlignment.offset;
    manualOffset = placement!.current;
    faceHover = null;
    refresh();
  }

  double get alignmentDelta {
    final p = placement;
    return p == null ? 0 : p.offset(alignment, manualOffset) - p.current;
  }

  Project rotationPreview(double degrees) => degrees % 360 == 0
      ? rotationBase
      : rotationBase.rotate(
          selection,
          rotationBasis[rotationAxis],
          degrees % 360,
        );

  Project get displayed {
    if (tool == Tool.rotate) return rotationPreview(angle);
    final p = hasPlacementChoice ? placement : null;
    if (p != null && alignmentDelta.abs() > 1e-7) {
      return project.edit(selection, (_) => p.placed(alignment, manualOffset));
    }
    return project;
  }

  void applyAlignment() {
    if (tool != Tool.align ||
        !hasPlacementChoice ||
        placement == null ||
        alignmentDelta.abs() < 1e-7) {
      return;
    }
    final result = displayed;
    final p = placement!;
    _suggestedFor = p.part.id;
    _suggestedProject = result;
    _suggested = StockPlacement(
      result.byId[p.part.id]!,
      p.reference,
      alignThickness,
    );
    tool = Tool.select;
    resetTransient();
    commit(result);
  }

  void shift(int screenAxis, int sign, {required bool untilStop}) {
    if (selection.isEmpty || tool != Tool.select) return;
    final screenDirection = screenAxis == 0 ? camera.right : camera.up;
    var dim = 0;
    if (screenAxis == 1 && camera.pitch.abs() < 1.3) {
      dim = 2;
    } else {
      for (var i = 1; i < 3; i++) {
        if (screenDirection[i].abs() > screenDirection[dim].abs()) dim = i;
      }
    }
    final direction =
        axis(dim) *
        (screenDirection[dim] >= 0 ? sign.toDouble() : -sign.toDouble());
    var travel = step.millimeters(displayUnit);
    if (untilStop) {
      final stop = travelToStop(project.visibleGeometry, selection, direction);
      if (stop == null) {
        message = editorStrings.noStopInThisDirection;
        refresh();
        return;
      }
      travel = stop.travel;
      message = editorStrings.stop(project.byId[stop.obstacle]!.name);
    } else {
      message = editorStrings.nudgeDistance(
        displayUnit.format(travel),
        displayUnit.symbol,
      );
    }
    if (travel < 1e-7) {
      refresh();
      return;
    }
    commit(project.move(selection, direction * travel));
  }

  bool get canApplyRotation =>
      tool == Tool.rotate &&
      selection.isNotEmpty &&
      (angle != 0 || _orientationDraft != null);

  void applyRotation() {
    if (!canApplyRotation) return;
    final next = displayed;
    tool = Tool.select;
    resetTransient();
    commit(next);
  }

  int? firstShelf;
  Dimension? selectedDimension;
  DimensionEndpoint? _editedDimensionEndpoint;
  DimensionEndpoint? get editedDimensionEndpoint => _editedDimensionEndpoint;
  bool get pickingRulerPoint =>
      tool == Tool.measure ||
      editedDimensionEndpoint != null && selectedDimension?.clearance == false;
  final _dimensionRowIds = Expando<Object>();
  Object dimensionRowId(Dimension dimension) =>
      _dimensionRowIds[dimension] ?? dimension;

  void selectDimension(Dimension? dimension) {
    resetTransient();
    tool = Tool.ruler;
    selectedDimension = dimension;
    refresh();
  }

  void addDimension(Dimension dimension) {
    resetTransient();
    tool = Tool.ruler;
    selectedDimension = dimension;
    commit(project.copy(dimensions: [...project.dimensions, dimension]));
  }

  void beginDimensionAnchorEdit(DimensionEndpoint endpoint) {
    _editedDimensionEndpoint = endpoint;
    message = '';
    refresh();
  }

  void finishDimensionAnchorEdit([Dimension? updated]) {
    final dimension = selectedDimension;
    if (editedDimensionEndpoint == null) return;
    _clearDimensionAnchorEdit();
    if (dimension != null && updated != null && updated != dimension) {
      updateDimension(dimension, updated);
    } else {
      refresh();
    }
  }

  void _clearDimensionAnchorEdit() {
    _editedDimensionEndpoint = null;
    hover = null;
    faceHover = null;
    message = '';
  }

  void updateDimension(Dimension dimension, Dimension updated) {
    if (!project.dimensions.contains(dimension) || updated == dimension) {
      return;
    }
    // Keep focus in the same row across numeric edits and lock changes.
    _dimensionRowIds[updated] = dimensionRowId(dimension);
    if (selectedDimension == dimension) selectedDimension = updated;
    commit(
      project.copy(
        dimensions: [
          for (final d in project.dimensions) d == dimension ? updated : d,
        ],
      ),
    );
  }

  void removeDimension(Dimension dimension) {
    commit(
      project.copy(dimensions: project.dimensions.where((d) => d != dimension)),
    );
  }

  Dimension? gapPreview;
  Anchor? first, hover;
  StockSketch? sketch;
  Beam? partToPlace;
  SceneFace? faceHover;
  Beam? preview;
  String message = '';
  bool fitRequested = true;
  Project? _checked;
  Set<int> _overlaps = {};
  Set<int> get overlaps {
    if (!identical(_checked, project)) {
      _overlaps = project.visibleGeometry.overlaps;
      _checked = project;
    }
    return _overlaps;
  }

  Editor(this.project);
  ({Project to, Project Function(double) frame})? doorSwing;
  Beam configureDoor(Beam part, DoorHinge? hinge, {double? angle}) =>
      part.withDoorHinge(
        hinge,
        towardEye: camera.towardEye(part.pointAt(Vector3.all(.5))),
        screenUp: camera.up,
        angle: angle,
      );
  void toggleDoor(int id) {
    final start = project;
    final door = start.byId[id];
    if (door == null || door.hinge == null || door.hidden) return;
    _animateDoor((t) => start.edit({id}, (_) => door.swingDoor(t)));
  }

  void toggleGroupDoor(int group) {
    final door = project.groupDoors[group];
    if (door != null) _animateDoor(door.swing(project, group));
  }

  void _animateDoor(Project Function(double) frame) {
    final next = frame(1);
    doorSwing = (to: next, frame: frame);
    commit(next);
  }

  Project configureGroupDoor(
    Project doc,
    int group,
    DoorHinge? hinge,
    double angle,
  ) {
    final old = doc.groupDoors[group];
    if (hinge == old?.hinge && (hinge == null || angle == old?.angle)) {
      return doc;
    }
    if (hinge != null && !validDoorAngle(angle)) return doc;
    final closed = old != null && old.isOpen ? old.swing(doc, group)(1) : doc;
    final doors = {...closed.groupDoors};
    final previous = doors.remove(group);
    if (hinge != null) {
      final parts = closed.groupMembers(group).toList();
      if (parts.length < 2) return doc;
      doors[group] = previous == null
          ? GroupDoor.fit(
              parts,
              hinge,
              angle,
              camera.towardEye(
                Bounds3.points(parts.expand((b) => b.corners)).center,
              ),
              camera.up,
            )
          : GroupDoor(hinge, previous.right, previous.top, angle: angle);
    }
    final changed = closed.copy(groupDoors: doors);
    return old?.isOpen == true && hinge != null
        ? doors[group]!.swing(changed, group)(1)
        : changed;
  }

  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;
  List<Beam> get selected =>
      project.beams.where((b) => selection.contains(b.id)).toList();
  Beam? get single =>
      selection.length == 1 ? project.byId[selection.first] : null;
  (Beam, Beam)? _jointPair;
  JointOptions? _jointOptions;
  JointOptions? get selectedJoint {
    if (selection.length != 2) return null;
    final visible = project.visibleGeometry.byId;
    final first = visible[selection.first], second = visible[selection.last];
    if (first == null || second == null) return null;
    final pair = (first, second);
    if (_jointPair != pair) {
      _jointPair = pair;
      _jointOptions = jointOptionsFor(first, second);
    }
    return _jointOptions;
  }

  int? get selectedGroup {
    if (selection.isEmpty || individualSelection) return null;
    final id = selection.first, group = project.byId[id]?.group;
    if (group == null ||
        !setEquals(selection, project.visibleGeometry.assembly(id))) {
      return null;
    }
    return project.assembly(id).length >= 2 ? group : null;
  }

  void refresh() => notifyListeners();
  void _updateWorkspaceView(Project next) {
    if (project.workspaceSize == next.workspaceSize) return;
    _savedViews.clear();
    fitRequested = true;
  }

  void commit(Project next, {Project? before}) {
    final old = before ?? project;
    if (identical(old, next)) return;
    _orientationDraft = null;
    _past.add(old);
    if (_past.length > 100) _past.removeAt(0);
    _future.clear();
    _updateWorkspaceView(next);
    project = next;
    onDocumentChange?.call(project);
    _prune();
    notifyListeners();
  }

  void _prune() {
    if (selectedFitting != null &&
        !project.installedConnections.contains(selectedFitting)) {
      selectedFitting = null;
    }
    if (selectedDimension != null &&
        !project.dimensions.contains(selectedDimension)) {
      selectedDimension = null;
      if (editedDimensionEndpoint != null) _clearDimensionAnchorEdit();
    }
    _selection = selection
        .where(project.visibleGeometry.byId.containsKey)
        .toSet();
    if (placingConnections && selectedContact == null) _leaveConnection();
    if (tool == Tool.align &&
        (single == null || project.visibleGeometry.beams.length < 2)) {
      tool = Tool.select;
      resetTransient();
    }
    if (!project.visibleGeometry.byId.containsKey(referenceId)) {
      referenceId = null;
    }
  }

  void resetTransient({
    bool keepPartToPlace = false,
    bool keepConnection = false,
  }) {
    _orientationDraft = null;
    if (!keepConnection) _leaveConnection();
    selectedDimension = null;
    _editedDimensionEndpoint = null;
    _referencePickHeld = false;
    hoverAlignment = null;
    hasPlacementChoice = false;
    hoveredSize = focusedSize = null;
    _focusedPositionAxis = null;
    _dialogPosition = null;
    sketch = null;
    if (!keepPartToPlace) partToPlace = null;
    firstShelf = null;
    gapPreview = null;
    first = null;
    hover = null;
    preview = null;
    faceHover = null;
    message = '';
  }

  void undo() {
    if (!canUndo) return;
    _future.add(project);
    _updateWorkspaceView(_past.last);
    project = _past.removeLast();
    resetTransient(keepConnection: true);
    _prune();
    onDocumentChange?.call(project);
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _past.add(project);
    _updateWorkspaceView(_future.last);
    project = _future.removeLast();
    resetTransient(keepConnection: true);
    _prune();
    onDocumentChange?.call(project);
    notifyListeners();
  }

  void load(Project next) {
    _savedViews.clear();
    _past.clear();
    _future.clear();
    project = next;
    selection = {};
    resetTransient();
    tool = Tool.select;
    _chosenPlane = null;
    selectedView = _defaultView;
    _freeView = false;
    camera.view(selectedView);
    fitRequested = true;
    onDocumentChange?.call(project);
    notifyListeners();
  }

  void select(int? id, {bool multi = false, bool individual = false}) {
    if (id != null && !project.visibleGeometry.byId.containsKey(id)) return;
    if (tool == Tool.align) tool = Tool.select;
    resetTransient();
    if (id == null) {
      selection = {};
    } else {
      final target = individual ? {id} : project.visibleGeometry.assembly(id);
      if (multi) {
        selection = selection.containsAll(target)
            ? (selection.difference(target))
            : {...selection, ...target};
      } else {
        selection = target;
      }
      _individualSelection = individual && selection.length == 1;
    }
    notifyListeners();
  }

  void selectAll() {
    if (tool == Tool.align) tool = Tool.select;
    resetTransient();
    selection = project.visibleGeometry.byId.keys.toSet();
    refresh();
  }

  void setPartsHidden(Set<int> ids, bool hidden) {
    if (!ids.any((id) => project.byId[id]?.hidden == !hidden)) return;
    resetTransient();
    referenceId = null;
    tool = Tool.select;
    commit(project.edit(ids, (b) => b.copy(hidden: hidden)));
  }

  void showAllHiddenParts() => setPartsHidden({
    for (final b in project.beams)
      if (b.hidden) b.id,
  }, false);

  void setTool(Tool next) {
    resetTransient();
    tool = next;
    if (next == Tool.rotate) {
      chooseRotationAxis(rotationAxis);
      return;
    }
    notifyListeners();
  }

  void beginPlacing(Beam part) {
    resetTransient();
    tool = Tool.beam;
    partToPlace = part;
    notifyListeners();
  }

  void setPlane(WorkPlane? next) {
    resetTransient(keepPartToPlace: true);
    if (next != null && canOrbit && next.normal.dot(camera.eye).abs() < .025) {
      _rememberView();
      camera.facePlane(next);
      _freeView = true;
    }
    _chosenPlane = next;
    if (tool == Tool.face) tool = Tool.select;
    notifyListeners();
  }

  void _rememberView() {
    final preset = activeView;
    if (!placingConnections && preset != null && !fitRequested) {
      _savedViews[preset] = (camera.copy(), _chosenPlane);
    }
  }

  void orbit(Offset delta, Vector3 pivot) {
    if (delta == Offset.zero) return;
    if (!canOrbit) {
      camera.pan += delta;
      return;
    }
    _rememberView();
    _freeView = true;
    camera.orbit(delta, pivot);
    hover = null;
  }

  void setView(ViewAngle next) {
    if (next == activeView) return;
    if (placingConnections) {
      selectedView = next;
      _freeView = false;
      camera.view(next);
      fitRequested = true;
      refresh();
      return;
    }
    _rememberView();
    resetTransient(keepPartToPlace: true);
    selectedView = next;
    _freeView = false;
    if (_savedViews[next] case final saved?) {
      camera = saved.$1.copy();
      _chosenPlane = saved.$2;
      fitRequested = false;
      notifyListeners();
      return;
    }
    camera.view(next);
    _chosenPlane = null;
    fitRequested = true;
    notifyListeners();
  }

  bool get canGroup {
    if (selection.length < 2) return false;
    final group = project.byId[selection.first]!.group;
    return group == null ||
        selection.any((id) => project.byId[id]!.group != group);
  }

  bool get canUngroup => selection.any((id) => project.byId[id]?.group != null);

  bool get canDistribute => selection.length >= 3;

  void distributeSelection() {
    if (!canDistribute) return;
    final result = distributeParts(project, selected, lengthInput);
    message = result.message;
    if (identical(result.project, project)) {
      refresh();
    } else {
      commit(result.project);
    }
  }

  void group() {
    if (!canGroup) return;
    final all = {for (final id in selection) ...project.assembly(id)};
    final group = project.nextGroup;
    selection = all;
    commit(
      project.edit(all, (b) => b.copy(groupPath: [group, ...b.groupPath])),
    );
  }

  void ungroup() {
    if (!canUngroup) return;
    final all = {for (final id in selection) ...project.assembly(id)};
    selection = all;
    commit(
      project.edit(
        all,
        (b) => b.group == null ? b : b.copy(groupPath: b.groupPath.skip(1)),
      ),
    );
  }

  void delete() {
    if (tool == Tool.connection) {
      deleteFitting();
      return;
    }
    if (rulerActive) {
      if (selectedDimension case final d?) removeDimension(d);
      return;
    }
    if (selection.isNotEmpty) {
      resetTransient();
      commit(project.remove(selection));
    }
  }

  void duplicate() {
    if (selection.isEmpty) return;
    if (tool == Tool.align) {
      tool = Tool.select;
      resetTransient();
    }
    final parts = selectedParts(includeDimensions: false);
    _insertParts(
      parts,
      offset: duplicateOffset(project, parts.byId.keys.toSet()),
    );
  }

  void stretchBetweenSupports({required bool height}) {
    final part = single;
    if (part == null || tool != Tool.select) return;
    final basis = [part.along, part.across, part.up];
    var vertical = 0;
    for (var i = 1; i < basis.length; i++) {
      if (basis[i].z.abs() > basis[vertical].z.abs()) vertical = i;
    }
    final horizontal = (vertical + 1) % 3, other = (vertical + 2) % 3;
    final width = basis[horizontal].x.abs() >= basis[other].x.abs()
        ? horizontal
        : other;
    final dim = height ? vertical : width;
    if (part.locked(dim)) {
      message = editorStrings.dimensionLocked;
      refresh();
      return;
    }
    final start = firstContact(part, dim, false, project.visibleGeometry.beams);
    final end = firstContact(part, dim, true, project.visibleGeometry.beams);
    if (start == null || end == null || start.obstacle == end.obstacle) {
      message = editorStrings.referencesAreNeededOnBothSides;
      refresh();
      return;
    }
    final left = project.byId[start.obstacle]!,
        right = project.byId[end.obstacle]!;
    if ((start.travel == 0 && intersects(part, left)) ||
        (end.travel == 0 && intersects(part, right))) {
      message = editorStrings.thePartIntersectsItsReference;
      refresh();
      return;
    }
    if (start.travel + end.travel < 1e-6) {
      message = editorStrings.alreadyTouchesReferences;
      refresh();
      return;
    }
    final grown = resizeEnd(part, dim, false, start.travel);
    message = editorStrings.bothStops(left.name, right.name);
    commit(
      project.edit(selection, (_) => resizeEnd(grown, dim, true, end.travel)),
    );
  }
}
