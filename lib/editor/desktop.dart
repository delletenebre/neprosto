import '../l10n/strings.dart';
import 'palette.dart';

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart' show Tooltip;
import 'package:material_ui/material_ui.dart' as m;

import 'platform_ui.dart';
import 'dialog_motion.dart';

export 'dialog_motion.dart' show DialogSource, DeskDialogRoute;

const double controlGap = 6;
const double toolbarGap = 4;

class DeskControl extends StatelessWidget {
  const DeskControl({
    super.key,
    required this.onPressed,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.minimumSize = Size.zero,
    this.foreground,
    this.background,
    this.borderRadius,
    this.outlined = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Size minimumSize;
  final Color? foreground, background;
  final BorderRadius? borderRadius;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? BorderRadius.circular(appleControls ? 6 : 4);
    final shape = RoundedRectangleBorder(
      borderRadius: radius,
      side: outlined
          ? BorderSide(color: context.colors.line, width: .8)
          : BorderSide.none,
    );
    final action = onPressed;
    void activate() => DialogSource.invoke(DialogSource.of(context), action!);
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return DecoratedBox(
        decoration: ShapeDecoration(shape: shape),
        child: CupertinoButton(
          sizeStyle: CupertinoButtonSize.small,
          onPressed: action == null ? null : activate,
          minimumSize: minimumSize,
          padding: padding,
          color: background,
          borderRadius: radius,
          foregroundColor: foreground,
          child: child,
        ),
      );
    }
    final style = m.TextButton.styleFrom(
      foregroundColor: foreground ?? context.colors.ink,
      backgroundColor: background,
      disabledBackgroundColor: background,
      shape: shape,
      minimumSize: minimumSize,
      padding: padding,
      tapTargetSize: m.MaterialTapTargetSize.shrinkWrap,
      visualDensity: m.VisualDensity.standard,
      textStyle: TextStyle(
        fontFamily: DefaultTextStyle.of(context).style.fontFamily,
        fontSize: 12.5,
        letterSpacing: 0,
        fontWeight: macControls ? FontWeight.w400 : FontWeight.w500,
      ),
    );
    final desktop =
        macControls ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux;
    final focusColor = background == EditorPalette.highlight
        ? EditorPalette.onHighlight
        : context.colors.accent;
    return m.TextButton(
      onPressed: action == null ? null : activate,
      style: desktop
          ? style.copyWith(
              animationDuration: Duration.zero,
              splashFactory: m.NoSplash.splashFactory,
              overlayColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.pressed)) {
                  return context.colors.ink.withValues(alpha: .14);
                }
                if (states.contains(WidgetState.hovered)) {
                  return context.colors.ink.withValues(alpha: .06);
                }
                return const Color(0x00000000);
              }),
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? BorderSide(color: focusColor, width: 2)
                    : shape.side,
              ),
            )
          : style,
      child: child,
    );
  }
}

class DeskButton extends StatelessWidget {
  const DeskButton({
    super.key,
    required this.onPressed,
    this.child,
    this.label,
    this.icon,
    this.primary = false,
    this.plain = false,
    this.active = false,
  });
  final VoidCallback? onPressed;
  final Widget? child, label, icon;
  final bool primary, plain, active;
  @override
  Widget build(BuildContext context) {
    final dialogAction =
        macControls &&
        context.findAncestorWidgetOfExactType<_DialogActions>() != null;
    final flat = plain && !dialogAction;
    final foreground = onPressed == null
        ? context.colors.disabled
        : primary
        ? EditorPalette.onHighlight
        : context.colors.ink;
    final content =
        child ??
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ?icon,
            if (icon != null) const SizedBox(width: 5),
            Flexible(child: label!),
          ],
        );
    return DeskControl(
      onPressed: onPressed,
      background: onPressed == null && (!flat || primary || active)
          ? context.colors.chrome
          : primary
          ? EditorPalette.highlight
          : active
          ? context.selectionFill
          : flat
          ? null
          : dialogAction && !context.colors.isDark
          ? context.colors.chrome
          : context.colors.field,
      outlined: !flat && !primary && !dialogAction,
      minimumSize: dialogAction
          ? const Size(70, 24)
          : Size(24, macControls ? 24 : 26),
      padding: EdgeInsets.symmetric(
        horizontal: dialogAction ? 12 : 8,
        vertical: macControls ? 3 : 4,
      ),
      foreground: foreground,
      child: IconTheme.merge(
        data: IconThemeData(color: foreground, size: 15),
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 12.5,
            color: foreground,
            fontWeight: macControls ? FontWeight.w400 : FontWeight.w500,
            letterSpacing: 0,
          ),
          child: content,
        ),
      ),
    );
  }
}

