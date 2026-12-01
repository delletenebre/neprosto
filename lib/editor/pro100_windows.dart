import 'dart:io';
import 'dart:typed_data';

File get _clipboard => File(
  '${Directory.systemTemp.path}\\AB58759D694C45D8806CF57E258B4B1B.45BB436E26E945898D30F3FA9927A326',
);

bool get hasPro100Clipboard => Platform.isWindows;

Future<DateTime?> selectionTimestamp() async {
  final stat = await _clipboard.stat();
  return stat.type == FileSystemEntityType.file ? stat.modified : null;
}

Future<Uint8List?> freshPro100Selection(DateTime? previous) async {
  final stamp = await selectionTimestamp();
  if (stamp == null || previous != null && !stamp.isAfter(previous)) {
    return null;
  }
  final bytes = await _clipboard.readAsBytes();
  if (await selectionTimestamp() != stamp || bytes.length < 22) return null;
  if (String.fromCharCodes(bytes.take(4)) != 'PSTO') return null;
  return bytes;
}

// Portable PRO100 installations need no file association on Windows.
Future<void> openInPro100(String path) async {
  if (!Platform.isWindows) return;
  final drive = Platform.environment['SystemDrive'] ?? 'C:';
  final exe = File('$drive\\PRO100v7.08x64\\PRO100.exe');
  if (!await exe.exists()) return;
  await Process.start(exe.path, [path], mode: ProcessStartMode.detached);
}
