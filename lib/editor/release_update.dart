import 'dart:convert';

import 'package:http/http.dart' as http;

const appVersion = String.fromEnvironment('NEPROSTO_VERSION');
const _repository = 'delletenebre/neprosto';
final _latest = Uri.https(
  'api.github.com',
  '/repos/$_repository/releases/latest',
);
final _versionPattern = RegExp(
  r'^v?(\d+)\.(\d+)\.(\d+)(?:-[0-9A-Za-z.-]+)?(?:\+([0-9A-Za-z.-]+))?$',
);

enum UpdateTarget {
  web([]),
  macos(['macOS.pkg', 'macOS.dmg']),
  windows(['Windows-x64-Setup.exe']),
  linux(['Linux-x64.tar.gz']);

  const UpdateTarget(this.assetSuffixes);
  final List<String> assetSuffixes;
}

class UpdateAsset {
  const UpdateAsset(this.name, this.url, this.size, this.sha256);
  final String name, sha256;
  final Uri url;
  final int size;

  bool get isDiskImage => name.endsWith('.dmg');
}

class AppUpdate {
  const AppUpdate(this.version, {this.asset, this.waitingForWeb = false});
  final String version;
  final UpdateAsset? asset;
  final bool waitingForWeb;

  Uri get releasePage => Uri.parse(
    'https://github.com/$_repository/releases/tag/${Uri.encodeComponent('v$version')}',
  );
}

bool newerVersion(String candidate, String current) {
  final next = _versionPattern.firstMatch(candidate);
  final old = _versionPattern.firstMatch(current);
  if (next == null || old == null || !_isStable(candidate)) return false;
  for (var group = 1; group <= 3; group++) {
    final comparison = BigInt.parse(next[group]!)
        .compareTo(BigInt.parse(old[group]!));
    if (comparison != 0) return comparison > 0;
  }
  if (!_isStable(current)) return true;
  final nextBuild = next[4] ?? '0';
  final oldBuild = old[4] ?? '0';
  final numericNext = BigInt.tryParse(nextBuild);
  final numericOld = BigInt.tryParse(oldBuild);
  if (numericNext != null && numericOld != null) {
    return numericNext > numericOld;
  }
  return nextBuild.compareTo(oldBuild) > 0;
}

bool _isStable(String version) => !version.split('+').first.contains('-');

Future<AppUpdate?> checkForAppUpdate(
  http.Client client, {
  required String current,
  required UpdateTarget target,
  Uri? webBase,
}) async {
  if (target == UpdateTarget.web) {
    final deployedUri = webBase!
        .resolve('neprosto-release.json')
        .replace(
          queryParameters: {
            'check': DateTime.now().millisecondsSinceEpoch.toString(),
          },
        );
    final deployed = await client
        .get(deployedUri)
        .timeout(const Duration(seconds: 12));
    if (deployed.statusCode == 200) {
      if (jsonDecode(deployed.body) case {'version': final String version}
          when newerVersion(version, current)) {
        return AppUpdate(version);
      }
    } else if (deployed.statusCode != 404) {
      throw http.ClientException(
        'Update manifest: HTTP ${deployed.statusCode}',
        deployedUri,
      );
    }
  }
  final response = await client
      .get(_latest)
      .timeout(const Duration(seconds: 12));
  if (response.statusCode == 404) return null;
  if (response.statusCode != 200) {
    throw http.ClientException(
      'GitHub Releases: HTTP ${response.statusCode}',
      _latest,
    );
  }
  final release = jsonDecode(response.body);
  if (release
      case {
        'tag_name': final String tag,
        'draft': false,
        'prerelease': false,
        'assets': final List<dynamic> assets,
      }
      when tag.startsWith('v') && newerVersion(tag, current)) {
    final version = tag.substring(1);
    if (target == UpdateTarget.web) {
      return AppUpdate(version, waitingForWeb: true);
    }
    for (final suffix in target.assetSuffixes) {
      final expectedName = 'NeProSto-$version-$suffix';
      for (final asset in assets) {
        if (asset
            case {
              'name': final String name,
              'state': 'uploaded',
              'size': final int size,
              'digest': final String digest,
            }
            when name == expectedName &&
                size > 0 &&
                RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
          final url = Uri.parse(
            'https://github.com/$_repository/releases/download/'
            '${Uri.encodeComponent(tag)}/${Uri.encodeComponent(name)}',
          );
          return AppUpdate(
            version,
            asset: UpdateAsset(name, url, size, digest.substring(7)),
          );
        }
      }
    }
    return AppUpdate(version);
  }
  return null;
}