Future<T?> showDeskDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = false,
  String? barrierLabel,
  Color? barrierColor,
  bool useSafeArea = true,
  DialogSource? source,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final origin = source ?? DialogSource.current;
  return navigator.push(
    DeskDialogRoute<T>(
      source: origin,
      anchorPoint: origin?.bounds.center,
      barrierDismissible: barrierDismissible,
      barrierLabel:
          barrierLabel ??
          (appleControls
              ? CupertinoLocalizations.of(context).modalBarrierDismissLabel
              : m.MaterialLocalizations.of(context).modalBarrierDismissLabel),
      barrierColor:
          barrierColor ??
          (macControls
              ? const Color(0x26000000)
              : appleControls
              ? CupertinoDynamicColor.resolve(
                  kCupertinoModalBarrierColor,
                  context,
                )
              : m.DialogTheme.of(context).barrierColor ?? m.Colors.black54),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      pageBuilder: (ctx, _, _) {
        final page = Builder(builder: builder);
        return themes.wrap(useSafeArea ? SafeArea(child: page) : page);
      },
    ),
  );
}

/// Routes a native Edit menu command to the dialog owning keyboard focus.
class DialogHistoryIntent extends Intent {
  const DialogHistoryIntent({required this.redo});
  final bool redo;
}

/// Shares the available drag area with the title bar. A null alignment keeps
/// the panel at its initial position, which can be centered or anchored.
class DeskDialogPlacement extends StatefulWidget {
  const DeskDialogPlacement({
    super.key,
    required this.insets,
    required this.builder,
  });

  final EdgeInsets insets;
  final Widget Function(Alignment? alignment, GlobalKey surface) builder;

  @override
  State<DeskDialogPlacement> createState() => _DeskDialogPlacementState();
}

class _DeskDialogPlacementState extends State<DeskDialogPlacement> {
  final _fallbackSurface = GlobalKey();
  GlobalKey get surface =>
      DeskDialogRoute.surfaceKey(context) ?? _fallbackSurface;
  Alignment? alignment;
  Offset grabOffset = Offset.zero;

  void start(DragStartDetails details) {
    final panel = surface.currentContext!.findRenderObject()! as RenderBox;
    grabOffset = panel.globalToLocal(details.globalPosition);
  }

  void move(DragUpdateDetails details) {
    final workspace = context.findRenderObject()! as RenderBox;
    final panel = surface.currentContext!.findRenderObject()! as RenderBox;
    final bounds = widget.insets.deflateRect(Offset.zero & workspace.size);
    final point =
        workspace.globalToLocal(details.globalPosition) -
        grabOffset -
        bounds.topLeft;
    double align(double value, double travel) =>
        travel > 0 ? 2 * (value / travel).clamp(0.0, 1.0) - 1 : 0;
    final next = Alignment(
      align(point.dx, bounds.width - panel.size.width),
      align(point.dy, bounds.height - panel.size.height),
    );
    if (alignment != next) setState(() => alignment = next);
  }

  @override
  Widget build(BuildContext context) => widget.builder(alignment, surface);
}

class _DialogDragHandle extends StatelessWidget {
  const _DialogDragHandle(this.child);
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final placement = context
        .findAncestorStateOfType<_DeskDialogPlacementState>();
    if (placement == null) return child;
    return TextFieldTapRegion(
      child: MouseRegion(
        cursor: SystemMouseCursors.move,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: placement.start,
          onPanUpdate: placement.move,
          child: child,
        ),
      ),
    );
  }
}

class _DialogTitleBar extends StatefulWidget {
  const _DialogTitleBar(
    this.title, {
    required this.requiresInput,
    required this.close,
  });

  final Widget title;
  final bool requiresInput;
  final VoidCallback close;

