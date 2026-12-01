import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/widgets.dart';

import '../l10n/strings.dart';
import 'desktop.dart';
import 'palette.dart';
import 'project_tabs.dart';
import 'storage.dart';

enum ProjectTabChoice { opened, create }

Future<ProjectTabChoice?> chooseProjectForTab(
  BuildContext context,
  List<RecentProject> recent, {
  required Future<bool> Function(RecentProject?) onOpen,
  DialogSource? source,
}) {
  var opening = false;
  String? error;
  return showDeskDialog<ProjectTabChoice>(
    context: context,
    source: source,
    builder: (_) => StatefulBuilder(
      builder: (ctx, update) {
        final strings = ctx.strings;
        Future<void> open([RecentProject? project]) async {
          if (opening) return;
          update(() {
            opening = true;
            error = null;
          });
          try {
            if (await onOpen(project) && ctx.mounted) {
              Navigator.pop(ctx, ProjectTabChoice.opened);
              return;
            }
          } catch (failure) {
            error = projectOpenErrorMessage(failure);
          }
          if (ctx.mounted) update(() => opening = false);
        }

        return PopScope(
          canPop: !opening,
          child: DeskDialog(
            title: Text(strings.recentProjects),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (recent.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      strings.noRecentProjects,
                      style: TextStyle(color: ctx.colors.muted),
                    ),
                  )
                else
                  RecentProjectList(
                    recent: recent,
                    onOpen: opening ? null : open,
                  ),
                if (error case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: controlGap),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: TextStyle(color: ctx.colors.danger),
                      ),
                    ),
                  ),
              ],
            ),
            actions: [
              DeskButton(
                plain: true,
                onPressed: opening ? null : () => Navigator.pop(ctx),
                child: Text(strings.cancel),
              ),
              DeskButton(
                onPressed: opening ? null : open,
                child: Text(strings.openProjectMenu),
              ),
              DeskButton(
                primary: true,
                onPressed: opening
                    ? null
                    : () => Navigator.pop(ctx, ProjectTabChoice.create),
                child: Text(strings.createProject),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class RecentProjectList extends StatelessWidget {
  const RecentProjectList({
    super.key,
    required this.recent,
    required this.onOpen,
  });

  final List<RecentProject> recent;
  final ValueChanged<RecentProject>? onOpen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final project in recent)
        DeskControl(
          onPressed: onOpen == null ? null : () => onOpen!(project),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            children: [
              Icon(CupertinoIcons.doc, size: 18, color: context.colors.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (project.file case final file?)
                      Text(
                        file.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: context.colors.muted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
