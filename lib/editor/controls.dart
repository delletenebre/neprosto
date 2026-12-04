import '../l10n/strings.dart';
import 'palette.dart';
import 'platform_ui.dart';
import 'desk_text_field.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart'
    show PhosphorIconsRegular;

import 'drawing.dart';
import 'desktop.dart';

import 'package:cupertino_ui/cupertino_ui.dart' as cu;

import 'arithmetic.dart';
import 'model.dart';
import 'controller.dart';
import 'stock_axis.dart';
import 'step.dart';

const double inspectorFieldWidth = 92;

class PartOffsetRow extends StatelessWidget {
  const PartOffsetRow(
    this.axis,
    this.field, {
    this.fieldWidth = inspectorFieldWidth,
    super.key,
  });
  final int axis;
  final Widget field;
  final double fieldWidth;

  @override
  Widget build(BuildContext context) {
    final (label, icon) = switch (axis) {
      0 => (context.strings.xFromLeft, PhosphorIconsRegular.arrowRight),
      1 => (context.strings.yFromBack, PhosphorIconsRegular.arrowDownRight),
      _ => (context.strings.zFromFloor, PhosphorIconsRegular.arrowUp),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        spacing: controlGap,
        children: [
          Icon(icon, size: 15, color: context.colors.axisColor(axis)),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
          SizedBox(
            width: fieldWidth,
            child: Semantics(label: label, child: field),
          ),
        ],
      ),
    );
  }
}

class StockSizeRow extends StatelessWidget {
  const StockSizeRow(
    this.editor,
    this.axis,
    this.field, {
    this.trailing,
    this.fieldWidth = inspectorFieldWidth,
    super.key,
  });
  final Editor editor;
  final StockAxis axis;
  final Widget field;
  final Widget? trailing;
  final double fieldWidth;
  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => editor.markSize(axis.index, true),
    onExit: (_) => editor.markSize(axis.index, false),
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (v) => editor.markSize(axis.index, v, focus: true),
      child: StockPropertyRow(
        label: axis.label,
        symbol: axis.letter,
        color: context.colors.diagramColor(axis.color),
        field: field,
        fieldWidth: fieldWidth,
        trailing: trailing,
      ),
    ),
  );
}

class StockPropertyRow extends StatelessWidget {
  const StockPropertyRow({
    required this.label,
    required this.symbol,
    required this.color,
    required this.field,
    this.fieldWidth = inspectorFieldWidth,
    this.hint,
    this.trailing,
    super.key,
  });

  final String label, symbol;
  final Color color;
  final Widget field;
  final double fieldWidth;
  final String? hint;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      label,
      style: TextStyle(fontSize: 12, color: context.colors.ink),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .10),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                symbol,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: hint == null ? title : Tooltip(message: hint!, child: title),
          ),
          SizedBox(width: fieldWidth, child: field),
          if (trailing != null) const SizedBox(width: 6),
          ?trailing,
        ],
      ),
    );
  }
}

class PartOrientationFields extends StatelessWidget {
  const PartOrientationFields(
    this.part, {
    required this.onInclination,
    required this.onPlanAngle,
    this.onSubmitted,
    this.rotateButton,
    super.key,
  });

  final Beam part;
  final ValueChanged<double> onInclination, onPlanAngle;
  final VoidCallback? onSubmitted;
  final Widget? rotateButton;

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    Widget field(
      String name,
      String hint,
      double value,
      ValueChanged<double> change,
    ) => Semantics(
      label: hint,
      child: ValueBox(
        value,
        change,
        key: ValueKey('$name-${part.id}'),
        angle: true,
        exactAngle: true,
        signed: true,
        live: onSubmitted != null,
        onSubmitted: onSubmitted,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StockPropertyRow(
          label: s.partInclination,
          symbol: '∠',
          color: context.colors.caution,
          hint: s.partInclinationHint,
          field: field(
            'inclination',
            s.partInclinationHint,
            part.inclination,
            onInclination,
          ),
          trailing: rotateButton,
        ),
        StockPropertyRow(
          label: s.rotation,
          symbol: '↻',
          color: context.colors.diagramColor(const Color(0xff7650a0)),
          hint: s.partPlanAngleHint,
          field: field(
            'plan-angle',
            s.partPlanAngleHint,
            part.planAngle,
            onPlanAngle,
          ),
          trailing: rotateButton == null
              ? null
              : SizedBox.fromSize(size: DeskIcon.minimumSize),
        ),
      ],
    );
  }
}

