import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'desktop.dart';
import 'pro100_windows_stub.dart' if (dart.library.io) 'pro100_windows.dart';
import 'storage.dart';

Future<bool> _showPro100Prompt(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
}) async =>
    await showDeskDialog<bool>(
      context: context,
      builder: (ctx) => DeskDialog(
        maxWidth: 430,
        title: Text(title),
        content: Text(message),
        actions: [
          DeskButton(
            plain: true,
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.strings.cancel),
          ),
          DeskButton(
            primary: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirm),
          ),
        ],
      ),
    ) ??
    false;

Future<Uint8List?> preparePro100Import(
  BuildContext context,
  String path,
) async {
  final strings = context.strings;
  final name = Uri.file(path, windows: path.contains('\\')).pathSegments.last;
  if (!hasPro100Clipboard) {
    if (await _showPro100Prompt(
      context,
      title: name,
      message: strings.pro100Commercial,
      confirm: strings.pro100SaveHelper,
    )) {
      await savePro100Helper();
    }
    return null;
  }

  final previous = await selectionTimestamp();
  await openInPro100(path);
  var message = strings.pro100CopySelection;
  while (context.mounted &&
      await _showPro100Prompt(
        context,
        title: name,
        message: message,
        confirm: strings.open,
      )) {
    final bytes = await freshPro100Selection(previous);
    if (bytes != null) return bytes;
    message = strings.pro100CopyAgain;
  }
  return null;
}