  @override
  State<_DialogTitleBar> createState() => _DialogTitleBarState();
}

class _DialogTitleBarState extends State<_DialogTitleBar> {
  bool closeOnLeft = appleControls;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      _readWindowLayout();
    }
  }

  Future<void> _readWindowLayout() async {
    final layout = await const OptionalMethodChannel('neprosto/window-settings')
        .invokeMethod<String>('decorationLayout');
    final left = layout?.split(':').first.split(',') ?? const <String>[];
    if (mounted && left.any((button) => button.trim() == 'close')) {
      setState(() => closeOnLeft = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final heading = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: widget.requiresInput ? 16 : 36,
          vertical: 5,
        ),
        child: Center(
          child: DefaultTextStyle.merge(
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.colors.ink.withValues(alpha: .76),
            ),
            child: widget.title,
          ),
        ),
      ),
    );
    if (widget.requiresInput) return heading;
    return Stack(
      alignment: closeOnLeft ? Alignment.centerLeft : Alignment.centerRight,
      children: [
        _DialogDragHandle(heading),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: _DialogCloseButton(widget.close),
        ),
      ],
    );
  }
}

class _DialogCloseButton extends StatelessWidget {
  const _DialogCloseButton(this.close);
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final active = ModalRoute.isCurrentOf(context) ?? true;
    return m.IconButton(
      tooltip: context.strings.close,
      onPressed: active ? close : null,
      constraints: BoxConstraints.tight(const Size.square(28)),
      padding: EdgeInsets.zero,
      style: m.ButtonStyle(
        tapTargetSize: m.MaterialTapTargetSize.shrinkWrap,
        visualDensity: m.VisualDensity.standard,
        animationDuration: Duration.zero,
        splashFactory: m.NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(m.Colors.transparent),
        iconColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused) ||
                  states.contains(WidgetState.pressed)
              ? const Color(0xff69231e)
              : m.Colors.transparent,
        ),
      ),
      icon: Container(
        width: 14,
        height: 14,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? null : context.colors.chrome,
          gradient: active
              ? const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xffff6259), Color(0xffff8076)],
                )
              : null,
          border: Border.all(
            color: active ? const Color(0xffe25750) : context.colors.line,
            width: .6,
          ),
        ),
        child: const Icon(CupertinoIcons.xmark, size: 9),
      ),
    );
  }
}

class DeskDialog extends StatelessWidget {
  static const _inset = EdgeInsets.all(18);
  final Widget title, content;
  final List<Widget> actions;
  final bool compact;

