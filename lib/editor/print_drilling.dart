import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart' show listEquals;

import '../l10n/app_localizations.dart';
import 'exploded_annotations.dart';
import 'model.dart';
import 'step.dart';

/// Coordinates are millimetres on the named stock face. The horizontal axis
/// follows length (width on an end), the vertical axis width or thickness.
typedef PrintBore = ({
  int face,
  Offset center,
  Offset? pilotTip,
  Offset datum,
  String fitting,
  double diameter,
  double? depth,
  String note,
});

typedef BoreSetup = ({int face, Offset datum, String fitting, String note});

class DrawingParts {
  DrawingParts(Project source, this.input, FittingLibrary library, this.strings)
    : project = _assembly(source) {
    groups = explodedPartGroups(project.beams, input);
    for (final fitting in project.installedConnections) {
      final choice = fitting.choice(project, library);
      final name = choice is FittingTemplate
          ? '${choice.label} · ${unit.format(choice.width)} × ${unit.format(choice.height)} ${unit.symbol}'
          : choice?.label ??
                (fitting.name.isNotEmpty
                    ? fitting.name
                    : fitting.kind?.label ?? strings.savedFitting);
      hardware.update(name, (n) => n + 1, ifAbsent: () => 1);
      for (final entry in fitting.refs.entries) {
        for (final ref in entry.value) {
          _fittings[(entry.key, ref)] = name;
          // Older projects store through bores on face A. A screw enters
          // from the outside of its clearance panel, opposite the mating point.
          if (fitting.refs.length == 2 &&
              (fitting.kind == EdgeHoleKind.confirmat ||
                  fitting.kind == EdgeHoleKind.woodScrew)) {
            final bore = fitting.drills[entry.key]!.first;
            if (bore.through) {
              final part = project.byId[entry.key]!;
              final plane = (fitting.position - part.origin).dot(
                [part.along, part.across, part.up][bore.axis],
              );
              _entryFaces[(entry.key, ref)] =
                  2 * bore.axis + (plane < part.size[bore.axis] / 2 ? 1 : 0);
            }
          }
        }
      }
    }
  }

  final Project project;
  final LengthInput input;
  LengthUnit get unit => input.unit;
  final AppLocalizations strings;
  late final List<ExplodedPartGroup> groups;
  final hardware = <String, int>{};
  final _fittings = <(int, HoleRef), String>{};
  final _entryFaces = <(int, HoleRef), int>{};

  // Visibility, selection and door animation are presentation choices. Resolve
  // mating holes on a closed assembly so both sides identify one installation.
  static Project _assembly(Project project) {
    // Closing a parent updates the axes of its nested doors.
    for (final group in project.groupDoors.keys) {
      if (project.groupDoors[group] case final door? when door.isOpen) {
        project = door.swing(project, group)(1);
      }
    }
    if (project.hasHiddenParts || project.beams.any((b) => b.doorOpen)) {
      project = project.copy(
        beams: [
          for (final part in project.beams)
            (part.doorOpen ? part.swingDoor(1) : part).copy(hidden: false),
        ],
      );
    }
    return project;
  }

  // Identical blanks can use different user-picked datums or fittings. Keep
  // the assembly letter, but print each distinct drilling setup with its parts.
  Map<List<PrintBore>, List<int>> variants(ExplodedPartGroup group) {
    final result = LinkedHashMap<List<PrintBore>, List<int>>(
      equals: listEquals,
      hashCode: Object.hashAll,
    );
    for (final id in group.ids) {
      final marks = _bores(project.byId[id]!).toList()
        ..sort((a, b) {
          for (final diff in [
            a.face.compareTo(b.face),
            a.center.dx.compareTo(b.center.dx),
            a.center.dy.compareTo(b.center.dy),
            a.diameter.compareTo(b.diameter),
          ]) {
            if (diff != 0) return diff;
          }
          return 0;
        });
      (result[marks] ??= []).add(id);
    }
    return result;
  }

