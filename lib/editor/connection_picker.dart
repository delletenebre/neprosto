import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart'
    show PhosphorIconsRegular;

import '../l10n/strings.dart';
import 'controller.dart';
import 'controls.dart';
import 'fitting_library_dialog.dart';
import 'desktop.dart';
import 'model.dart';
import 'hole_dialog.dart';
import 'palette.dart';
import 'platform_ui.dart';
import 'step.dart' show LengthInputValues;

part 'connection_inspector.dart';

typedef _Setup = ({
  Map<ConnectionClick, FittingChoice> fittings,
  bool back,
  double pitch,
});

Future<void> chooseConnection(BuildContext context, Editor editor) async {
  if (!editor.canAddConnection) return;
  final contact = editor.selectedContact;
  if (contact == null) {
    editor.setTool(
      editor.tool == Tool.connection ? Tool.select : Tool.connection,
    );
    return;
  }
  final result = await showDeskDialog<_Setup>(
    context: context,
    builder: (_) => _ConnectionPicker(editor, contact),
  );
  if (!identical(contact, editor.selectedContact)) return;
  if (result == null) {
    if (editor.tool == Tool.connection && !editor.placingConnections) {
      editor.setTool(Tool.select);
    }
    return;
  }
  editor.selectedFitting = null;
  editor.hasChosenConnectionFittings = true;
  editor.beginConnection(result.fittings, result.back, result.pitch);
}

Future<void> editInstalledConnection(
  BuildContext context,
  Editor editor,
) async {
  final fitting = editor.selectedFitting;
  if (fitting == null) return;
  final original = editor.project, contact = editor.selectedContact;
  final choice = fitting.choice(original, editor.fittingLibrary);
  if (contact == null || choice == null) {
    final id = fitting.refs.keys.first;
    await showPanelHoles(
      context,
      editor,
      original.byId[id]!,
      initialHole: fitting.refs[id]!.first,
    );
    return;
  }
  final result = await showDeskDialog<(Project, Vector3)>(
    context: context,
    builder: (_) => _ConnectionPicker(
      editor,
      contact,
      editing: fitting,
      originalChoice: choice,
    ),
  );
  if (result != null &&
      identical(editor.project, original) &&
      identical(editor.selectedFitting, fitting)) {
    _applyFitting(editor, result.$1, result.$2);
  }
}

void _applyFitting(Editor editor, Project project, Vector3 point) {
  editor.commit(project);
  final replacement = project.installedConnections
      .where(
        (f) =>
            f.drills.keys.every(editor.selection.contains) &&
            f.position.distanceToSquared(point) < 1e-8,
      )
      .firstOrNull;
  if (replacement != null) editor.inspectConnection(replacement);
}

void pickConnectionPart(BuildContext context, Editor editor, int id) {
  if (editor.selection.length != 1) {
    editor.select(id, individual: true);
    return;
  }
  final first = editor.selection.single;
  if (first == id) return;
  editor.select(id, multi: true, individual: true);
  if (editor.selectedContact != null) {
    chooseConnection(context, editor);
  } else {
    editor.select(first, individual: true);
    editor.message = context.strings.connectionTouchRequired;
    editor.refresh();
  }
}

class _ConnectionPicker extends StatefulWidget {
  const _ConnectionPicker(
    this.editor,
    this.contact, {
    super.key,
    this.panel = false,
    this.editing,
    this.originalChoice,
  });
  final bool panel;
  final InstalledConnection? editing;
  final FittingChoice? originalChoice;
  final Editor editor;
  final PartContact contact;
  @override
  State<_ConnectionPicker> createState() => _ConnectionPickerState();
}

class _ConnectionPickerState extends State<_ConnectionPicker> {
  bool supports(FittingChoice f) =>
      widget.editor.supportsConnection(widget.contact, f);
  List<FittingChoice> get available => <FittingChoice>[
    ...ConnectionFitting.values,
    ...widget.editor.fittingLibrary.templates,
  ].where(supports).toList();
  Set<ConnectionKind> get kinds => {
    if (widget.originalChoice case final original?) original.kind,
    ...available.map((f) => f.kind),
    ...ConnectionKind.values.where(widget.contact.allowsCustomSize),
  };
  late final choices = {
    for (final click in ConnectionClick.values) click: initial(click),
  };
  FittingChoice initial(ConnectionClick click) {
    if (widget.originalChoice case final installed?) return installed;
    final previous = widget.editor.preferredFitting(click, widget.contact);
    if (previous is ConnectionFitting && supports(previous)) {
      return previous;
    }
    if (previous is FittingTemplate) {
      final found = available
          .whereType<FittingTemplate>()
          .where((t) => t.id == previous.id)
          .firstOrNull;
      if (found != null) return found;
    }
    return available.where((f) => f.kind == previous.kind).firstOrNull ??
        available.where((f) => f == ConnectionFitting.dowel40).firstOrNull ??
        available.firstOrNull ??
        defaultFittings.values
            .where((f) => kinds.contains(f.kind))
            .firstOrNull ??
        previous;
  }