  /// A fixed prompt that the user completes or cancels through its actions.
  final bool requiresInput;
  final bool insetContent;
  final Widget? leadingAction;
  final double leadingActionRowWidth;
  final VoidCallback? onClose;
  final double maxWidth;
  const DeskDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.compact = false,
    this.requiresInput = false,
    this.insetContent = true,
    this.leadingAction,
    this.leadingActionRowWidth = 520,
    this.onClose,
    this.maxWidth = 500,
  });
  @override
  Widget build(BuildContext context) {
    if (compact) {
      final placement = context
          .findAncestorStateOfType<_DeskDialogPlacementState>();
      return _buildPanel(context, null, placement?.surface);
    }
    return DeskDialogPlacement(
      insets:
          _inset +
          (appleControls ? EdgeInsets.zero : MediaQuery.viewInsetsOf(context)),
      builder: (alignment, surface) => _buildPanel(context, alignment, surface),
    );
  }

  Widget _buildPanel(BuildContext context, Alignment? alignment, Key? surface) {
    final close = onClose ?? () => Navigator.maybePop(context);
    final primary = actions
        .whereType<DeskButton>()
        .where((b) => b.primary)
        .firstOrNull;
    final buttons =
        defaultTargetPlatform == TargetPlatform.windows && primary != null
        ? [primary, ...actions.where((action) => action != primary)]
        : actions;
    final divided = macControls && !compact;
    final padding = divided ? 0.0 : (appleControls ? 20.0 : 18.0);
    final separator = SizedBox(
      height: .7,
      child: ColoredBox(color: context.colors.line.withValues(alpha: .5)),
    );
    final body = Padding(
      key: appleControls ? null : surface,
      padding: EdgeInsets.only(bottom: padding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DialogTitleBar(title, requiresInput: requiresInput, close: close),
          if (!divided) const SizedBox(height: 6),
          Flexible(
            child: SingleChildScrollView(
              padding: divided && insetContent
                  ? const EdgeInsets.all(16)
                  : EdgeInsets.symmetric(horizontal: padding),
              child: content,
            ),
          ),
          if (divided) separator else const SizedBox(height: 17),
          Padding(
            padding: divided
                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
                : EdgeInsets.symmetric(horizontal: padding),
            child: _DialogActions(
              buttons,
              leadingAction,
              leadingActionRowWidth,
            ),
          ),
        ],
      ),
    );
    final inset = compact ? EdgeInsets.zero : _inset;
    final constraints = BoxConstraints(maxWidth: maxWidth);
    final dialog = appleControls
        ? Align(
            alignment: alignment ?? Alignment.center,
            widthFactor: compact ? 1 : null,
            heightFactor: compact ? 1 : null,
            child: Padding(
              padding: inset,
              child: Container(
                key: surface,
                constraints: constraints,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: context.colors.panel,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: context.colors.line, width: .75),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x37000000),
                      blurRadius: 28,
                      offset: Offset(0, 11),
                    ),
                  ],
                ),
                child: body,
              ),
            ),
          )
        : compact
        ? m.Material(
            color: m.Theme.of(context).colorScheme.surface,
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            child: body,
          )
        : m.Dialog(
            alignment: alignment,
            insetPadding: inset,
            constraints: constraints,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            child: body,
          );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): close,
        if (appleControls)
          const SingleActivator(LogicalKeyboardKey.period, meta: true): close,
      },
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (scope, event) {
          if (scope.hasPrimaryFocus &&
              event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
              primary?.onPressed != null &&
              HardwareKeyboard.instance.logicalKeysPressed.length == 1) {
            primary!.onPressed!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: dialog,
      ),
    );
  }
}

class _DialogActions extends StatelessWidget {
  const _DialogActions(this.buttons, this.leading, this.leadingRowWidth);
  final List<Widget> buttons;
  final Widget? leading;
  final double leadingRowWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final textScale = MediaQuery.textScalerOf(context).scale(13) / 13;
      if (leading != null &&
          constraints.maxWidth >= leadingRowWidth * textScale) {
        return Row(
          children: [
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: leading!),
            ),
            ...buttons.expand((b) => [const SizedBox(width: 7), b]),
          ],
        );
      }
      final actions = OverflowBar(
        alignment: MainAxisAlignment.end,
        spacing: 7,
        overflowSpacing: 5,
        overflowAlignment: OverflowBarAlignment.end,
        overflowDirection: appleControls
            ? VerticalDirection.up
            : VerticalDirection.down,
        children: buttons,
      );
      if (leading == null) return actions;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 7,
        children: [
          Align(alignment: AlignmentDirectional.centerStart, child: leading),
          actions,
        ],
      );
    },
  );
}

class DeskPropertyGroup extends StatelessWidget {
  const DeskPropertyGroup({super.key, required this.rows});
  final List<Widget> rows;
  static const _corner = Radius.circular(9);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.colors.chrome,
      borderRadius: const BorderRadius.all(_corner),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0)
            m.Divider(
              height: 1,
              thickness: .6,
              indent: 10,
              endIndent: 10,
              color: context.colors.line,
            ),
          _PropertyRowShape(
            radius: BorderRadius.vertical(
              top: i == 0 ? _corner : Radius.zero,
              bottom: i == rows.length - 1 ? _corner : Radius.zero,
            ),
            child: row,
          ),
        ],
      ],
    ),
  );
}

class _PropertyRowShape extends InheritedWidget {
  const _PropertyRowShape({required this.radius, required super.child});
  final BorderRadius radius;

  @override
  bool updateShouldNotify(_PropertyRowShape oldWidget) =>
      radius != oldWidget.radius;
}

