import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'controller.dart';
import 'controls.dart';
import 'fitting_library_dialog.dart';
import 'desktop.dart';
import 'model.dart';
import 'palette.dart';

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
  editor.beginConnection(result.fittings, result.back, result.pitch);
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
  const _ConnectionPicker(this.editor, this.contact);
  final Editor editor;
  final PartContact contact;
  @override
  State<_ConnectionPicker> createState() => _ConnectionPickerState();
}

class _ConnectionPickerState extends State<_ConnectionPicker> {
  List<FittingChoice> get available => <FittingChoice>[
    ...ConnectionFitting.values,
    ...widget.editor.fittingLibrary.templates,
  ].where(widget.contact.supports).toList();
  Set<ConnectionKind> get kinds => {
    ...available.map((f) => f.kind),
    ...ConnectionKind.values.where(widget.contact.allowsCustomSize),
  };
  late final choices = {
    for (final click in ConnectionClick.values) click: initial(click),
  };
  FittingChoice initial(ConnectionClick click) {
    final previous = widget.editor.connectionFittings[click]!;
    if (previous is ConnectionFitting && widget.contact.supports(previous)) {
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

  late bool back = widget.editor.connectionBack;
  late final pitch = LengthEditingController((
    unit: widget.editor.displayUnit,
    increment: null,
  ), widget.editor.connectionRuler.pitch);
  @override
  void dispose() {
    pitch.dispose();
    super.dispose();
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
        click,
      ),
    );
    if (result != null && mounted) setState(() => choices[click] = result);
  }

  Widget slot(ConnectionClick click) {
    final fitting = choices[click]!;
    final sizes = available.where((f) => f.kind == fitting.kind);
    final custom =
        fitting is ConnectionFitting &&
        widget.contact.allowsCustomSize(fitting.kind);
    final customEntry = sizes.contains(fitting) ? null : fitting;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        SizedBox(width: 90, child: Text(click.label)),
        MenuChoice<ConnectionKind>(
          key: ValueKey('connection-kind-${click.name}'),
          label: fitting.kind.label,
          selected: fitting.kind,
          items: [for (final kind in kinds) (kind, kind.label)],
          change: (kind) {
            if (kind == fitting.kind) return;
            final options = available.where((f) => f.kind == kind);
            final preset =
                options.where(defaultFittings.values.contains).firstOrNull ??
                options.firstOrNull;
            if (preset != null) {
              setState(() => choices[click] = preset);
            } else {
              editSize(
                click,
                defaultFittings.values.firstWhere((f) => f.kind == kind),
              );
            }
          },
        ),
        if (custom || fitting.kind == ConnectionKind.saved || sizes.length > 1)
          MenuChoice<FittingChoice?>(
            key: ValueKey('connection-size-${click.name}'),
            label: fitting.sizeLabel,
            selected: fitting,
            items: [
              for (final f in sizes) (f, f.sizeLabel),
              if (custom) (customEntry, context.strings.customConnectionSize),
            ],
            change: (f) {
              if (custom && f == customEntry) {
                editSize(click, fitting);
              } else if (f != null) {
                setState(() => choices[click] = f);
              }
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final step = pitch.millimeters;
    return DeskDialog(
      maxWidth: 475,
      title: Text(s.connectionsTool),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text(
            '${widget.contact.part.name} · ${widget.contact.mate.name}',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: DeskButton(
              icon: const Icon(Icons.library_books_outlined, size: 16),
              label: Text(s.fittingLibrary),
              onPressed: () async {
                if (await showFittingLibrary(
                      context,
                      widget.editor.fittingLibrary,
                    ) &&
                    mounted) {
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
              },
            ),
          ),
          if (choices.values.whereType<FittingTemplate>().any(
            (t) => t.needsDepth,
          ))
            Text(
              s.fittingDepthNeeded,
              style: TextStyle(color: context.colors.muted),
            ),
          if (kinds.isEmpty)
            Text(s.connectionLayoutUnavailable)
          else ...[
            for (final click in ConnectionClick.values) slot(click),
            if (!choices.values.every(widget.contact.supports))
              Text(
                s.connectionSizeDoesNotFit,
                style: TextStyle(color: context.colors.danger),
              ),
            if (choices.values.any(
              (f) =>
                  f.kind == ConnectionKind.minifix ||
                  f.kind == ConnectionKind.pocket,
            ))
              DeskSegments(back, {
                false: s.faceA,
                true: s.faceB,
              }, (v) => setState(() => back = v)),
            Row(
              spacing: 12,
              children: [
                Expanded(child: Text(s.markPitch)),
                SizedBox(
                  width: 85,
                  child: DraftLengthField(
                    pitch,
                    () => setState(() {}),
                    key: const ValueKey('connection-tool-pitch'),
                  ),
                ),
              ],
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
          onPressed:
              kinds.isEmpty ||
                  !choices.values.every(widget.contact.supports) ||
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
  final ConnectionClick click;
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
    final d = diameter.millimeters,
        l = length.millimeters,
        p = pilot.millimeters;
    ConnectionFitting? result;
    String? issue;
    if (d == null ||
        d <= 0 ||
        l == null ||
        l <= 0 ||
        (base.kind == ConnectionKind.confirmat && (p == null || p <= 0))) {
      issue = s.connectionSizePositive;
    } else if (base.kind == ConnectionKind.confirmat && p! >= d) {
      issue = s.connectionPilotSmaller;
    } else {
      result = switch (base.kind) {
        ConnectionKind.confirmat => ConnectionFitting.confirmat(d, l, p!),
        ConnectionKind.dowel => ConnectionFitting.dowel(l, diameter: d),
        ConnectionKind.minifix => ConnectionFitting.cam(
          d,
          l,
          maxifix: base.maxifix,
        ),
        _ => throw StateError('No editable dimensions for ${base.kind}'),
      };
      if (!widget.contact.supports(result)) issue = s.connectionSizeDoesNotFit;
    }
    final cam = base.kind == ConnectionKind.minifix;
    return DeskDialog(
      maxWidth: 370,
      title: Text('${base.familyLabel} · ${widget.click.label}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          measure(cam ? s.camHousingDiameter : s.holeDiameter, diameter),
          measure(cam ? s.camCenterInset : s.length, length),
          if (base.kind == ConnectionKind.confirmat)
            measure(s.connectionPilotDiameter, pilot),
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