  late bool back = originalBack;
  late final originalBack = switch (widget.editing) {
    final f? when f.camPart != null =>
      widget
          .editor
          .project
          .byId[f.camPart!]!
          .holes[f.refs[f.camPart!]!.first.$2]
          .back,
    _ => widget.editor.connectionBack,
  };
  late final originalPocketEntry = switch (widget.editing) {
    final f? when f.kind == EdgeHoleKind.pocket => (
      f.refs.keys.first,
      f.pocketEntryFace(widget.editor.project),
    ),
    _ => null,
  };
  (int, int)? get editPocketEntry =>
      widget.editor.pocketEditFace ?? originalPocketEntry;
  Vector3 get editBase =>
      widget.editor.connectionDatum ??
      (originalPocketEntry == null
          ? widget.contact.defaultBase(widget.originalChoice!, originalBack)
          : widget.contact.pocketBase(originalPocketEntry!.$2));
  double offsetFromBase(Vector3 axis) => widget.editing == null
      ? 0
      : (widget.editing!.position - editBase).dot(axis);
  late final startDistance = offsetFromBase(
    originalPocketEntry == null
        ? widget.contact.along
        : widget.contact.pocketAxis(originalPocketEntry!.$2),
  );
  late final startAcross = offsetFromBase(widget.contact.across);
  late final position = LengthEditingController((
    unit: widget.editor.displayUnit,
    increment: null,
  ), startDistance);
  late final acrossPosition = LengthEditingController((
    unit: widget.editor.displayUnit,
    increment: null,
  ), startAcross);
  late final pitch = LengthEditingController((
    unit: widget.editor.displayUnit,
    increment: null,
  ), widget.editor.connectionRuler.pitch);
  late final pocketPitch = LengthEditingController(
    (
      unit: widget.editor.displayUnit,
      increment: widget.editor.displayUnit == LengthUnit.millimeter ? 1 : null,
    ),
    widget.editor.displayUnit == LengthUnit.millimeter
        ? widget.editor.pocketCustomStep.roundToDouble()
        : widget.editor.pocketCustomStep,
  );
  @override
  void dispose() {
    position.dispose();
    acrossPosition.dispose();
    pitch.dispose();
    pocketPitch.dispose();
    super.dispose();
  }

  ConnectionClick slotInPanel = ConnectionClick.plain;
  late Map<ConnectionClick, FittingChoice> liveValues =
      widget.editor.connectionFittings;
  void changed() {
    setState(() {});
    if (widget.panel && widget.editing == null) {
      final step = pitch.millimeters;
      final validStep = step != null && step >= .001 && step <= 1e8;
      widget.editor.hasChosenConnectionFittings = true;
      widget.editor.beginConnection(
        choices,
        back,
        validStep ? step : widget.editor.connectionRuler.pitch,
      );
      liveValues = widget.editor.connectionFittings;
    }
  }

  void assign(ConnectionClick click, FittingChoice fitting) {
    if (fitting.kind != ConnectionKind.pocket &&
        widget.editor.pickingPocketFace) {
      widget.editor.togglePocketFacePick();
    }
    if (widget.panel &&
        widget.editing == null &&
        fitting.kind == ConnectionKind.pocket) {
      widget.editor.fitRequested = true;
    }
    choices[click] = fitting;
    changed();
  }