class DeskPropertyButton extends StatelessWidget {
  const DeskPropertyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.preview,
    this.value,
    this.showStandaloneLabel = true,
  });
  final String label;
  final VoidCallback onPressed;
  final Widget? preview;
  final String? value;
  final bool showStandaloneLabel;

  @override
  Widget build(BuildContext context) {
    final radius = context
        .dependOnInheritedWidgetOfExactType<_PropertyRowShape>()
        ?.radius;
    final grouped = radius != null;
    final caption = grouped || showStandaloneLabel ? label : value!;
    final labelText = Text(
      caption,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final content = Row(
      spacing: controlGap,
      children: [
        if (!grouped) ?preview,
        Expanded(child: labelText),
        if (grouped || (showStandaloneLabel && value != null))
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: controlGap,
              children: [
                if (grouped) ?preview,
                if (value != null)
                  Flexible(
                    child: Text(
                      value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.colors.muted),
                    ),
                  ),
              ],
            ),
          ),
        Icon(
          CupertinoIcons.chevron_right,
          size: 12,
          color: context.colors.muted,
        ),
      ],
    );
    if (!grouped) return DeskButton(onPressed: onPressed, child: content);
    return DeskControl(
      onPressed: onPressed,
      minimumSize: const Size(0, 34),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      borderRadius: radius,
      child: content,
    );
  }
}

class DeskSegments<T extends Object> extends StatelessWidget {
  final T value;
  final Map<T, String> choices;
  final ValueChanged<T> change;
  const DeskSegments(this.value, this.choices, this.change, {super.key});
  @override
  Widget build(BuildContext context) => DeskSegmentedControl<T>(
    value: value,
    children: {
      for (final e in choices.entries)
        e.key: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          child: Text(
            e.value,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12),
          ),
        ),
    },
    change: change,
  );
}

class DeskSegmentedControl<T extends Object> extends StatelessWidget {
  const DeskSegmentedControl({
    super.key,
    required this.value,
    required this.children,
    required this.change,
  });
  final T? value;
  final Map<T, Widget> children;
  final ValueChanged<T> change;

  @override
  Widget build(BuildContext context) {
    if (appleControls) {
      return CupertinoSlidingSegmentedControl<T>(
        groupValue: value,
        backgroundColor: context.colors.chrome,
        thumbColor: EditorPalette.highlight,
        children: {
          for (final entry in children.entries)
            entry.key: DefaultTextStyle.merge(
              style: TextStyle(
                color: entry.key == value
                    ? EditorPalette.onHighlight
                    : context.colors.ink,
              ),
              child: entry.value,
            ),
        },
        onValueChanged: (next) {
          if (next != null) change(next);
        },
      );
    }
    return GestureDetector(
      onHorizontalDragEnd: (drag) {
        final size = context.size!;
        if (!(Offset.zero & size).contains(drag.localPosition)) return;
        final index = (drag.localPosition.dx * children.length / size.width)
            .floor();
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final next = children.keys.elementAt(
          rtl ? children.length - 1 - index : index,
        );
        if (next != value) change(next);
      },
      child: m.SegmentedButton<T>(
        segments: [
          for (final e in children.entries)
            m.ButtonSegment(value: e.key, label: e.value),
        ],
        selected: {?value},
        emptySelectionAllowed: value == null,
        showSelectedIcon: false,
        onSelectionChanged: (values) {
          if (values.isNotEmpty) change(values.single);
        },
        style: m.SegmentedButton.styleFrom(
          selectedBackgroundColor: EditorPalette.highlight,
          selectedForegroundColor: EditorPalette.onHighlight,
          minimumSize: const Size(0, 28),
          padding: const EdgeInsets.symmetric(horizontal: 3),
          tapTargetSize: m.MaterialTapTargetSize.shrinkWrap,
          visualDensity: m.VisualDensity.standard,
          textStyle: const TextStyle(fontSize: 12, letterSpacing: 0),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        ),
      ),
    );
  }
}

class DeskSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const DeskSwitch({super.key, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => SizedBox(
    width: macControls ? 32 : 38,
    height: macControls ? 22 : 26,
    child: FittedBox(
      fit: BoxFit.contain,
      child: !appleControls
          ? m.Switch(
              value: value,
              onChanged: onChanged,
              activeTrackColor: EditorPalette.highlight,
              activeThumbColor: EditorPalette.onHighlight,
            )
          : CupertinoSwitch(
              value: value,
              onChanged: onChanged,
              activeTrackColor: EditorPalette.highlight,
              thumbColor: value ? EditorPalette.onHighlight : null,
            ),
    ),
  );
}

class DeskIcon extends StatelessWidget {
  static const minimumSize = Size(29, 28);

  final IconData icon;
  final String tip;
  final VoidCallback? action;
  final bool active;
  final Color? foreground, background;
  final BorderRadius? borderRadius;
  final double size;
  final Widget Function(Color color, double size)? glyphBuilder;
  const DeskIcon(
    this.icon,
    this.tip,
    this.action, {
    super.key,
    this.active = false,
    this.foreground,
    this.background,
    this.borderRadius,
    this.size = 17,
    this.glyphBuilder,
  });
  @override
  Widget build(BuildContext context) {
    final color = action == null
        ? context.colors.disabled
        : active
        ? context.colors.ink
        : foreground ?? context.colors.muted;
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 380),
      child: DeskControl(
        onPressed: action,
        borderRadius: borderRadius,
        background: active && action != null
            ? context.selectionFill
            : background,
        minimumSize: minimumSize,
        padding: const EdgeInsets.all(4),
        child: glyphBuilder == null
            ? Icon(icon, semanticLabel: tip, size: size, color: color)
            : Semantics(label: tip, child: glyphBuilder!(color, size)),
      ),
    );
  }
}

class DeskListRow extends StatefulWidget {
  const DeskListRow({
    super.key,
    required this.selected,
    required this.onPressed,
    required this.builder,
    this.padding = EdgeInsets.zero,
  });
  final bool selected;
  final VoidCallback? onPressed;
  final Widget Function(bool hovered) builder;
  final EdgeInsetsGeometry padding;
  @override
  State<DeskListRow> createState() => _DeskListRowState();
}

class _DeskListRowState extends State<DeskListRow> {
  bool hovered = false;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: widget.selected,
    child: MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: DeskControl(
        onPressed: widget.onPressed,
        padding: widget.padding,
        background: widget.selected
            ? context.selectionFill
            : hovered && widget.onPressed == null
            ? context.colors.ink.withValues(alpha: .06)
            : null,
        child: widget.builder(hovered),
      ),
    ),
  );
}

class DeskInlineIcon extends StatelessWidget {
  const DeskInlineIcon({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = colors.isDark;
    final ink = dark ? m.Colors.white : m.Colors.black;
    return m.Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 29, maxHeight: 28),
        child: m.TextButton(
          onPressed: () =>
              DialogSource.invoke(DialogSource.of(context), onPressed),
          style:
              m.TextButton.styleFrom(
                minimumSize: const Size.square(16),
                fixedSize: const Size.square(16),
                padding: EdgeInsets.zero,
                visualDensity: m.VisualDensity.standard,
                tapTargetSize: m.MaterialTapTargetSize.padded,
                splashFactory: m.NoSplash.splashFactory,
                shape: const CircleBorder(),
              ).copyWith(
                iconColor: WidgetStateProperty.resolveWith(
                  (states) =>
                      states.contains(WidgetState.hovered) ||
                          states.contains(WidgetState.focused) ||
                          states.contains(WidgetState.pressed)
                      ? colors.ink
                      : colors.muted,
                ),
                overlayColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.pressed)) {
                    return ink.withValues(alpha: dark ? .22 : .17);
                  }
                  if (states.contains(WidgetState.hovered)) {
                    return ink.withValues(alpha: dark ? .16 : .12);
                  }
                  return m.Colors.transparent;
                }),
                side: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.focused)
                      ? BorderSide(color: context.colors.accent, width: 1.5)
                      : BorderSide.none,
                ),
              ),
          child: Icon(icon, size: 12),
        ),
      ),
    );
  }
}

