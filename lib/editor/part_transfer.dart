part of 'controller.dart';

extension PartTransfer on Editor {
  Project selectedParts({bool includeDimensions = true}) {
    // A complete hinged assembly also needs its hidden members.
    final doors = {
      for (final id in selection)
        for (final group in project.byId[id]?.groupPath ?? const <int>[])
          if (project.groupDoors.containsKey(group)) group,
    };
    for (final part in project.beams) {
      if (!part.hidden && !selection.contains(part.id)) {
        doors.removeAll(part.groupPath);
      }
    }
    final members = project.beams
        .where(
          (part) =>
              selection.contains(part.id) || part.groupPath.any(doors.contains),
        )
        .toList();
    final ids = {for (final part in members) part.id};
    final incompleteGroups = {
      for (final part in project.beams)
        if (!ids.contains(part.id)) ...part.groupPath,
    };
    return Project(
      '',
      members,
      [
        if (includeDimensions)
          for (final d in project.dimensions)
            if (ids.contains(d.a.beam) && ids.contains(d.b.beam)) d,
      ],
      project.unit,
      null,
      project.groupNames,
      0,
      {
        for (final entry in project.groupDoors.entries)
          if (!incompleteGroups.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  void pasteParts(Project parts) {
    if (!parts.beams.any((part) => !part.hidden)) return;
    resetTransient();
    tool = Tool.select;
    _insertParts(parts);
  }

  void _insertParts(Project parts, {Vector3? offset}) {
    var nextId = project.nextId, nextGroup = project.nextGroup;
    final ids = {for (final part in parts.beams) part.id: nextId++};
    final groupSizes = <int, int>{};
    for (final group in parts.beams.expand((part) => part.groupPath)) {
      groupSizes[group] = (groupSizes[group] ?? 0) + 1;
    }
    final groups = {
      for (final entry in groupSizes.entries)
        if (offset != null ||
            entry.value > 1 ||
            parts.groupDoors.containsKey(entry.key))
          entry.key: nextGroup++,
    };
    var translation = offset ?? Vector3.zero();
    if (project.workspaceSize case final room? when offset == null) {
      final bounds = parts.partBounds!;
      for (var i = 0; i < 3; i++) {
        final extent = bounds.high[i] - bounds.low[i];
        final available = room[i] - extent;
        final start = available > 0 ? bounds.low[i].clamp(0.0, available) : 0.0;
        translation[i] = start - bounds.low[i];
      }
    }
    final copies = [
      for (final part in parts.beams)
        part.copy(
          id: ids[part.id]!,
          origin: part.origin + translation,
          groupPath: part.groupPath.map((group) => groups[group]).nonNulls,
        ),
    ];
    final newIds = ids.values.toSet();
    var placed = project.copy(
      beams: [...project.beams, ...copies],
      groupNames: {
        ...project.groupNames,
        for (final entry in groups.entries)
          entry.value: ?parts.groupNames[entry.key],
      },
      groupDoors: {
        ...project.groupDoors,
        for (final entry in groups.entries)
          entry.value: ?parts.groupDoors[entry.key],
      },
    );
    if (offset == null && project.beams.isNotEmpty) {
      final delta = duplicateOffset(placed, newIds, keepFreePosition: true);
      if (delta.length2 > 0) {
        placed = placed.move(newIds, delta);
        translation = translation + delta;
      }
    }
    if (parts.dimensions.isNotEmpty) {
      Anchor remap(Anchor a) => Anchor(
        a.resolve(parts) + translation,
        ids[a.beam],
        a.corner,
        a.local,
        a.label,
        a.face,
      );
      placed = placed.copy(
        dimensions: [
          ...placed.dimensions,
          for (final d in parts.dimensions)
            if (ids.containsKey(d.a.beam) && ids.containsKey(d.b.beam))
              Dimension(
                remap(d.a),
                remap(d.b),
                clearance: d.clearance,
                name: d.name,
                projectionAxis: d.projectionAxis,
                locked: d.locked,
              ),
        ],
      );
    }
    selection = newIds;
    commit(placed);
  }
}
