import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'release_update.dart';

Uri? get updateWebBase => null;

Future<File> _download(UpdateAsset asset, Directory directory) async {
  final client = http.Client();
  try {
    final response = await client
        .send(http.Request('GET', asset.url))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException(
        'Download: HTTP ${response.statusCode}',
        asset.url,
      );
    }
    final file = File.fromUri(directory.uri.resolve(asset.name));
    var received = 0;
    final sink = file.openWrite();
    try {
      await sink.addStream(
        response.stream.timeout(const Duration(seconds: 30)).map((chunk) {
          received += chunk.length;
          if (received > asset.size) {
            throw const FormatException('Invalid update size');
          }
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
    if (received != asset.size ||
        (await sha256.bind(file.openRead()).single).toString() !=
            asset.sha256) {
      throw const FormatException('Invalid update checksum');
    }
    return file;
  } finally {
    client.close();
  }
}

Future<void> applyUpdate(
  AppUpdate update,
  Future<void> Function() saveSession,
) async {
  final download = await Directory.systemTemp.createTemp('neprosto-update-');
  var handedOff = false;
  try {
    final file = await _download(update.asset!, download);
    if (Platform.isLinux) {
      await _scheduleLinuxUpdate(file, saveSession);
    } else {
      await saveSession();
      if (Platform.isMacOS) {
        if (!await launchUrl(file.uri, mode: LaunchMode.externalApplication)) {
          throw StateError('Could not open macOS Installer');
        }
        handedOff = true;
      } else if (Platform.isWindows) {
        final destination = File(Platform.resolvedExecutable).parent.path;
        await Process.start(
          file.path,
          ['/DIR=$destination', '/NORESTART'],
          mode: ProcessStartMode.detached,
          workingDirectory: download.path,
        );
        handedOff = true;
      } else {
        throw UnsupportedError('Application updates');
      }
    }
  } finally {
    // Installer windows open the downloaded file after the editor has exited.
    if (!handedOff) {
      try {
        await download.delete(recursive: true);
      } on FileSystemException {
        // The OS may clean up the remaining temporary file.
      }
    }
  }
  await ServicesBinding.instance.exitApplication(AppExitType.required);
}

Future<void> _scheduleLinuxUpdate(
  File archive,
  Future<void> Function() saveSession,
) async {
  final executable = File(Platform.resolvedExecutable);
  final bundle = executable.parent;
  const files = {'neprosto', 'data', 'lib'};
  final entries = await bundle.list(followLinks: false).toList();
  if (executable.uri.pathSegments.last != 'neprosto' ||
      entries.length != files.length ||
      entries.any(
        (entry) =>
            entry is Link ||
            !files.contains(File(entry.path).uri.pathSegments.last),
      ) ||
      !await File.fromUri(bundle.uri.resolve('lib/libflutter_linux_gtk.so'))
          .exists() ||
      !await Directory.fromUri(bundle.uri.resolve('data/flutter_assets/'))
          .exists()) {
    throw UnsupportedError(
      'The current executable is not in a standalone NeProSto bundle',
    );
  }

  final staging = await bundle.parent.createTemp('.neprosto-update-');
  try {
    final unpack = await Process.run('/usr/bin/tar', [
      '-xzf',
      archive.path,
      '-C',
      staging.path,
    ]);
    final newExecutable = File.fromUri(
      staging.uri.resolve('NeProSto/neprosto'),
    );
    if (unpack.exitCode != 0 || !await newExecutable.exists()) {
      throw const FormatException('Invalid Linux update bundle');
    }
    final helper = File.fromUri(staging.uri.resolve('install.sh'));
    await helper.writeAsString(
      await rootBundle.loadString('tool/install_linux_update.sh'),
      flush: true,
    );
    await saveSession();
    await Process.start(
      '/bin/sh',
      [helper.path, '$pid', bundle.path, staging.path],
      mode: ProcessStartMode.detached,
      workingDirectory: staging.parent.path,
    );
  } catch (_) {
    await staging.delete(recursive: true);
    rethrow;
  }
}