class DeskMenu<T> extends StatelessWidget {
  const DeskMenu({
    super.key,
    required this.title,
    required this.items,
    this.submenus = const {},
    this.selected,
    this.borderRadius,
    this.outlined = false,
    this.dividers = const {},
    required this.change,
    required this.child,
  });
  final String title;
  final List<(T, String)> items;
  final Map<T, List<(T, String)>> submenus;
  final T? selected;
  final BorderRadius? borderRadius;
  final bool outlined;
  final Set<T> dividers;
  final ValueChanged<T> change;
  final Widget child;
  Future<void> open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final index = await showDeskPopup(
      context,
      box.localToGlobal(Offset(0, box.size.height + 2)),
      title: title,
      anchorHeight: box.size.height + 2,
      rows: [
        for (final item in items)
          DeskPopupRow(
            item.$2,
            checked: selected == null ? null : selected == item.$1,
            breakBefore: dividers.contains(item.$1),
          ),
      ],
    );
    if (context.mounted && index != null) change(items[index].$1);
  }

  @override
  Widget build(BuildContext context) {
    if (submenus.isEmpty) return _button(context, () => open(context));
    m.MenuItemButton action((T, String) item) => m.MenuItemButton(
      onPressed: () => change(item.$1),
      child: Text(item.$2),
    );
    return m.MenuAnchor(
      menuChildren: [
        for (final item in items) ...[
          if (dividers.contains(item.$1)) const m.Divider(height: 1),
          if (submenus[item.$1] case final children?)
            m.SubmenuButton(
              menuChildren: children.map(action).toList(),
              child: Text(item.$2),
            )
          else
            action(item),
        ],
      ],
      builder: (ctx, controller, _) => _button(ctx, () async {
        if (!kIsWeb && macControls) {
          final box = ctx.findRenderObject()! as RenderBox;
          final choices = [
            for (final item in items)
              if (submenus[item.$1] case final children?)
                for (final child in children) (item: child, group: item.$2)
              else
                (item: item, group: ''),
          ];
          try {
            final index = await _nativeDeskPopup(
              box.localToGlobal(Offset(0, box.size.height + 2)),
              [
                for (final choice in choices)
                  DeskPopupRow(
                    choice.item.$2,
                    breakBefore: dividers.contains(choice.item.$1),
                  ),
              ],
              groups: [for (final choice in choices) choice.group],
            );
            if (ctx.mounted && index != null) change(choices[index].item.$1);
            return;
          } on MissingPluginException {
            if (!ctx.mounted) return;
          }
        }
        if (controller.isOpen) {
          controller.close();
        } else {
          controller.open();
        }
      }),
    );
  }

  Widget _button(BuildContext context, VoidCallback press) => Tooltip(
    message: title,
    child: DeskControl(
      onPressed: press,
      borderRadius: borderRadius,
      outlined: outlined,
      background: outlined ? context.colors.field : null,
      padding: EdgeInsets.zero,
      minimumSize: const Size(18, 24),
      child: DefaultTextStyle(
        style: DefaultTextStyle.of(context).style
            .copyWith(fontSize: 13, color: context.colors.ink),
        child: Semantics(label: title, excludeSemantics: true, child: child),
      ),
    ),
  );
}

class DeskPopupRow {
  const DeskPopupRow(
    this.label, {
    this.icon,
    this.symbol = '',
    this.keyHint = '',
    this.checked,
    this.breakBefore = false,
  });
  final String label, symbol, keyHint;
  final IconData? icon;
  final bool? checked;
  final bool breakBefore;
}

Future<int?> _nativeDeskPopup(
  Offset at,
  List<DeskPopupRow> rows, {
  String? heading,
  List<String>? groups,
}) async {
  final method = groups != null
      ? 'chooseGrouped'
      : heading != null
      ? 'contextMenu'
      : 'choose';
  final index = await const MethodChannel('neprosto/popup')
      .invokeMethod<int>(method, {
        'items': [for (final row in rows) row.label],
        'heading': ?heading,
        'groups': ?groups,
        'symbols': [for (final row in rows) row.symbol],
        'shortcuts': [for (final row in rows) row.keyHint],
        'checked': [
          for (final (i, row) in rows.indexed)
            if (row.checked == true) i,
        ],
        'dividers': [
          for (final (i, row) in rows.indexed)
            if (row.breakBefore) i,
        ],
        'x': at.dx,
        'y': at.dy,
      });
  return index != null && index >= 0 && index < rows.length ? index : null;
}

