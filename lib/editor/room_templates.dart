part of 'project_templates.dart';

extension _RoomFurniture on _Parts {
  void hoodCabinet() {
    final s = editorStrings, t = measure(18, .75), back = measure(8, .25);
    final gap = measure(2, .125), frontY = t + gap;
    final bodyDepth = d - frontY, insideHeight = h - 2 * t;
    final chaseWidth = measure(240, 9), chaseDepth = measure(210, 8.5);
    final left = (w - chaseWidth) / 2, right = w - left;
    final rear = d - back, cheekFront = rear - chaseDepth;
    final pipeY = rear - chaseDepth / 2, bore = measure(160, 6.25);
    EdgeBanding tape(Set<PanelEdge> edges, {double thickness = 1}) =>
        EdgeBanding(edges: edges, rgb: finish.rgb, thickness: thickness);
    final nearEdge = tape({PanelEdge.near});
    final sideEdges = tape({PanelEdge.start, PanelEdge.end, PanelEdge.near});
    final sides = [
      for (final x in [0.0, w - t])
        side(s.sidePanel, x, frontY, 0, t, bodyDepth, h, banding: sideEdges),
    ];
    final panels = <int>[];
    final endInset = measure(45, 1.75);
    void confirmatJoint(int receiver, int through, {bool narrowRail = false}) {
      final screwInset = narrowRail ? measure(20, .75) : endInset;
      final dowelInset = narrowRail
          ? measure(32, 1.25)
          : endInset + measure(32, 1.25);
      _fastenPair(receiver, through, screwInset, ConnectionFitting.screw7x50);
      _fastenPair(
        receiver,
        through,
        dowelInset,
        const ConnectionFitting.dowel(30, diameter: 8),
      );
    }

    for (final z in [0.0, h - t]) {
      final panel = flat(
        z == 0 ? s.bottomPanel : s.topPanel,
        t,
        frontY,
        z,
        w - 2 * t,
        bodyDepth,
        t,
        banding: nearEdge,
      );
      beams[panel] = beams[panel].copy(
        holes: [
          PanelHole(w / 2 - t, pipeY - frontY, bore, name: s.ductOpening),
        ],
      );
      panels.add(panel);
      for (final side in sides) {
        confirmatJoint(panel, side);
      }
    }
    final backPanel = front(
      s.backPanel,
      t,
      rear,
      t,
      w - 2 * t,
      back,
      insideHeight,
    );
    final cover = front(
      s.chaseCover,
      left,
      cheekFront - t,
      t,
      chaseWidth,
      t,
      insideHeight,
      banding: tape({PanelEdge.near, PanelEdge.far}),
    );
    final bay = left - t, railHeight = measure(80, 3);
    const coverScrew = ConnectionFitting.screw(4, 35, 3);
    const backScrew = ConnectionFitting.screw(3.5, 20, 2.5);
    for (final (i, x) in [t, right].indexed) {
      final cheek = side(
        s.chaseSide,
        i == 0 ? left : right - t,
        cheekFront,
        t,
        t,
        chaseDepth,
        insideHeight,
      );
      final shelf = flat(
        s.shelfPart,
        x,
        cheekFront,
        h / 2,
        bay,
        chaseDepth,
        t,
        banding: nearEdge,
      );
      final rail = front(
        s.hangingRail,
        x,
        rear - t,
        h - t - railHeight,
        bay,
        t,
        railHeight,
        banding: nearEdge,
      );
      for (final panel in panels) {
        confirmatJoint(cheek, panel);
      }
      for (final support in [sides[i], cheek]) {
        confirmatJoint(shelf, support);
        confirmatJoint(rail, support, narrowRail: true);
      }
      _fastenPair(cheek, cover, measure(65, 2.5), coverScrew);
      _fastenPair(cheek, backPanel, measure(120, 4.75), backScrew);
      _fastenPair(rail, backPanel, endInset, backScrew);
    }

    for (final (i, hinge) in [DoorHinge.left, DoorHinge.right].indexed) {
      final width = (w - 4 * gap) / 2, height = h - 2 * gap;
      final x = i == 0 ? gap : w - gap - width;
      // Stock length points upwards. The reverse face of each door faces the shelves.
      final door = Beam(
        beams.length + 1,
        hinge.label,
        Vector3(x, 0, gap),
        Vector3(height, width, t),
        axis(2),
        axis(0),
        finish: finish,
        banding: tape(PanelEdge.values.toSet(), thickness: 2),
        hinge: hinge,
        holes: [
          for (final fromTop in [false, true])
            PanelHole(
              measure(90, 3.5),
              measure(22, .875),
              measure(35, 1.375),
              depth: measure(12, .5),
              back: true,
              fromEnd: fromTop,
              fromFarEdge: i == 1,
              boringEdge: i == 0 ? PanelEdge.near : PanelEdge.far,
              name: s.hingeCup,
            ),
        ],
      );
      beams.add(door);
    }
  }

