part of 'project_templates.dart';

extension _CatalogHome on _Parts {
  Project toyChestPlan() {
    final s = editorStrings, q = measure;
    for (final x in [q(20, 0.75), q(820, 30.75)]) {
      for (final y in [q(20, 0.75), q(520, 20.25)]) {
        for (var j = 0; j < 2; j++) {
          stile(
            s.uprightPost,
            x,
            y + j * q(20, 0.75),
            0,
            q(40, 1.5),
            q(20, 0.75),
            q(600, 23.25),
          );
        }
      }
      cross(
        s.frameRail,
        x,
        q(60, 2.25),
        q(30, 1.125),
        q(460, 18),
        q(40, 1.5),
        q(20, 0.75),
      );
    }
    for (final y in [q(40, 1.5), q(520, 20.25)]) {
      front(
        s.frameRail,
        q(60, 2.25),
        y,
        q(30, 1.125),
        q(760, 28.5),
        q(20, 0.75),
        q(40, 1.5),
      );
    }
    for (var i = 0; i < 5; i++) {
      final board = q(90, 3.375);
      final z = board + i * (h - q(20, .75) - 2 * board) / 4;
      for (final y in [q(20, 0.75), q(540, 21)]) {
        front(
          s.frontPanel,
          q(60, 2.25),
          y,
          z,
          q(760, 28.5),
          i == 4 && y > d / 2 ? d - y : q(20, 0.75),
          q(90, 3.375),
        );
      }
      for (final x in [q(20, 0.75), q(840, 31.5)]) {
        cross(
          s.sidePanel,
          x,
          q(60, 2.25),
          z,
          q(460, 18),
          q(90, 3.375),
          q(20, 0.75),
        );
      }
    }
    for (var i = 0; i < 9; i++) {
      add(
        s.deckBoard,
        q(60, 2.25) + i * q(85, 3.1875),
        q(40, 1.5),
        q(70, 2.625),
        q(500, 19.5),
        q(80, 3),
        q(20, 0.75),
        1,
        0,
      );
    }
    final lidStart = beams.length;
    for (var i = 0; i < 6; i++) {
      flat(
        s.topPanel,
        q(20, 0.75),
        q(20, .75) + i * (d - q(20, .75) - q(90, 3.375)) / 5,
        q(600, 23.25),
        q(840, 31.5),
        q(90, 3.375),
        q(20, 0.75),
      );
    }
    for (final x in [0.0, q(860, 32.25)]) {
      cross(
        s.frameRail,
        x,
        q(20, 0.75),
        q(600, 23.25),
        q(550, 21.25),
        q(20, 0.75),
        q(20, 0.75),
      );
    }
    front(
      s.frameRail,
      0,
      0,
      q(600, 23.25),
      q(880, 33),
      q(20, 0.75),
      q(20, 0.75),
    );
    for (final x in [q(65, 2.4375), q(395, 14.8125), q(725, 27.1875)]) {
      cross(
        s.frameRail,
        x,
        q(60, 2.25),
        q(580, 22.5),
        q(460, 18),
        q(20, 0.75),
        q(90, 3.375),
      );
    }
    const lid = 1;
    for (var i = lidStart; i < beams.length; i++) {
      beams[i] = beams[i].copy(group: lid);
    }
    return Project(template.title, beams, const [], unit).copy(
      groupNames: {lid: s.chestLid},
      groupDoors: {lid: GroupDoor(DoorHinge.top, axis(0), axis(1))},
    );
  }
}
