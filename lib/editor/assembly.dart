import '../l10n/strings.dart';

import 'dart:math' as math;

import 'model.dart';
import 'step.dart';

({Project project, String message}) distributeParts(
  Project project,
  List<Beam> parts,
  LengthInput input, {
  required bool withinWorkspace,
}) {
  final s = editorStrings;
  if (parts.length < 3) return (project: project, message: '');

  final reference = parts.first;
  final origin = reference.origin;
  final centers = [
    for (final part in parts) part.pointAt(Vector3.all(.5)) - origin,
  ];
  var direction = reference.along;
  var spread = -1.0;
  for (final axis in [reference.along, reference.across, reference.up]) {
    final projected = centers.map((point) => point.dot(axis));
    final span = projected.reduce(math.max) - projected.reduce(math.min);
    if (span > spread) {
      direction = axis;
      spread = span;
    }
  }

  final spans =
      parts.map((part) {
        final points = part.corners.map(
          (point) => (point - origin).dot(direction),
        );
        return (
          part: part,
          low: points.reduce(math.min),
          high: points.reduce(math.max),
        );
      }).toList()..sort((a, b) {
        final order = (a.low + a.high).compareTo(b.low + b.high);
        return order == 0 ? a.part.id.compareTo(b.part.id) : order;
      });
  final middle = spans.sublist(1, spans.length - 1);
  final widths = [for (final span in middle) span.high - span.low];
  final free =
      spans.last.low - spans.first.high - widths.fold(0.0, (a, b) => a + b);
  if (free < -1e-7) {
    return (project: project, message: s.distributePartsNoSpace);
  }

  final gaps = _distributionGaps(
    math.max(0, free),
    middle.length + 1,
    input.stepMm,
  );
  var edge = spans.first.high;
  final moved = <int, Beam>{};
  for (var i = 0; i < middle.length; i++) {
    final span = middle[i];
    final next = edge + gaps[i];
    final delta = direction * (next - span.low);
    edge = next + widths[i];
    if (delta.length2 < 1e-14) continue;
    final limits = withinWorkspace ? project.moveLimits({span.part.id}) : null;
    if (limits != null &&
        limits.clampTranslation(delta).distanceToSquared(delta) > 1e-14) {
      return (project: project, message: s.projectBounds);
    }
    moved[span.part.id] = span.part.copy(origin: span.part.origin + delta);
  }

  final low = gaps.reduce(math.min), high = gaps.reduce(math.max);
  final unit = input.unit;
  final message = high - low < 1e-7
      ? s.equalGapValue(unit.format(low), unit.symbol)
      : s.distributedGapRange(unit.format(low), unit.format(high), unit.symbol);
  return (
    project: moved.isEmpty
        ? project
        : project.edit(moved.keys.toSet(), (part) => moved[part.id]!),
    message: message,
  );
}

List<double> _distributionGaps(double space, int count, double? step) {
  if (step == null) return List.filled(count, space / count);
  final ticks = space / step;
  if (!ticks.isFinite || ticks >= 4503599627370496) {
    return List.filled(count, space / count);
  }
  final nearest = ticks.round();
  final wholeTicks = (ticks - nearest).abs() < 1e-9 ? nearest : ticks.floor();
  final perGap = wholeTicks / count;
  final gaps = List.generate(
    count,
    (i) => (((i + 1) * perGap).round() - (i * perGap).round()) * step,
  );
  // Any fraction forced by the fixed ends goes into a smaller gap.
  // This keeps it within one step of the others.
  final remainder = space - wholeTicks * step;
  if (remainder > 0) {
    final smallest = gaps.indexOf(gaps.reduce(math.min));
    gaps[smallest] += remainder;
  }
  return gaps;
}

class AssemblyResize {
  final Project project;
  final String? error;
  AssemblyResize(this.project, [this.error]);
}

typedef _PartSpan = ({Beam beam, double lo, double hi, int dim});

