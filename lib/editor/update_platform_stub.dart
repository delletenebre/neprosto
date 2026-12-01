import 'release_update.dart';

Uri? get updateWebBase => null;

Future<void> applyUpdate(
  AppUpdate update,
  Future<void> Function() saveSession,
) => throw UnsupportedError('Application updates');