Widget iconAction(
  IconData icon,
  String tip,
  VoidCallback? action, {
  bool active = false,
  double size = 18,
}) => DeskIcon(icon, tip, action, active: active, size: size);

Widget sizeLockButton(StockAxis axis, bool locked, VoidCallback? toggle) =>
    dimensionLockButton(axis.label, locked, toggle);

Widget dimensionLockButton(String label, bool locked, VoidCallback? toggle) =>
    iconAction(
      locked ? cu.CupertinoIcons.lock : cu.CupertinoIcons.lock_open,
      editorStrings.resizeLockHint(
        locked ? editorStrings.unlock : editorStrings.lock,
        label,
      ),
      toggle,
      active: locked,
      size: 15,
    );

Widget sectionTitle(String label, {Widget? trailing}) => Row(
  children: [
    Expanded(
      child: Text(
        label,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    ?trailing,
  ],
);

class Units extends InheritedWidget {
  const Units(
    this.input, {
    this.anglePrecision = AnglePrecision.initial,
    super.key,
    required super.child,
  });
  final LengthInput input;
  final AnglePrecision anglePrecision;
  static LengthInput of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Units>()?.input ??
      (unit: LengthUnit.millimeter, increment: null);
  @override
  bool updateShouldNotify(Units old) =>
      old.input != input || old.anglePrecision != anglePrecision;
  static AnglePrecision angleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Units>()?.anglePrecision ??
      AnglePrecision.initial;
}

/// Keeps untouched geometry exact while its text is shown at editing precision.
class LengthEditingController extends TextEditingController {
  LengthEditingController(this.input, double? value)
    : _original = value,
      super(text: value == null ? '' : input.format(value));

  final LengthInput input;
  double? _original;
  double? get millimeters => _original ?? input.parse(text);
  void edited() => _original = null;

  void setMillimeters(double? mm) {
    _original = mm;
    text = mm == null ? '' : input.format(mm);
  }
}

class DraftLengthField extends StatefulWidget {
  const DraftLengthField(
    this.controller,
    this.changed, {
    super.key,
    this.placeholder,
    this.onBlur,
    this.error,
  });
  final String? placeholder;
  final String? error;
  final VoidCallback? onBlur;
  final LengthEditingController controller;
  final VoidCallback changed;
  @override
  State<DraftLengthField> createState() => _DraftLengthFieldState();
}

class _DraftLengthFieldState extends State<DraftLengthField> {
  final focus = FocusNode();

  @override
  void initState() {
    super.initState();
    focus.addListener(normalize);
  }

  void normalize() {
    final field = widget.controller;
    if (focus.hasFocus) return;
    widget.onBlur?.call();
    if (field.millimeters case final mm?) {
      field.setMillimeters(mm);
    }
  }

  @override
  void dispose() {
    focus.removeListener(normalize);
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    final field = DeskTextField(
      controller: widget.controller,
      placeholder: widget.placeholder,
      focusNode: focus,
      onStep: (direction) {
        final field = widget.controller;
        final value = field.millimeters ?? 0;
        field.setMillimeters(
          field.input.round(value + direction * field.input.arrowStepMm),
        );
        widget.changed();
      },
      onChanged: (_) {
        widget.controller.edited();
        widget.changed();
      },
      onSubmitted: (text) {
        final field = widget.controller;
        final value = field.millimeters;
        if (widget.onBlur == null && value != null && !isNumberLiteral(text)) {
          field.setMillimeters(value);
        } else {
          focus.unfocus();
        }
      },
      suffix:
          error == null &&
              widget.placeholder != null &&
              widget.controller.text.isEmpty
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: Text(
                    widget.controller.input.unit.symbol,
                    style: TextStyle(fontSize: 12, color: context.colors.muted),
                  ),
                ),
                if (error != null)
                  Tooltip(
                    message: error,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: Icon(
                        PhosphorIconsRegular.warning,
                        size: 15,
                        color: context.colors.danger,
                      ),
                    ),
                  ),
              ],
            ),
    );
    if (error == null) return field;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(color: context.colors.danger, width: 1.25),
        borderRadius: BorderRadius.circular(5),
      ),
      child: field,
    );
  }
}