  // Place a fitting at the same setback from either end of the shared face.
  void _fastenPair(
    int receiver,
    int through,
    double inset,
    ConnectionFitting fitting,
  ) {
    final contact = connectionContacts([beams[receiver], beams[through]])
        .singleWhere((c) => c.part.id == beams[receiver].id);
    final (start, end) = contact.limits(contact.center, contact.along)!;
    for (final offset in [start + inset, end - inset]) {
      final point = contact.center + contact.along * offset;
      final drilling = contact.bore(fitting, point);
      if (drilling.issue case final issue?) {
        throw StateError('${contact.part.name} / ${contact.mate.name}: $issue');
      }
      for (final i in [receiver, through]) {
        beams[i] = withDrillLayout(beams[i], drilling.layouts[beams[i].id]!);
      }
    }
  }

  void sinkBase() {
    final s = editorStrings, t = measure(18, .75), base = measure(100, 4);
    final setback = measure(70, 3), rail = measure(90, 3.5);
    for (final x in [0.0, w - t]) {
      side(s.sidePanel, x, setback, 0, t, d - setback, base);
      side(s.sidePanel, x, 0, base, t, d, h - base);
    }
    front(s.plinth, t, setback, 0, w - 2 * t, t, base);
    flat(s.bottomPanel, t, 0, base, w - 2 * t, d, t);
    for (final y in [0.0, d - rail]) {
      flat(s.frameRail, t, y, h - t, w - 2 * t, rail, t);
    }
    front(s.frameRail, t, d - t, base + t, w - 2 * t, t, rail);
  }

  void platformBed() {
    final s = editorStrings, rail = measure(30, 2), apron = measure(180, 7);
    final cleat = measure(30, 1.5), foot = measure(70, 3);
    final slat = measure(90, 3.5), slatT = measure(20, .75);
    final seat = h - measure(30, 1.25) - slatT;
    final length = d - 2 * rail, width = w - 2 * rail;
    for (final y in [0.0, d - rail]) {
      front(s.frameRail, 0, y, h - apron, w, rail, apron);
    }
    for (final x in [0.0, w - rail]) {
      cross(
        s.sideRail(x == 0 ? 1 : 2),
        x,
        rail,
        h - apron,
        length,
        apron,
        rail,
      );
    }
    for (final x in [rail, w - rail - cleat]) {
      cross(s.slatLedger, x, rail, seat - cleat, length, cleat, cleat);
    }
    for (final x in [0.0, w - foot]) {
      for (final y in [0.0, d - foot]) {
        post(x, y, 0, h - apron, foot);
      }
    }
    final spine = measure(70, 3);
    cross(
      s.centerRail,
      (w - cleat) / 2,
      rail,
      seat - spine,
      length,
      spine,
      cleat,
    );
    for (final y in [rail, (d - foot) / 2, d - rail - foot]) {
      post((w - foot) / 2, y, 0, seat - spine, foot);
    }
    for (var i = 0; i < 16; i++) {
      flat(
        s.bedSlat,
        rail,
        rail + i * (length - slat) / 15,
        seat,
        width,
        slat,
        slatT,
      );
    }
  }

  void basinShelf() {
    final s = editorStrings, t = measure(18, .75);
    final cutout = measure(200, 8), openingDepth = measure(230, 9);
    final frontDepth = d - openingDepth, wing = (w - cutout) / 2 - t;
    for (final x in [0.0, w - t]) {
      side(s.sidePanel, x, 0, 0, t, d, h);
    }
    for (final z in [0.0, h - t]) {
      flat(s.shelfPart, t, 0, z, w - 2 * t, frontDepth, t);
      for (final x in [t, w - t - wing]) {
        flat(s.shelfWing, x, frontDepth, z, wing, openingDepth, t);
      }
    }
    final high = measure(80, 3);
    for (final x in [t, w - t - wing]) {
      front(s.hangingRail, x, d - t, h - t - high, wing, t, high);
    }
  }

  void fileTrays() {
    final s = editorStrings, t = measure(12, .5), tray = measure(6, .25);
    final cleat = measure(10, .5), depth = d - t;
    for (final x in [0.0, w - t]) {
      side(s.sidePanel, x, 0, 0, t, depth, h);
    }
    front(s.backPanel, 0, depth, 0, w, t, h);
    for (final z in [cleat, h / 2 - tray, h - tray]) {
      for (final x in [t, w - t - cleat]) {
        cross(s.slatLedger, x, 0, z - cleat, depth, cleat, cleat);
      }
      flat(s.paperTray, t, 0, z, w - 2 * t, depth, tray);
    }
  }
}
