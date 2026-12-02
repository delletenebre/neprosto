import 'dart:math' as math;
import 'dart:ui' show PictureRecorder;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' as m;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart'
    show PhosphorIconsRegular;

import '../l10n/strings.dart';
import 'canvas_navigation.dart';
import 'controller.dart';
import 'connection_inspection.dart';
import 'desktop.dart';
import 'drawing.dart';
import 'drawing_text.dart';
import 'print_image.dart' if (dart.library.js_interop) 'print_image_web.dart';
import 'exploded_annotations.dart';
import 'exploded_print.dart';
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

Future<Map<ViewAngle, Uint8List>> _renderAssemblyViews(Project project) async {
  final model = Project(project.name, project.visibleGeometry.beams);
  final points = model.beams.expand((part) => part.corners).toList();
  const size = Size(420, 245);
  const resolution = 3;
  final cameras = {
    for (final view in [
      ViewAngle.iso,
      ViewAngle.top,
      ViewAngle.front,
      ViewAngle.right,
    ])
      view: Camera()..view(view),
  };
  cameras[ViewAngle.iso]!
    ..yaw = -math.pi / 4
    ..pitch = math.atan(math.sqrt(.5));
  for (final camera in cameras.values) {
    camera.fitPoints(points, size);
  }
  final orthographicScale = [
    ViewAngle.top,
    ViewAngle.front,
    ViewAngle.right,
  ].map((view) => cameras[view]!.scale).reduce(math.min);
  final views = <ViewAngle, Uint8List>{};
  for (final entry in cameras.entries) {
    final camera = entry.value;
    if (entry.key != ViewAngle.iso) camera.scale = orthographicScale;
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..scale(resolution.toDouble());
    canvas.drawColor(const Color(0xffffffff), BlendMode.src);
    DrawingPainter(
      scene: Scene(model, camera, size),
      selection: const {},
      dimensions: false,
    ).paint(canvas, size);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(
        (size.width * resolution).round(),
        (size.height * resolution).round(),
      );
      try {
        views[entry.key] = await encodePrintImage(image);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
  return views;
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
  static const maxAmount = 2.0;
  late final offsets = _explodedOffsets(widget.parts, widget.selection);
  late final amount = ValueNotifier(widget.editor.explosionAmount);
  late Project exploded = frame(amount.value);
  // Stationary parts already appear at their assembled positions in the solid drawing.
  late final assembled = Project(
    widget.parts.name,
    offsets.keys.map((id) => widget.parts.byId[id]!),
  );
  late final assembledPoints = assembled.beams
      .expand((b) => b.corners)
      .toList();
  late final depthPoints = [
    ...assembledPoints,
    for (final part in frame(maxAmount).beams) ...part.corners,
  ];
  final inspectionKey = GlobalKey<ConnectionInspectionState>();
  final drawingKey = GlobalKey();
  late final groups = explodedPartGroups(
    widget.editor.project.beams,
    widget.editor.lengthInput,
    includedIds: offsets.keys.toSet(),
  );
  bool printing = false;
  String? printError;
  Size? framedSize;
  bool manuallyFramed = false;
  void navigate(VoidCallback move) => setState(() {
    manuallyFramed = true;
    move();
  });

  Vector3? pivot;
  Camera get camera => widget.camera;

  Future<void> printDrawing() async {
    if (printing) return;
    setState(() {
      printing = true;
      printError = null;
    });
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final boundary =
          drawingKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final strings = context.strings;
      final name = widget.parts.name;
      final editor = widget.editor;
      final project = editor.project;
      final input = editor.lengthInput;
      final anglePrecision = editor.step.anglePrecision;
      final templates = editor.fittingLibrary.templates;
      final legend = widget.editor.showExplodedLegend
          ? groups
          : <ExplodedPartGroup>[];
      final dimensions = widget.editor.showExplodedDimensions;
      final spacing = amount.value;
      final image = await boundary.toImage(
        pixelRatio: math.min(4, 4000 / boundary.size.longestSide),
      );
      late Uint8List picture;
      try {
        picture = await encodePrintImage(image);
      } finally {
        image.dispose();
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final assembly = await _renderAssemblyViews(project);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final job = (
        project: project,
        input: input,
        anglePrecision: anglePrecision,
        templates: templates,
        strings: strings,
        image: picture,
        assembly: assembly,
        legend: legend,
        dimensions: dimensions,
        amount: spacing,
      );
      final title = '$name · ${strings.explodedView}';
      final format = PdfPageFormat.a4.landscape;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
        // AppKit's dynamic layout callback waits on the platform thread.
        // Send the finished pages to the native print sheet in one call.
        final pdf = await explodedDrawingPdf(job, format);
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        await const MethodChannel('neprosto/print-drawing')
            .invokeMethod<bool>('print', {'document': pdf, 'name': title});
      } else {
        PdfPageFormat? lastFormat;
        late Future<Uint8List> document;
        await Printing.layoutPdf(
          name: title,
          format: format,
          onLayout: (format) {
            if (format != lastFormat) {
              lastFormat = format;
              // The Windows print driver uses a single device orientation per job.
              document = explodedDrawingPdf(
                job,
                format,
                fixedPaperOrientation:
                    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
              );
            }
            return document;
          },
        );
      }
    } catch (_) {
      if (mounted) printError = context.strings.drawingPrintError;
    } finally {
      if (mounted) setState(() => printing = false);
    }
  }

  void changeAmount(double value) {
    if (amount.value == value) return;
    widget.editor.explosionAmount = value;
    exploded = frame(value);
    amount.value = value;
  }

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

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

  Widget canvas(Scene scene, Widget? assembledLayer) {
    final editor = widget.editor;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          key: drawingKey,
          child: ColoredBox(
            color: context.colors.paper,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ?assembledLayer,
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
                    orbit: (delta) => navigate(
                      () => camera.orbit(delta, pivot ?? camera.target),
                    ),
                    pan: (delta) => navigate(() => camera.pan += delta),
                    zoom: (factor, at) =>
                        navigate(() => camera.zoom(factor, at, scene.size)),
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
                if (editor.showExplodedCodes || editor.showExplodedDimensions)
                  IgnorePointer(
                    child: CustomPaint(
                      painter: ExplodedAnnotations(
                        scene,
                        groups,
                        context.colors,
                        codes: editor.showExplodedCodes,
                        dimensions: editor.showExplodedDimensions,
                      ),
                    ),
                  ),
              ],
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
    );
  }

  Widget option(
    IconData icon,
    String label,
    bool value,
    ValueChanged<bool> change,
  ) => Semantics(
    toggled: value,
    child: DeskButton(
      active: value,
      icon: Icon(icon),
      label: Text(label),
      onPressed: () => setState(() => change(!value)),
    ),
  );

  Widget legend() {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border(left: BorderSide(color: colors.line)),
      ),
      child: ListView.separated(
        key: const ValueKey('exploded-legend'),
        primary: false,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        itemCount: groups.length,
        separatorBuilder: (_, _) => m.Divider(height: 1, color: colors.line),
        itemBuilder: (_, index) {
          final group = groups[index];
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: DefaultTextStyle(
              style: drawingLettering.copyWith(color: colors.ink),
              child: Row(
                spacing: controlGap,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 18),
                    child: Text(group.code),
                  ),
                  Expanded(child: Text(group.name)),
                  Text(context.strings.pieceCount(group.ids.length)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget drawingPane(bool showAssembled) {
    return ClipRect(
      child: LayoutBuilder(
        builder: (_, box) {
          final size = box.biggest;
          if (framedSize == null || framedSize != size && !manuallyFramed) {
            manuallyFramed = false;
            camera.fitPoints([
              ...assembledPoints,
              for (final part in exploded.beams) ...part.corners,
            ], size);
            framedSize = size;
          }
          final animation = ModalRoute.of(context)!.animation!;
          // Both drawings and the guides use one perspective throughout the animation.
          final projection = camera.copy()..includeDepth(depthPoints);
          return AnimatedBuilder(
            animation: Listenable.merge([animation, amount]),
            child: showAssembled
                ? IgnorePointer(
                    child: Opacity(
                      opacity: .32,
                      child: CustomPaint(
                        painter: DrawingPainter(
                          scene: Scene(assembled, projection, size),
                          colors: context.colors,
                          selection: const {},
                          dimensions: false,
                        ),
                      ),
                    ),
                  )
                : null,
            builder: (_, assembledLayer) {
              final t = MediaQuery.disableAnimationsOf(context)
                  ? 1.0
                  : Curves.easeInOutCubic.transform(animation.value);
              return canvas(
                Scene(
                  t == 1 ? exploded : frame(t * amount.value),
                  projection,
                  size,
                ),
                assembledLayer,
              );
            },
          );
        },
      ),
    );
  }

  Widget spacingControl(BuildContext context, double value) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 280),
    child: Row(
      spacing: 6,
      children: [
        Text(context.strings.explosionSpacing),
        Expanded(
          child: Semantics(
            label: context.strings.explosionSpacing,
            child: m.SliderTheme(
              data: m.SliderTheme.of(context).copyWith(
                trackHeight: 4,
                trackShape: const m.RoundedRectSliderTrackShape(),
                thumbShape: const m.RoundSliderThumbShape(
                  enabledThumbRadius: 7,
                  elevation: 1,
                ),
                overlayShape: const m.RoundSliderOverlayShape(
                  overlayRadius: 12,
                ),
              ),
              child: m.Slider(
                value: value,
                max: maxAmount,
                activeColor: EditorPalette.highlight,
                inactiveColor: context.colors.line,
                thumbColor: context.colors.ink,
                semanticFormatterCallback: (v) => '${(v * 100).round()}%',
                onChanged: changeAmount,
              ),
            ),
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            '${(value * 100).round()}%',
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final showAssembled = widget.editor.showAssembledModel;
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
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Wrap(
                spacing: controlGap,
                runSpacing: toolbarGap,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  option(
                    PhosphorIconsRegular.ruler,
                    s.partDimensions,
                    widget.editor.showExplodedDimensions,
                    (v) => widget.editor.showExplodedDimensions = v,
                  ),
                  option(
                    PhosphorIconsRegular.tag,
                    s.partCodes,
                    widget.editor.showExplodedCodes,
                    (v) => widget.editor.showExplodedCodes = v,
                  ),
                  option(
                    PhosphorIconsRegular.listBullets,
                    s.partLegend,
                    widget.editor.showExplodedLegend,
                    (v) => widget.editor.showExplodedLegend = v,
                  ),
                ],
              ),
            ),
            SizedBox(
              height: MediaQuery.sizeOf(context).height * .60,
              child: LayoutBuilder(
                builder: (_, box) => Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: drawingPane(showAssembled)),
                    if (widget.editor.showExplodedLegend)
                      SizedBox(
                        width: math.min(270, box.maxWidth * .36),
                        child: legend(),
                      ),
                  ],
                ),
              ),
            ),
            if (printError case final error?)
              Text(error, style: TextStyle(color: context.colors.danger)),
          ],
        ),
        leadingAction: Wrap(
          spacing: 16,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DeskButton(
              icon: Icon(
                showAssembled
                    ? PhosphorIconsRegular.eyeSlash
                    : PhosphorIconsRegular.eye,
              ),
              label: Text(
                showAssembled ? s.hideAssembledModel : s.showAssembledModel,
              ),
              onPressed: () => setState(
                () => widget.editor.showAssembledModel = !showAssembled,
              ),
            ),
            ValueListenableBuilder<double>(
              valueListenable: amount,
              builder: (_, value, _) => spacingControl(context, value),
            ),
          ],
        ),
        actions: [
          DeskButton(
            icon: printing
                ? const SizedBox.square(
                    dimension: 15,
                    child: Center(child: CupertinoActivityIndicator(radius: 7)),
                  )
                : const Icon(PhosphorIconsRegular.printer),
            label: Text(s.printDrawing),
            onPressed: printing ? null : printDrawing,
          ),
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
