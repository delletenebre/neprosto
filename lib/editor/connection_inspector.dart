part of 'connection_picker.dart';

class ConnectionInspector extends StatelessWidget {
  const ConnectionInspector(this.editor, {super.key});
  final Editor editor;

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final selected = editor.selectedFitting, joint = editor.selectedContact;
    final choice = selected?.choice(editor.project, editor.fittingLibrary);
    return ColoredBox(
      color: context.colors.panel,
      child: ListView(
        key: const ValueKey('connection-inspector'),
        padding: const EdgeInsets.all(12),
        children: [
          Text(
            s.connectionsTool,
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 4),
          Text(
            selected?.label ??
                (editor.placingConnections ? s.placingHardware : s.selectJoint),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
          ),
          const SizedBox(height: 12),
          if (joint != null &&
              editor.placingConnections &&
              (selected == null || choice != null))
            _ConnectionPicker(
              editor,
              joint,
              panel: true,
              editing: selected,
              originalChoice: choice,
              key: ValueKey((
                joint.part.id,
                joint.mate.id,
                selected,
                editor.displayUnit,
              )),
            )
          else if (selected != null)
            DeskButton(
              onPressed: () => editInstalledConnection(context, editor),
              child: Text(s.editConnection),
            )
          else
            Text(s.connectionSelectToEdit),
          if (selected != null) ...[
            if (editor.blockedFittingMove?.issue case final issue?)
              Text(
                issue == s.boreCollision ? s.fittingOverlap : issue,
                style: TextStyle(color: context.colors.danger),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                DeskButton(
                  onPressed: () {
                    if (joint == null) {
                      showPanelHoles(
                        context,
                        editor,
                        editor.project.byId[selected.refs.keys.first]!,
                        spatial: true,
                      );
                    } else {
                      editor.connectionRowOrigin = selected.position;
                      editor.selectedFitting = null;
                      editor.refresh();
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
            if (joint != null && editor.placingConnections) ...[
              const SizedBox(height: 8),
              Text(
                s.fittingMoveHint(
                  editor.step.label(editor.displayUnit),
                  primaryModifierLabel,
                ),
                style: TextStyle(fontSize: 12, color: context.colors.muted),
              ),
            ],
          ],
          if (editor.placingConnections) ...[
            const Divider(height: 26),
            Text(
              s.snapLabel,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            ConnectionSnapControl(editor),
            const SizedBox(height: 14),
            Text(
              s.dimensionsOnDrawing,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            ConnectionMeasureControl(editor),
          ],
          const SizedBox(height: 14),
          Center(
            child: DeskButton(
              icon: const Icon(PhosphorIconsRegular.books, size: 16),
              label: Text(s.fittingLibrary),
              onPressed: () async {
                if (!await showFittingLibrary(context, editor.fittingLibrary)) {
                  return;
                }
                final current = editor.selectedContact;
                if (current != null &&
                    editor.placingConnections &&
                    editor.selectedFitting == null) {
                  editor.beginConnection(
                    editor.fittingsFor(current),
                    editor.connectionBack,
                    editor.connectionRuler.pitch,
                  );
                } else {
                  editor.refresh();
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

class ConnectionSnapControl extends StatelessWidget {
  const ConnectionSnapControl(this.editor, {super.key});
  final Editor editor;
  @override
  Widget build(BuildContext context) => DeskSegments(
    editor.snapConnectionCenters,
    {
      false: context.strings.snapStepOnly,
      true: context.strings.snapStepCenters,
    },
    (v) {
      editor.snapConnectionCenters = v;
      editor.refresh();
    },
    key: const ValueKey('connection-snap-mode'),
  );
}

class ConnectionMeasureControl extends StatelessWidget {
  const ConnectionMeasureControl(this.editor, {super.key});
  final Editor editor;
  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final labels = {
      ConnectionMeasure.nearest: s.measureNeighbor,
      ConnectionMeasure.edges: s.measureEdges,
      ConnectionMeasure.datum: s.measureDatum,
    };
    return MenuChoice<ConnectionMeasure>(
      key: const ValueKey('connection-measure'),
      label: labels[editor.connectionMeasure]!,
      title: s.dimensionsOnDrawing,
      selected: editor.connectionMeasure,
      items: [for (final e in labels.entries) (e.key, e.value)],
      change: (next) {
        editor.connectionMeasure = next;
        editor.refresh();
      },
    );
  }
}
