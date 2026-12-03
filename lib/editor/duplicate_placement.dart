part of 'contact.dart';

/// Keep the copy on its existing supports when there is room, translating
/// every selected member along the same world axis.
Vector3 duplicateOffset(
  Project project,
  Set<int> ids, {
  bool keepFreePosition = false,
}) {
  final contacts = MoveContacts(project, ids);
  if (keepFreePosition && !contacts.overlapsAt(Vector3.zero())) {
    return Vector3.zero();
  }
  final bounds = Bounds3.points(ids.expand((id) => project.byId[id]!.corners));
  final size = bounds.high - bounds.low;
  final limits = project.moveLimits(ids);
  final supports = supportFaces(project, ids);
  // A rotated part can clear its own faces well before its bounding box ends.
  // Keep whole groups side by side rather than interleaving their members.
  final single = ids.length == 1;
  final obstacles = [...contacts._fixed, if (single) ...contacts._moving];
  var best = Vector3.zero(), bestSupport = -1.0, bestStart = double.infinity;
  var bestGap = 0.0;
  var bestFits = false;
  // Stable ties put a horizontal rail above the original when both sides fit.
  for (final dim in [2, 0, 1]) {
    final direction = axis(dim);
    final blocked = _blockedDuplicateOffsets(contacts._moving, obstacles, dim);
    for (final sign in [1.0, -1.0]) {
      final limit = limits == null
          ? double.infinity
          : sign > 0
          ? limits.high[dim]
          : -limits.low[dim];
      final (:start, :gap) = _firstDuplicateSlot(
        blocked,
        sign,
        single ? 0 : size[dim],
        limit,
      );
      final distance = start + gap;
      final fits = distance <= limit + 1e-7;
      if (bestFits && !fits) continue;
      final offset = direction * (distance * sign);
      final support = supports.fold(
        0.0,
        (s, c) => s + c.retainedContact(offset),
      );
      final nearer =
          start < bestStart - 1e-7 ||
          (start - bestStart).abs() <= 1e-7 && gap > bestGap + 1e-7;
      if (fits && !bestFits ||
          support > bestSupport + 1e-7 ||
          (support - bestSupport).abs() <= 1e-7 && nearer) {
        best = offset;
        bestFits = fits;
        bestSupport = support;
        bestStart = start;
        bestGap = gap;
      }
    }
  }
  return best;
}

List<(double, double)> _blockedDuplicateOffsets(
  List<_Solid> moving,
  List<_Solid> obstacles,
  int dim,
) {
  final blocked = <(double, double)>[];
  final direction = axis(dim);
  final start = Vector3.zero(), u = (dim + 1) % 3, v = (dim + 2) % 3;
  for (final a in moving) {
    for (final b in obstacles) {
      if (a.bounds.high[u] <= b.bounds.low[u] ||
          a.bounds.low[u] >= b.bounds.high[u] ||
          a.bounds.high[v] <= b.bounds.low[v] ||
          a.bounds.low[v] >= b.bounds.high[v]) {
        continue;
      }
      final span = _travelInterval(a, b, start, direction, double.infinity);
      if (span.exit > span.enter + 1e-7) blocked.add((span.enter, span.exit));
    }
  }
  return blocked;
}

({double start, double gap}) _firstDuplicateSlot(
  List<(double, double)> blocked,
  double sign,
  double extent,
  double limit,
) {
  final intervals = [
    for (final (lo, hi) in blocked) sign > 0 ? (lo, hi) : (-hi, -lo),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  var start = extent, end = double.infinity;
  for (final (lo, hi) in intervals) {
    if (hi <= start + 1e-7) continue;
    if (lo >= start - 1e-7) {
      end = math.max(start, lo);
      break;
    }
    start = hi;
  }
  if (start <= limit) end = math.min(end, limit);
  // Leave a small visible gap when possible, down to a flush fit in a tight bay.
  return (start: start, gap: math.min(10, end - start));
}
