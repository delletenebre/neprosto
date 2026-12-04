part of 'contact.dart';

enum MoveDatum {
  inner,
  outer,
  centers;

  (Vector3, Vector3) between(
    (Vector3, Vector3) first,
    (Vector3, Vector3) second,
  ) => switch (this) {
    inner => (first.$2, second.$1),
    outer => (first.$1, second.$2),
    centers => ((first.$1 + first.$2) * .5, (second.$1 + second.$2) * .5),
  };
}

typedef MoveMeasurements = ({
  MoveDatum datum,
  (Vector3, Vector3) span,
  List<(Vector3, Vector3)> ends,
});

/// Project the stock's cross-section onto the ruler. A line through the near
/// corner alone can miss the outermost end of a tilted or mitred workpiece.
(Vector3, Vector3)? _stockEnds(
  Beam stock,
  Vector3 point,
  Vector3 normal,
  Vector3 along,
) {
  var lo = double.infinity, hi = double.negativeInfinity;
  void include(Vector3 p) {
    final t = (p - point).dot(along);
    lo = math.min(lo, t);
    hi = math.max(hi, t);
  }

  forEachBoxEdge(stock.corners, (a, b) {
    final da = (a - point).dot(normal), db = (b - point).dot(normal);
    if (da.abs() < 1e-7) include(a);
    if (db.abs() < 1e-7) include(b);
    if (da * db < 0) include(a + (b - a) * (da / (da - db)));
  });
  return lo <= hi ? (point + along * lo, point + along * hi) : null;
}

/// A translation which brings two surface points together in the work plane.
class _TouchOffset {
  final Vector3 moving, fixed;
  late final delta = fixed - moving;
  _TouchOffset(this.moving, this.fixed);
}

/// The boundary of all in-plane translations at which these solids intersect.
/// Each boundary point retains a point on each part, so the ruler can follow
/// an edge around a corner as well as measure between parallel faces.
class _ContactSection {
  final Vector3 normal;
  final double depth;
  final List<_TouchOffset> outline;

  _ContactSection(_Solid a, _Solid b, this.normal, this.depth)
    : outline = _outline(a, b, normal, depth);

  static List<_TouchOffset> _outline(
    _Solid a,
    _Solid b,
    Vector3 normal,
    double depth,
  ) {
    final points = <_TouchOffset>[];
    // Vertices of the section pair a vertex on one solid with an edge on the
    // other at the same height. Their convex hull contains every contact.
    void sample(_Solid vertices, _Solid edges, bool reverse) {
      forEachBoxEdge(edges.corners, (p, q) {
        final edge = q - p, rise = normal.dot(edge);
        if (rise.abs() < 1e-9) return;
        for (final v in vertices.corners) {
          final t = (normal.dot(v - p) + (reverse ? -depth : depth)) / rise;
          if (t < -1e-9 || t > 1 + 1e-9) continue;
          final cut = p + edge * t.clamp(0.0, 1.0);
          points.add(reverse ? _TouchOffset(cut, v) : _TouchOffset(v, cut));
        }
      });
    }

    sample(a, b, false);
    sample(b, a, true);
    if (points.isEmpty) return [];
    final u = normal
        .cross(normal.z.abs() < .9 ? axis(2) : axis(0))
        .normalized();
    final v = normal.cross(u);
    points.sort((a, b) {
      final x = a.delta.dot(u).compareTo(b.delta.dot(u));
      return x != 0 ? x : a.delta.dot(v).compareTo(b.delta.dot(v));
    });
    List<_TouchOffset> chain(Iterable<_TouchOffset> sorted) {
      final hull = <_TouchOffset>[];
      for (final p in sorted) {
        while (hull.length >= 2) {
          final end = hull.last.delta;
          final edge = end - hull[hull.length - 2].delta;
          if (normal.dot(edge.cross(p.delta - end)) > 1e-8) break;
          hull.removeLast();
        }
        hull.add(p);
      }
      hull.removeLast();
      return hull;
    }

    return [...chain(points), ...chain(points.reversed)];
  }

  (Vector3, Vector3)? gapAt(Vector3 offset) {
    if (outline.length < 2) return null;
    var best = double.infinity, inside = true;
    (Vector3, Vector3)? segment;
    var a = outline.last;
    for (final b in outline) {
      final edge = b.delta - a.delta, toPart = offset - a.delta;
      if (normal.dot(edge.cross(toPart)) < -1e-8) inside = false;
      final t = edge.length2 < 1e-14
          ? 0.0
          : (toPart.dot(edge) / edge.length2).clamp(0.0, 1.0);
      final distance = (toPart - edge * t).length2;
      if (distance < best) {
        best = distance;
        segment = (
          a.moving + (b.moving - a.moving) * t + offset,
          a.fixed + (b.fixed - a.fixed) * t,
        );
      }
      a = b;
    }
    return inside && best > 1e-12 ? null : segment;
  }

  /// Intersect the locked path with the edges and rounded corners at the
  /// requested clearance. The caller checks each candidate against the solids.
  List<double> travelAtGap(Vector3 offset, Vector3 axis, double gap) {
    final travel = <double>[];
    var a = outline.last.delta;
    for (final vertex in outline) {
      final b = vertex.delta, edge = b - a;
      final outward = edge.cross(normal).normalized();
      final slope = outward.dot(axis);
      if (slope.abs() > 1e-9) {
        final t = (gap - outward.dot(offset - a)) / slope;
        final along = (offset + axis * t - a).dot(edge);
        if (along >= -1e-7 && along <= edge.length2 + 1e-7) travel.add(t);
      }
      final toCorner = b - offset, center = toCorner.dot(axis);
      final radius2 = gap * gap - (toCorner - axis * center).length2;
      if (radius2 >= 0) {
        final half = math.sqrt(radius2);
        travel.addAll([center - half, center + half]);
      }
      a = b;
    }
    return travel..sort((x, y) => x.abs().compareTo(y.abs()));
  }
}