  Widget pocketSettings({required bool editing}) {
    final e = widget.editor, s = context.strings;
    final pick = editing
        ? editPocketEntry == null
              ? e.pocketPlacementFace
              : e.pocketFaceFor(editPocketEntry!.$1, editPocketEntry!.$2)
        : e.pocketPlacementFace;
    final unit = e.displayUnit;
    final format = unit.formatStockLength;
    final symbol = unit.symbol;
    String spacingLabel(PocketSpacing spacing) => switch (spacing) {
      PocketSpacing.automatic => '${s.automatic} · Kreg',
      PocketSpacing.custom => s.pocketCustomSpacing,
      _ =>
        '${format(unit == LengthUnit.millimeter ? spacing.millimeters!.roundToDouble() : spacing.millimeters!)} $symbol · ${switch (spacing) {
          PocketSpacing.close => 'B–C',
          PocketSpacing.middle => 'A–B',
          _ => 'A–C',
        }}',
    };
    final row = pick?.$1.pocketRow(pick.$2);
    final range = row == null
        ? null
        : pick!.$1.limits(row, pick.$1.pocketAxis(pick.$2));
    final layout = range == null
        ? null
        : e.pocketSpacing.layout(
            range.$2 - range.$1,
            ConnectionFitting.pocket.diameter,
            e.pocketCustomStep,
            unit: unit,
          );
    final nearInset = layout == null ? '' : format(layout.inset);
    final farInset = layout == null ? '' : format(layout.farInset);
    final insets = nearInset == farInset ? nearInset : '$nearInset / $farInset';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (pick != null)
          Text(
            '${s.drillingFace} · ${pick.$1.part.name} · ${drillSideLabel(pick.$1.part, pick.$2)}',
          ),
        if (widget.panel)
          DeskButton(
            key: const ValueKey('pocket-pick-face'),
            icon: const Icon(PhosphorIconsRegular.crosshair, size: 16),
            active: e.pickingPocketFace,
            onPressed: e.togglePocketFacePick,
            label: Text(s.onDrawing),
          ),
        if (!editing) ...[
          Text(
            s.pocketSpacing,
            style: TextStyle(fontSize: 12, color: context.colors.muted),
          ),
          MenuChoice<PocketSpacing>(
            expanded: true,
            key: const ValueKey('pocket-spacing'),
            label: spacingLabel(e.pocketSpacing),
            title: s.pocketSpacing,
            selected: e.pocketSpacing,
            items: [
              for (final spacing in PocketSpacing.values)
                (spacing, spacingLabel(spacing)),
            ],
            change: (spacing) {
              if (spacing == PocketSpacing.custom) {
                pocketPitch.setMillimeters(
                  pocketPitch.input.round(e.pocketCustomStep),
                );
              }
              e.pocketSpacing = spacing;
              e.refresh();
            },
          ),
          if (e.pocketSpacing == PocketSpacing.custom)
            DraftLengthField(
              pocketPitch,
              () {
                setState(() {});
                final step = pocketPitch.millimeters;
                if (step != null &&
                    step >= ConnectionFitting.pocket.diameter &&
                    step <= 1e8) {
                  e.pocketCustomStep = step;
                  e.refresh();
                }
              },
              error:
                  pocketPitch.millimeters == null ||
                      pocketPitch.millimeters! <
                          ConnectionFitting.pocket.diameter ||
                      pocketPitch.millimeters! > 1e8
                  ? s.connectionSizeDoesNotFit
                  : null,
              key: const ValueKey('pocket-custom-spacing'),
            ),
          if (layout != null && layout.count == 0)
            Text(
              s.connectionDoesNotFit,
              style: TextStyle(color: context.colors.danger),
            ),
          if (layout != null && layout.count > 0)
            Text(
              [
                s.pocketEdgeInset('$insets $symbol'),
                if (layout.count > 1)
                  '${s.pocketSpacing} ${format(layout.step)} $symbol',
              ].join(' · '),
              style: TextStyle(fontSize: 12, color: context.colors.muted),
            ),
        ],
      ],
    );
  }

  @override
  void didUpdateWidget(_ConnectionPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.panel &&
        widget.editing == null &&
        !identical(liveValues, widget.editor.connectionFittings)) {
      liveValues = widget.editor.connectionFittings;
      choices.addAll(liveValues);
      back = widget.editor.connectionBack;
      pitch.setMillimeters(widget.editor.connectionRuler.pitch);
    }
  }

  Future<void> editSize(
    ConnectionClick click,
    ConnectionFitting fitting,
  ) async {
    final result = await showDeskDialog<ConnectionFitting>(
      context: context,
      builder: (_) => _ConnectionSizeDialog(
        fitting,
        widget.contact,
        widget.editor.displayUnit,
        widget.editing == null ? click : null,
      ),
    );
    if (result != null && mounted) assign(click, result);
  }

  void selectKind(ConnectionClick click, ConnectionKind kind) {
    if (kind == choices[click]!.kind) return;
    final options = available.where((f) => f.kind == kind);
    final preset =
        options.where(defaultFittings.values.contains).firstOrNull ??
        options.firstOrNull;
    if (preset != null) {
      assign(click, preset);
    } else {
      editSize(
        click,
        kind == ConnectionKind.woodScrew
            ? ConnectionFitting.woodScrew
            : defaultFittings.values.firstWhere((f) => f.kind == kind),
      );
    }
  }

  Widget assignments() => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(12.5) / 12.5;
      final width = (box.maxWidth - 16) / scale;
      return DeskPropertyGroup(
        rows: [
          for (final click
              in widget.editing == null
                  ? ConnectionClick.values
                  : const [ConnectionClick.plain])
            slot(click, width: width, scale: scale),
        ],
      );
    },
  );

  Widget slot(
    ConnectionClick click, {
    required double width,
    required double scale,
  }) {
    final s = context.strings;
    final fitting = choices[click]!;
    final sizes = available.where((f) => f.kind == fitting.kind).toList();
    if (!sizes.contains(fitting)) sizes.insert(0, fitting);
    final rowLabel = widget.editing == null ? click.label : s.savedFitting;
    final gesture = Text(
      rowLabel,
      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
    );
    final kindMenu = MenuChoice<ConnectionKind>(
      expanded: true,
      key: ValueKey('connection-kind-${click.name}'),
      title: '$rowLabel · ${fitting.kind.label}',
      label: fitting.kind.label,
      selected: fitting.kind,
      items: [for (final kind in kinds) (kind, kind.label)],
      change: (kind) => selectKind(click, kind),
    );
    final canCustomize =
        fitting is ConnectionFitting &&
        widget.contact.allowsCustomSize(fitting.kind);
    final customButton = canCustomize
        ? DeskIcon(
            PhosphorIconsRegular.dotsThree,
            '${s.customConnectionSize} · ${fitting.familyLabel}',
            () => editSize(click, fitting),
            key: ValueKey('connection-custom-${click.name}'),
            size: 19,
          )
        : const SizedBox(width: 29);
    final showSize = canCustomize || fitting.kind == ConnectionKind.saved;
    final canChooseSize = sizes.any((item) => item != fitting);
    final size = !showSize
        ? null
        : canChooseSize
        ? MenuChoice<FittingChoice>(
            expanded: true,
            key: ValueKey('connection-size-${click.name}'),
            title: '$rowLabel · ${fitting.sizeLabel}',
            label: fitting.sizeLabel,
            compactLabel:
                fitting is ConnectionFitting &&
                    fitting.kind == ConnectionKind.minifix &&
                    !fitting.maxifix
                ? fitting.sizeLabel.replaceFirst('${fitting.familyLabel} ', '')
                : null,
            selected: fitting,
            items: [for (final item in sizes) (item, item.sizeLabel)],
            change: (item) => assign(click, item),
          )
        : Text(
            fitting.sizeLabel,
            style: TextStyle(fontSize: 12.5, color: context.colors.muted),
          );
    if (widget.panel) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Text(
            s.fittingType,
            style: TextStyle(fontSize: 12, color: context.colors.muted),
          ),
          kindMenu,
          if (size != null) ...[
            Text(
              s.fittingSize,
              style: TextStyle(fontSize: 12, color: context.colors.muted),
            ),
            size,
          ],
          if (canCustomize)
            DeskButton(
              plain: true,
              onPressed: () => editSize(click, fitting),
              child: Text(s.customConnectionSize),
            ),
        ],
      );
    }
    final fields = width < 285 && size != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: controlGap,
            children: [
              kindMenu,
              Row(
                spacing: controlGap,
                children: [
                  Expanded(child: size),
                  customButton,
                ],
              ),
            ],
          )
        : Row(
            spacing: controlGap,
            children: [
              Expanded(child: kindMenu),
              if (size != null) Expanded(child: size),
              customButton,
            ],
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      child: width >= 410
          ? Row(
              spacing: 8,
              children: [
                SizedBox(width: 75 * scale, child: gesture),
                Expanded(child: fields),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: controlGap,
              children: [gesture, fields],
            ),
    );
  }

  Future<void> openLibrary() async {
    if (!await showFittingLibrary(context, widget.editor.fittingLibrary) ||
        !mounted) {
      return;
    }
    setState(() {
      for (final click in ConnectionClick.values) {
        final old = choices[click];
        if (old is FittingTemplate) {
          choices[click] =
              available
                  .whereType<FittingTemplate>()
                  .where((t) => t.id == old.id)
                  .firstOrNull ??
              initial(click);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final step = pitch.millimeters;
    final editing = widget.editing, distance = position.millimeters;
    final choice = choices[ConnectionClick.plain]!;
    final defaultPocket = widget.editor.pocketPlacementFace;
    final replacementEntry =
        editPocketEntry ??
        (defaultPocket == null
            ? null
            : (defaultPocket.$1.part.id, defaultPocket.$2));
    final hasAcross =
        editing != null &&
        choice.kind != ConnectionKind.pocket &&
        widget.contact.usesBothAxes(choice);
    final across = acrossPosition.millimeters;
    final dirty =
        choice != widget.originalChoice ||
        back != originalBack ||
        editPocketEntry != originalPocketEntry ||
        distance != startDistance ||
        hasAcross && across != startAcross;
    final replacement =
        dirty &&
            editing != null &&
            distance != null &&
            (!hasAcross || across != null)
        ? widget.editor.fittingReplacement(
            editing,
            choice,
            back,
            distance - startDistance,
            acrossOffset: hasAcross ? across! - startAcross : 0,
            pocketEntry: choice.kind == ConnectionKind.pocket
                ? replacementEntry
                : null,
          )
        : null;
    final active = editing == null && !widget.panel
        ? choices.values
        : [choices[editing == null ? slotInPanel : ConnectionClick.plain]!];
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text(
          '${widget.contact.part.name} · ${widget.contact.mate.name}',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        if (active.whereType<FittingTemplate>().any((t) => t.needsDepth))
          Text(
            s.fittingDepthNeeded,
            style: TextStyle(color: context.colors.muted),
          ),
        if (kinds.isEmpty)
          Text(s.connectionLayoutUnavailable)
        else ...[
          if (widget.panel) ...[
            if (editing == null)
              DeskSegments(slotInPanel, {
                ConnectionClick.plain: s.connectionClick,
                ConnectionClick.alt: 'Alt',
                ConnectionClick.shift: 'Shift',
              }, (v) => setState(() => slotInPanel = v)),
            slot(
              editing == null ? slotInPanel : ConnectionClick.plain,
              width: 180,
              scale: 1,
            ),
          ] else
            assignments(),
          if (replacement?.issue case final issue?)
            Text(issue, style: TextStyle(color: context.colors.danger)),
          if (!active.every(supports))
            Text(
              s.connectionSizeDoesNotFit,
              style: TextStyle(color: context.colors.danger),
            ),
          if (active.any((f) => f.kind == ConnectionKind.pocket) &&
              (widget.panel || editing != null))
            pocketSettings(editing: editing != null),
          if (active.any((f) => f.kind == ConnectionKind.minifix))
            Row(
              spacing: 12,
              children: [
                Expanded(child: Text(s.drillingFace)),
                Flexible(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: DeskSegments(back, {false: s.faceA, true: s.faceB}, (
                      v,
                    ) {
                      back = v;
                      changed();
                    }),
                  ),
                ),
              ],
            ),
          if (editing != null ||
              active.any((f) => f.kind != ConnectionKind.pocket))
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Text(
                    editing == null
                        ? s.markPitch
                        : hasAcross
                        ? 'X · ${s.measureDatum}'
                        : s.baseDistance,
                  ),
                ),
                SizedBox(
                  width: 85,
                  child: DraftLengthField(
                    editing == null ? pitch : position,
                    changed,
                    key: ValueKey(
                      editing == null
                          ? 'connection-tool-pitch'
                          : 'connection-edit-position',
                    ),
                  ),
                ),
              ],
            ),
          if (hasAcross)
            Row(
              spacing: 12,
              children: [
                Expanded(child: Text('Y · ${s.measureDatum}')),
                SizedBox(
                  width: 85,
                  child: DraftLengthField(
                    acrossPosition,
                    changed,
                    key: const ValueKey('connection-edit-across'),
                  ),
                ),
              ],
            ),
        ],
      ],
    );
    if (widget.panel) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          content,
          if (editing != null)
            DeskButton(
              primary: true,
              onPressed: replacement?.project == null
                  ? null
                  : () => _applyFitting(
                      widget.editor,
                      replacement!.project!,
                      replacement.point!,
                    ),
              child: Text(s.apply),
            ),
        ],
      );
    }
    return DeskDialog(
      maxWidth: 556,
      title: Text(editing == null ? s.connectionsTool : s.editConnectionTitle),
      content: content,
      leadingAction: editing != null
          ? null
          : DeskButton(
              icon: const Icon(PhosphorIconsRegular.books, size: 15),
              label: Text(s.fittingLibrary),
              onPressed: openLibrary,
            ),
      actions: [
        DeskButton(
          plain: true,
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        if (editing != null)
          DeskButton(
            primary: true,
            onPressed: replacement?.project == null
                ? null
                : () => Navigator.pop(context, (
                    replacement!.project!,
                    replacement.point!,
                  )),
            child: Text(s.apply),
          )
        else
          DeskButton(
            primary: true,
            onPressed:
                kinds.isEmpty ||
                    !choices.values.every(supports) ||
                    choices.values.whereType<FittingTemplate>().any(
                      (t) => t.needsDepth,
                    ) ||
                    step == null ||
                    step < .001 ||
                    step > 1e8
                ? null
                : () => Navigator.pop(context, (
                    fittings: choices,
                    back: back,
                    pitch: step,
                  )),
            child: Text(s.placeOnDrawing),
          ),
      ],
    );
  }
}