class ValueBox extends StatefulWidget {
  const ValueBox(
    this.value,
    this.changed, {
    super.key,
    this.angle = false,
    this.exactAngle = false,
    this.exactLength = false,
    this.formatValue,
    this.signed = false,
    this.live = false,
    this.autofocus = false,
    this.enabled = true,
    this.editOnFocus = false,
    this.onSubmitted,
    this.onValidityChanged,
    this.onFocusChanged,
    this.onCleared,
    this.placeholder,
  });
  final double? value;
  final String? placeholder;
  final String Function(double)? formatValue;
  final bool angle, exactAngle, exactLength, signed, live, autofocus, enabled;
  final bool editOnFocus;
  final VoidCallback? onSubmitted, onCleared;
  final ValueChanged<bool>? onValidityChanged;
  final ValueChanged<bool>? onFocusChanged;
  final ValueChanged<double> changed;
  @override
  State<ValueBox> createState() => _ValueBoxState();
}

class _ValueBoxState extends State<ValueBox> {
  final text = TextEditingController();
  LengthInput input = (unit: LengthUnit.millimeter, increment: null);
  LengthInput get lengthInput =>
      widget.exactLength ? (unit: input.unit, increment: null) : input;
  AnglePrecision anglePrecision = AnglePrecision.initial;
  bool edited = false;
  String format(double? n) {
    if (n == null) return '';
    if (widget.formatValue case final formatter?) return formatter(n);
    if (widget.angle && widget.exactAngle) return formatPreciseAngle(n);
    return widget.angle ? anglePrecision.format(n) : lengthInput.format(n);
  }

