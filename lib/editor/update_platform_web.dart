import 'package:web/web.dart' as web;

import 'release_update.dart';

Uri get updateWebBase => Uri.parse(web.document.baseURI);

Future<void> applyUpdate(
  AppUpdate update,
  Future<void> Function() saveSession,
) async {
  await saveSession();
  final location = web.window.location;
  final current = Uri.parse(location.href);
  final next = current.replace(
    queryParameters: {
      ...current.queryParametersAll,
      'release': [update.version],
    },
  );
  location.replace(next.toString());
}