class _ConnectionSizeDialog extends StatefulWidget {
  const _ConnectionSizeDialog(
    this.fitting,
    this.contact,
    this.unit,
    this.click,
  );
  final ConnectionFitting fitting;
  final PartContact contact;
  final LengthUnit unit;
  final ConnectionClick? click;
  @override
  State<_ConnectionSizeDialog> createState() => _ConnectionSizeDialogState();
}

class _ConnectionSizeDialogState extends State<_ConnectionSizeDialog> {
  LengthEditingController field(double value) =>
      LengthEditingController((unit: widget.unit, increment: null), value);
  late final diameter = field(widget.contact.diameterFor(widget.fitting));
  late final length = field(widget.fitting.length);
  late final pilot = field(widget.fitting.pilot);
  @override
  void dispose() {
    diameter.dispose();
    length.dispose();
    pilot.dispose();
    super.dispose();
  }

  Widget measure(String label, LengthEditingController controller) => Row(
    spacing: 12,
    children: [
      Expanded(child: Text(label)),
      SizedBox(
        width: 98,
        child: Semantics(
          label: label,
          child: DraftLengthField(controller, () => setState(() {})),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final base = widget.fitting;
    final screw =
        base.kind == ConnectionKind.confirmat ||
        base.kind == ConnectionKind.woodScrew;
    final d = diameter.millimeters,
        l = length.millimeters,
        p = pilot.millimeters;
    ConnectionFitting? result;
    String? issue;
    if (d == null ||
        d <= 0 ||
        l == null ||
        l <= 0 ||
        (screw && (p == null || p <= 0))) {
      issue = s.connectionSizePositive;
    } else if (screw && p! >= d) {
      issue = s.connectionPilotSmaller;
    } else {
      result = switch (base.kind) {
        ConnectionKind.confirmat => ConnectionFitting.confirmat(d, l, p!),
        ConnectionKind.woodScrew => ConnectionFitting.screw(d, l, p!),
        ConnectionKind.dowel => ConnectionFitting.dowel(l, diameter: d),
        ConnectionKind.minifix => ConnectionFitting.cam(
          d,
          l,
          maxifix: base.maxifix,
        ),
        _ => throw StateError('No editable dimensions for ${base.kind}'),
      };
      if (!widget.contact.supports(result)) {
        final c = widget.contact;
        issue =
            base.kind == ConnectionKind.woodScrew &&
                l - c.mate.size[c.mateFace ~/ 2] < d
            ? s.screwEntryThickness(
                c.mate.name,
                mm(c.mate.size[c.mateFace ~/ 2]),
              )
            : s.connectionSizeDoesNotFit;
      }
    }
    final cam = base.kind == ConnectionKind.minifix;
    return DeskDialog(
      maxWidth: 370,
      title: Text([base.familyLabel, ?widget.click?.label].join(' · ')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          measure(cam ? s.camHousingDiameter : s.holeDiameter, diameter),
          measure(cam ? s.camCenterInset : s.length, length),
          if (screw) measure(s.connectionPilotDiameter, pilot),
          if (issue != null)
            Text(issue, style: TextStyle(color: context.colors.danger)),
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
          onPressed: issue == null
              ? () => Navigator.pop(context, result)
              : null,
          child: Text(s.apply),
        ),
      ],
    );
  }
}
