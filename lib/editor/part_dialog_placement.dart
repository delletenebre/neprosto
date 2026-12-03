import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'desktop.dart';

/// Places a compact editor dialog beside a point or a projected selection.
class PartDialogPlacement extends StatelessWidget {
  const PartDialogPlacement(this.anchor, {super.key, required this.child});

  final Rect anchor;
  final Widget child;

  @override
  Widget build(BuildContext context) => DeskDialogPlacement(
    insets: const EdgeInsets.all(_PartDialogLayout.gap),
    builder: (alignment, _) => CustomSingleChildLayout(
      delegate: _PartDialogLayout(anchor, alignment),
      child: child,
    ),
  );
}

class _PartDialogLayout extends SingleChildLayoutDelegate {
  static const gap = 12.0;
  final Rect anchor;
  final Alignment? alignment;
  _PartDialogLayout(this.anchor, this.alignment);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final available = constraints.deflate(const EdgeInsets.all(gap));
    return BoxConstraints(maxHeight: available.maxHeight)
        .tighten(width: math.min(302, available.maxWidth));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final bounds = (Offset.zero & size).deflate(gap);
    if (alignment case final moved?) {
      return moved.inscribe(childSize, bounds).topLeft;
    }
    final w = childSize.width, h = childSize.height;
    final x = anchor.center.dx - w / 2, y = anchor.center.dy - h * .45;
    // Prefer either side. For wide selections, use the space below or above.
    final options = [
      (bounds.right - anchor.right - gap - w, Offset(anchor.right + gap, y)),
      (anchor.left - gap - w - bounds.left, Offset(anchor.left - gap - w, y)),
      (bounds.bottom - anchor.bottom - gap - h, Offset(x, anchor.bottom + gap)),
      (anchor.top - gap - h - bounds.top, Offset(x, anchor.top - gap - h)),
    ];
    final (_, position) = options.firstWhere(
      (option) => option.$1 >= 0,
      orElse: () => options.reduce((a, b) => a.$1 >= b.$1 ? a : b),
    );
    return Offset(
      position.dx.clamp(gap, math.max(gap, bounds.right - w)),
      position.dy.clamp(gap, math.max(gap, bounds.bottom - h)),
    );
  }

  @override
  bool shouldRelayout(_PartDialogLayout old) =>
      old.anchor != anchor || old.alignment != alignment;
}
