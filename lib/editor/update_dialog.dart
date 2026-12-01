import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/strings.dart';
import 'desktop.dart';
import 'palette.dart';
import 'release_update.dart';
import 'update_platform.dart';

UpdateTarget? get _target => kIsWeb
    ? UpdateTarget.web
    : switch (defaultTargetPlatform) {
        TargetPlatform.macOS => UpdateTarget.macos,
        TargetPlatform.windows => UpdateTarget.windows,
        TargetPlatform.linux => UpdateTarget.linux,
        _ => null,
      };

class VersionButton extends StatelessWidget {
  const VersionButton({super.key, required this.saveSession});

  final Future<void> Function() saveSession;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: context.strings.appUpdates,
    child: DeskControl(
      foreground: context.colors.muted,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(24, 24),
      onPressed: () => showDeskDialog<void>(
        context: context,
        builder: (_) => _UpdateDialog(saveSession),
      ),
      child: Text(
        appVersion.isEmpty ? 'dev' : 'v$appVersion',
        style: const TextStyle(fontSize: 11),
      ),
    ),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog(this.saveSession);
  final Future<void> Function() saveSession;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  final client = http.Client();
  AppUpdate? update;
  bool checking = false, checkFailed = false;
  bool installing = false, installFailed = false;

  bool get canCheck => appVersion.isNotEmpty && _target != null;
  bool get canInstall =>
      update != null &&
      !update!.waitingForWeb &&
      (kIsWeb || update!.asset != null);

  @override
  void initState() {
    super.initState();
    if (canCheck) check();
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  Future<void> check() async {
    if (checking) return;
    setState(() {
      checking = true;
      checkFailed = false;
      installFailed = false;
      update = null;
    });
    try {
      final result = await checkForAppUpdate(
        client,
        current: appVersion,
        target: _target!,
        webBase: updateWebBase,
      );
      if (mounted) setState(() => update = result);
    } catch (_) {
      if (mounted) setState(() => checkFailed = true);
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> install() async {
    if (installing) return;
    setState(() {
      installing = true;
      installFailed = false;
    });
    try {
      await applyUpdate(update!, widget.saveSession);
    } catch (_) {
      if (mounted) {
        setState(() {
          installing = false;
          installFailed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final current = update;
    final diskImage = current?.asset?.isDiskImage == true;
    final message = switch ((
      checking,
      installing,
      installFailed,
      checkFailed,
    )) {
      (true, _, _, _) => s.updateChecking,
      (_, true, _, _) => kIsWeb ? s.updateReloading : s.updateDownloading,
      (_, _, true, _) => s.updateInstallFailed,
      (_, _, _, true) => s.updateCheckFailed,
      _ when !canCheck => s.updateDevelopmentBuild,
      _ when current == null => s.updateCurrent,
      _ when current.waitingForWeb => s.updateWaitingForWeb(current.version),
      _ when !canInstall => s.updateManual(current.version),
      _ when diskImage => s.updateDiskImage(current.version),
      _ => s.updateAvailable(current.version),
    };
    return PopScope(
      canPop: !installing,
      child: DeskDialog(
        title: Text(s.appUpdates),
        requiresInput: installing,
        maxWidth: 430,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            if (appVersion.isNotEmpty)
              Text(
                s.updateInstalledVersion(appVersion),
                style: TextStyle(color: context.colors.muted),
              ),
            Text(
              message,
              style: TextStyle(
                color: checkFailed || installFailed
                    ? context.colors.danger
                    : null,
              ),
            ),
            if (checking || installing) const LinearProgressIndicator(),
          ],
        ),
        actions: [
          DeskButton(
            plain: true,
            onPressed: installing ? null : () => Navigator.pop(context),
            child: Text(s.close),
          ),
          if (!checking &&
              !installing &&
              current != null &&
              !kIsWeb &&
              (!canInstall || installFailed))
            DeskButton(
              onPressed: () => launchUrl(
                current.releasePage,
                mode: LaunchMode.externalApplication,
              ),
              child: Text(s.updateOpenRelease),
            ),
          if (!checking && !installing && canCheck)
            if (canInstall)
              DeskButton(
                primary: true,
                onPressed: install,
                child: Text(
                  kIsWeb
                      ? s.updateReload
                      : diskImage
                      ? s.updateOpenDiskImage
                      : s.updateInstall,
                ),
              )
            else
              DeskButton(onPressed: check, child: Text(s.updateCheck)),
        ],
      ),
    );
  }
}
