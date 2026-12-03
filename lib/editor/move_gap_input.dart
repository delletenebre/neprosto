part of 'viewport.dart';

class _GapInput {
  final MoveSnap move;
  final MoveDatum datum;
  final LengthUnit unit;
  final Project document;
  String text = '';
  bool rejected = false;

  _GapInput(this.move, this.datum, this.unit, this.document);

  String label(BuildContext context) {
    final value = datum == MoveDatum.inner
        ? context.strings.gap(text, unit.symbol)
        : '$text ${unit.symbol}';
    return rejected
        ? '$value · ${context.strings.moveDistanceUnavailable}'
        : '$value ↵';
  }
}

extension MoveGapInput on DrawingViewportState {
  MoveSnap? get _activeMove {
    final placement = _partPlacement;
    if (placement != null &&
        placement.draft == e.partToPlace &&
        placement.project == e.project &&
        placement.plane == e.plane) {
      return placement.snap;
    }
    return e.tool == Tool.select &&
            dragged &&
            before != null &&
            (down != null || _gapInput != null)
        ? moveSnap
        : null;
  }

  bool get canEnterGap => _activeMove?.rulerGap != null;

  MoveDatum get _moveDatum {
    final keys = HardwareKeyboard.instance;
    if (!keys.isAltPressed) return MoveDatum.inner;
    return keys.isShiftPressed ? MoveDatum.centers : MoveDatum.outer;
  }

  bool handleGapKey(KeyEvent event) {
    final move = _activeMove, keys = HardwareKeyboard.instance;
    if (move == null ||
        move.rulerGap == null ||
        keys.isMetaPressed ||
        keys.isControlPressed) {
      return false;
    }
    final key = event.logicalKey;
    final input = _gapInput;
    if (input != null) {
      if (input.document != e.project || input.move != move) return false;
      if (key == LogicalKeyboardKey.escape) {
        _cancelGapInput();
        return true;
      }
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        _applyGapInput(input);
        return true;
      }
      if (key == LogicalKeyboardKey.backspace ||
          key == LogicalKeyboardKey.delete) {
        if (input.text.isNotEmpty) {
          input.text = input.text.substring(0, input.text.length - 1);
        }
        input.rejected = false;
        e.refresh();
        return true;
      }
    }
    final digit = key.keyId - LogicalKeyboardKey.numpad0.keyId;
    final topRow =
        event.physicalKey.usbHidUsage - PhysicalKeyboardKey.digit1.usbHidUsage;
    final allowed = input == null
        ? RegExp(r'^[-0-9.,]$')
        : RegExp(r'^[-0-9.,+*/()]$');
    final character = switch (key) {
      LogicalKeyboardKey.numpadDecimal => '.',
      LogicalKeyboardKey.numpadComma => ',',
      _ when digit >= 0 && digit <= 9 => '$digit',
      _ when keys.isAltPressed && topRow >= 0 && topRow <= 9 =>
        '${(topRow + 1) % 10}',
      _ when allowed.hasMatch(event.character ?? '') => event.character!,
      _ when allowed.hasMatch(key.keyLabel) => key.keyLabel,
      _ => event.character ?? '',
    };
    if (!allowed.hasMatch(character)) return input != null;
    final draft = _gapInput ??= _GapInput(
      move,
      _moveDatum,
      e.displayUnit,
      e.project,
    );
    draft.text += character;
    draft.rejected = false;
    e.refresh();
    return true;
  }

  void _applyGapInput(_GapInput input) {
    // An explicit dimension can be finer than the pointer's movement step.
    final LengthInput exact = (unit: input.unit, increment: null);
    final mm = exact.parse(input.text);
    final target = mm == null
        ? null
        : input.move.offsetForLength(input.datum, mm);
    if (target == null) {
      input.rejected = true;
      e.refresh();
      return;
    }
    final placement = _partPlacement;
    _gapInput = null;
    if (placement != null && placement.snap == input.move) {
      _partPlacement = null;
      _endDrag();
      insertPart(placement.base.copy(origin: placement.base.origin + target));
      return;
    }
    final original = before!;
    final next = target.length2 < 1e-18
        ? original
        : original.move(moving, target);
    _rememberRuler(next);
    _endDrag();
    e.hover = null;
    e.message = '';
    if (identical(next, original)) {
      e.project = original;
      e.refresh();
    } else {
      e.commit(next, before: original);
    }
  }

  void _cancelGapInput() {
    final sameDocument = _gapInput?.document == e.project;
    _gapInput = null;
    if (down == null && before != null) {
      if (sameDocument) e.project = before!;
      _endDrag();
      e.hover = null;
      e.message = '';
    }
    e.refresh();
  }
}