  bool get cleared => widget.onCleared != null && text.text.trim().isEmpty;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Units.of(context);
    final nextAngle = Units.angleOf(context);
    if (text.text.isEmpty ||
        next != input ||
        (widget.angle && nextAngle != anglePrecision)) {
      input = next;
      anglePrecision = nextAngle;
      edited = false;
      text.text = format(widget.value);
    }
  }

  final focus = FocusNode();
  void arrow(int direction) {
    final base = parse(text.text) ?? widget.value ?? 0;
    final n = widget.angle
        ? widget.exactAngle
              ? base + direction * anglePrecision.increment
              : anglePrecision.round(
                  base + direction * anglePrecision.increment,
                )
        : lengthInput.round(base + direction * input.arrowStepMm);
    if (n.abs() <= 1e8 && (widget.signed || n > 0)) {
      text.text = format(n);
      text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: text.text.length,
      );
      widget.changed(n);
      widget.onValidityChanged?.call(true);
    }
  }

  @override
  void initState() {
    super.initState();
    focus.addListener(_focus);
  }

  void _focus() {
    widget.onFocusChanged?.call(focus.hasFocus);
    if (mounted) setState(() {});
    if (focus.hasFocus) {
      text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: text.text.length,
      );
    } else {
      _commit();
    }
  }

  double? parse(String s) {
    final inputValue = widget.angle ? calculate(s) : lengthInput.parse(s);
    final n = widget.angle && !widget.exactAngle && inputValue != null
        ? anglePrecision.round(inputValue)
        : inputValue;
    return n != null && n.isFinite && n.abs() <= 1e8 && (widget.signed || n > 0)
        ? n
        : null;
  }

  void _commit() {
    if (!edited && text.text == format(widget.value)) return;
    edited = false;
    if (!widget.enabled) {
      text.text = format(widget.value);
      return;
    }
    final n = parse(text.text);
    if (n == null && widget.onValidityChanged != null) return;
    if (n != null && n != widget.value) widget.changed(n);
    if (mounted) text.text = format(n ?? widget.value);
    // A constraint may reject an edit. Re-read the actual model value.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !focus.hasFocus) text.text = format(widget.value);
    });
  }

  @override
  void didUpdateWidget(ValueBox old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    final typed = focus.hasFocus ? parse(text.text) : null;
    final value = widget.value;
    final sameAngle =
        widget.angle &&
        widget.exactAngle &&
        typed != null &&
        value != null &&
        (typed - value).abs() < 1e-9;
    final formatted = format(value);
    if ((!focus.hasFocus || typed != value && !sameAngle) &&
        text.text != formatted) {
      text.text = formatted;
    }
  }

  @override
  void dispose() {
    focus.removeListener(_focus);
    focus.dispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: macControls ? 27 : 31,
    child: DeskTextField(
      controller: text,
      focusNode: focus,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      editOnFocus: widget.editOnFocus,
      onStep: arrow,
      placeholder: widget.placeholder,
      style: mono.copyWith(
        fontSize: 12,
        color: widget.enabled ? context.colors.ink : context.colors.muted,
      ),
      textAlign: TextAlign.right,
      onSubmitted: (_) {
        final value = parse(text.text);
        if (value != null &&
            text.text != format(value) &&
            !isNumberLiteral(text.text)) {
          _commit();
        } else if (widget.onSubmitted == null) {
          focus.unfocus();
        } else if (cleared || value != null) {
          widget.onSubmitted!();
        }
      },
      onChanged: (s) {
        edited = true;
        if (!widget.live) return;
        final n = parse(s);
        if (cleared) {
          widget.onCleared!();
        } else if (n != null) {
          widget.changed(n);
        }
        widget.onValidityChanged?.call(cleared || n != null);
      },
      suffix: Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Text(
          widget.angle ? '°' : input.unit.symbol,
          style: TextStyle(
            fontSize: 10,
            color: widget.enabled
                ? context.colors.muted
                : context.colors.disabled,
          ),
        ),
      ),
    ),
  );
}

class Mark extends StatelessWidget {
  const Mark({super.key});
  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/mark.svg',
    width: 32,
    height: 32,
    excludeFromSemantics: true,
  );
}

class MenuChoice<T> extends StatelessWidget {
  const MenuChoice({
    super.key,
    required this.label,
    required this.items,
    required this.change,
    this.leading,
    this.compactLabel,
    this.selected,
    this.title,
    this.outlined = true,
    this.expanded = false,
  });
  final String label;
  final String? compactLabel;
  final String? title;
  final bool outlined, expanded;
  final List<(T, String)> items;
  final ValueChanged<T> change;
  final Widget? leading;
  final T? selected;
  @override
  Widget build(BuildContext context) => DeskMenu<T>(
    title: title ?? label,
    outlined: outlined,
    selected: selected,
    change: change,
    items: items,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: outlined ? 8 : 5, vertical: 5),
      child: Row(
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        spacing: controlGap,
        children: [
          ?leading,
          Flexible(
            fit: expanded ? FlexFit.tight : FlexFit.loose,
            child: Text(
              compactLabel ?? label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
          Icon(
            PhosphorIconsRegular.caretDown,
            size: 11,
            color: context.colors.muted,
          ),
        ],
      ),
    ),
  );
}