  Iterable<PrintBore> _bores(Beam part) sync* {
    final size = part.size;
    for (final (i, hole) in part.holes.indexed) {
      final fitting = _fittings[(part.id, (HoleKind.face, i))] ?? hole.name;
      final center = Offset(hole.centerX(size), hole.centerY(size));
      final anchor = hole.anchorFace;
      final host = anchor != null && anchor >= 0 && anchor < part.holes.length
          ? part.holes[anchor]
          : null;
      final datum = host != null
          ? Offset(host.centerX(size), host.centerY(size))
          : hole.datum != null
          ? Offset(hole.datum!.u, hole.datum!.v)
          : Offset(hole.fromEnd ? size.x : 0, hole.fromFarEdge ? size.y : 0);
      yield (
        face: _entryFaces[(part.id, (HoleKind.face, i))] ?? (hole.back ? 5 : 4),
        center: center,
        pilotTip: null,
        datum: datum,
        diameter: hole.diameter,
        depth: hole.depth,
        fitting: fitting,
        note: '',
      );
      if (hole.boltBore case final bolt? when hole.boringEdge != null) {
        final edge = hole.boringEdge!;
        final far = edge.alongWidth ? hole.fromFarEdge : hole.fromEnd;
        yield (
          face: edge.faceIndex,
          pilotTip: null,
          center: Offset(
            edge.alongWidth ? center.dy : center.dx,
            hole.back ? size.z - bolt.faceOffset : bolt.faceOffset,
          ),
          datum: Offset(far ? edge.length(size) : 0, hole.back ? size.z : 0),
          diameter: bolt.diameter,
          depth: edge.centerInset(hole, size),
          fitting: fitting,
          note: '',
        );
      }
    }
    for (final (i, hole) in part.edgeHoles.indexed) {
      final edge = hole.edge;
      final datum = hole.datum;
      final zero = datum == null
          ? Offset(hole.fromEnd ? edge.length(size) : 0, 0)
          : Offset(datum.u, datum.v);
      final fitting =
          _fittings[(part.id, (HoleKind.edge, i))] ??
          (hole.name.isNotEmpty ? hole.name : hole.kind.label);
      if (hole.kind == EdgeHoleKind.pocket) {
        final drills = hole.drills(size);
        final entry = drills.first.entry, tip = drills.last.stop;
        final surface = hole.entryFace, joint = hole.joiningFace;
        final normal = surface ~/ 2;
        Offset onFace(Vector3 p) =>
            Offset(p[normal == 0 ? 1 : 0], p[normal == 2 ? 1 : 2]);
        // Project the edge datum onto the entry face parallel to the inclined bit.
        final z = datum == null
            ? 0.0
            : (surface.isOdd ? hole.sectionHeight(size) - zero.dy : zero.dy);
        final inset = z / math.tan(pocketAngle);
        final origin = Vector3.zero()
          ..[joint ~/ 2] = joint.isOdd ? size[joint ~/ 2] - inset : inset
          ..[hole.rowAxis] =
              datum?.u ?? (hole.fromEnd ? hole.rowLength(size) : 0);
        yield (
          face: surface,
          center: onFace(entry),
          pilotTip: onFace(tip),
          datum: onFace(origin),
          fitting: fitting,
          diameter: hole.diameter,
          depth: hole.depth,
          note:
              '15° · ${strings.connectionPilotDiameter} Ø${input.formatDimension(pocketPilotDiameter)} ${unit.symbol} · ${strings.pocketShoulder}',
        );
      } else {
        yield (
          face: _entryFaces[(part.id, (HoleKind.edge, i))] ?? edge.faceIndex,
          center: Offset(hole.position(size), hole.height),
          pilotTip: null,
          datum: zero,
          fitting: fitting,
          diameter: hole.diameter,
          depth: hole.depth,
          note: '',
        );
      }
    }
  }
}

Map<BoreSetup, List<PrintBore>> drillingSetups(List<PrintBore> marks) {
  final setups = <BoreSetup, List<PrintBore>>{};
  for (final mark in marks) {
    final key = (
      face: mark.face,
      fitting: mark.fitting,
      datum: mark.datum,
      note: mark.note,
    );
    (setups[key] ??= []).add(mark);
  }
  return setups;
}