Future<int?> showDeskPopup(
  BuildContext context,
  Offset at, {
  required String title,
  required List<DeskPopupRow> rows,
  bool showTitle = false,
  double anchorHeight = 0,
  DialogSource? source,
}) async {
  if (!appleControls) {
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final point = overlay.globalToLocal(at);
    return m.showMenu<int>(
      context: context,
      semanticLabel: title,
      position: RelativeRect.fromSize(point & Size.zero, overlay.size),
      constraints: const BoxConstraints(maxWidth: 320),
      items: [
        if (showTitle)
          m.PopupMenuItem<int>(enabled: false, height: 28, child: Text(title)),
        for (final (index, row) in rows.indexed) ...[
          if (row.breakBefore) const m.PopupMenuDivider(),
          m.PopupMenuItem<int>(
            value: index,
            height: 36,
            child: Row(
              children: [
                if (row.checked != null)
                  SizedBox(
                    width: 22,
                    child: row.checked!
                        ? const Icon(m.Icons.check, size: 15)
                        : null,
                  ),
                if (row.icon != null) ...[
                  Icon(row.icon, size: 16),
                  const SizedBox(width: 8),
                ],
                Flexible(child: Text(row.label)),
                if (row.keyHint.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  Text(row.keyHint, style: const TextStyle(fontSize: 12)),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
    try {
      return await _nativeDeskPopup(
        at,
        rows,
        heading: showTitle ? title : null,
      );
    } on MissingPluginException {
      // Embedders without the AppKit bridge use the Flutter menu.
    }
  }
  if (!context.mounted) return null;
  return showDeskDialog<int>(
    source: source,
    useSafeArea: false,
    context: context,
    barrierLabel: title,
    barrierDismissible: true,
    barrierColor: const Color(0x00000000),
    builder: (ctx) => LayoutBuilder(
      builder: (_, box) {
        final width = math.min(showTitle ? 275.0 : 242.0, box.maxWidth);
        final height = math.min(
          box.maxHeight * .85,
          rows.length * 32.0 +
              12 +
              (showTitle ? 27 : 0) +
              rows.where((r) => r.breakBefore).length * 9,
        );
        final top =
            (at.dy + height <= box.maxHeight
                    ? at.dy
                    : at.dy - anchorHeight - height)
                .clamp(0.0, box.maxHeight - height);
        return Stack(
          children: [
            Positioned(
              left: at.dx.clamp(0.0, box.maxWidth - width),
              top: top,
              width: width,
              height: height,
              child: DecoratedBox(
                key: DeskDialogRoute.surfaceKey(ctx),
                decoration: BoxDecoration(
                  color: context.colors.panel,
                  border: Border.all(color: context.colors.line, width: .7),
                  borderRadius: BorderRadius.circular(9),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 18,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: ListView(
                  padding: const EdgeInsets.all(5),
                  children: [
                    if (showTitle)
                      SizedBox(
                        height: 27,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: context.colors.muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    for (final (i, row) in rows.indexed) ...[
                      if (row.breakBefore)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 4,
                            horizontal: 5,
                          ),
                          child: SizedBox(
                            height: 1,
                            child: ColoredBox(color: context.colors.line),
                          ),
                        ),
                      _PopupButton(row, () => Navigator.pop(ctx, i)),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _PopupButton extends StatefulWidget {
  const _PopupButton(this.row, this.choose);
  final DeskPopupRow row;
  final VoidCallback choose;
  @override
  State<_PopupButton> createState() => _PopupButtonState();
}

class _PopupButtonState extends State<_PopupButton> {
  bool hover = false;
  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final color = hover ? EditorPalette.onHighlight : context.colors.ink;
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: SizedBox(
        height: 32,
        child: DeskControl(
          background: hover ? EditorPalette.highlight : null,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: Size.zero,
          onPressed: widget.choose,
          child: Row(
            children: [
              if (row.checked != null)
                SizedBox(
                  width: 22,
                  child: row.checked!
                      ? Icon(CupertinoIcons.check_mark, size: 13, color: color)
                      : null,
                ),
              if (row.icon != null) ...[
                Icon(row.icon, size: 16, color: color),
                const SizedBox(width: 9),
              ],
              Expanded(
                child: Text(
                  row.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: color),
                ),
              ),
              if (row.keyHint.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  row.keyHint,
                  style: TextStyle(
                    fontSize: 12,
                    color: hover ? color : context.colors.muted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