({
  List<_PartSpan> spans,
  List<({double lo, double hi})> intervals,
  double start,
  double extent,
  double fixed,
  double free,
})?
_assemblySpan(Iterable<Beam> members, Vector3 direction) {
  final spans = <_PartSpan>[];
  for (final b in members) {
    final coords = b.corners.map((p) => p.dot(direction));
    final basis = [b.along, b.across, b.up];
    final dim = basis.indexWhere((n) => n.dot(direction).abs() > 1 - 1e-7);
    spans.add((
      beam: b,
      lo: coords.reduce(math.min),
      hi: coords.reduce(math.max),
      dim: dim,
    ));
  }
  if (spans.isEmpty) return null;
  final start = spans.map((s) => s.lo).reduce(math.min),
      end = spans.map((s) => s.hi).reduce(math.max);
  final rigid =
      spans
          .where((s) => s.dim < 0 || s.beam.bevelled || s.beam.locked(s.dim))
          .toList()
        ..sort((a, b) => a.lo.compareTo(b.lo));
  final intervals = <({double lo, double hi})>[];
  for (final part in rigid) {
    if (intervals.isEmpty || intervals.last.hi < part.lo - 1e-7) {
      intervals.add((lo: part.lo, hi: part.hi));
    } else {
      final previous = intervals.removeLast();
      intervals.add((lo: previous.lo, hi: math.max(previous.hi, part.hi)));
    }
  }
  final fixed = intervals.fold(0.0, (a, b) => a + b.hi - b.lo);
  final free = end - start - fixed;
  return (
    spans: spans,
    intervals: intervals,
    start: start,
    extent: end - start,
    fixed: fixed,
    free: free,
  );
}

bool canResizeAssembly(Iterable<Beam> members, Vector3 direction) =>
    (_assemblySpan(members, direction)?.free ?? 0) >= 1e-6;

// Reserve spans occupied by rigid cross-sections. Scale only the intervals
// between them so a rail ending at a post face still ends at that same face.
AssemblyResize resizeAssembly(
  Project project,
  Set<int> ids,
  Vector3 direction,
  double target, {
  LengthUnit? displayUnit,
}) {
  final plan = _assemblySpan(
    project.beams.where((b) => ids.contains(b.id)),
    direction,
  );
  if (plan == null || (target - plan.extent).abs() < 1e-7) {
    return AssemblyResize(project);
  }
  final (:spans, :intervals, :start, :fixed, :free, extent: _) = plan;
  if (free < 1e-6) {
    return AssemblyResize(project, editorStrings.fixedDimensionsFillSpan);
  }
  if (target <= fixed) {
    final unit = displayUnit ?? project.unit;
    return AssemblyResize(
      project,
      editorStrings.overallSizeMustExceed(unit.format(fixed), unit.symbol),
    );
  }
  final factor = (target - fixed) / free;
  double map(double x) {
    final reserved = intervals.fold(
      0.0,
      (sum, i) => sum + (x - i.lo).clamp(0, i.hi - i.lo),
    );
    return start + reserved + (x - start - reserved) * factor;
  }

  final updates = <int, Beam>{};
  for (final s in spans) {
    final b = s.beam, origin = b.origin.dot(direction);
    final size = b.size.clone();
    if (s.dim >= 0 && !b.bevelled && !b.locked(s.dim)) {
      size[s.dim] = map(s.hi) - map(s.lo);
      if (size[s.dim] < .001) {
        return AssemblyResize(project, editorStrings.partDimensionIsTooSmall);
      }
      if (size[s.dim] < b.minimumSize(s.dim)) {
        return AssemblyResize(
          project,
          size[s.dim] < b.minimumHoleSize(s.dim)
              ? editorStrings.invalidHole
              : editorStrings.invalidRabbet,
        );
      }
    }
    updates[b.id] = b.copy(
      origin: b.origin + direction * (map(origin) - origin),
      size: size,
    );
  }
  return AssemblyResize(project.edit(ids, (b) => updates[b.id]!));
}
