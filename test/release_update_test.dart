import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:neprosto/editor/controller.dart';
import 'package:neprosto/editor/model.dart';
import 'package:neprosto/editor/release_update.dart';
import 'package:neprosto/l10n/strings.dart';
import 'package:neprosto/main.dart';

const _digest =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

Map<String, Object> _asset(String suffix, {String digest = _digest}) => {
  'name': 'NeProSto-26.12.01+4-$suffix',
  'state': 'uploaded',
  'size': 1234,
  'digest': 'sha256:$digest',
  'browser_download_url': 'https://example.com/untrusted',
};

http.Response _github(
  List<Map<String, Object>> assets, {
  bool prerelease = false,
}) => http.Response(
  jsonEncode({
    'tag_name': 'v26.12.01+4',
    'draft': false,
    'prerelease': prerelease,
    'assets': assets,
  }),
  200,
);

void main() {
  testWidgets('The version in the status bar opens update information', (
    tester,
  ) async {
    await tester.pumpWidget(
      NeprostoApp(editor: Editor(Project('Cabinet', []))),
    );
    await tester.pumpAndSettle();
    final version = find.byTooltip(editorStrings.appUpdates);
    final parts = find.text(editorStrings.partCount(0));
    expect(
      tester.getCenter(version).dx,
      greaterThan(tester.getCenter(parts).dx),
    );
    await tester.tap(version);
    await tester.pumpAndSettle();
    expect(find.text(editorStrings.appUpdates), findsOneWidget);
    expect(find.text(editorStrings.updateDevelopmentBuild), findsOneWidget);
  });

  test('Stable upgrades compare the date and numeric build suffix', () {
    expect(newerVersion('v26.12.01+10', '26.12.01+9'), isTrue);
    expect(newerVersion('v26.12.01+2', '26.12.01+3'), isFalse);
    expect(newerVersion('v26.12.01+3', '26.12.1+3'), isFalse);
    expect(newerVersion('v27.01.01', '26.12.01+20'), isTrue);
    expect(newerVersion('v27.01.01-beta.1', '26.12.01+3'), isFalse);
    expect(newerVersion('v27.01.01', '27.01.01-beta.1'), isTrue);
  });

  test('macOS prefers the installer and can download the disk image', () async {
    final assets = [_asset('macOS.dmg'), _asset('macOS.pkg')];
    final client = MockClient((request) async {
      expect(request.url.host, 'api.github.com');
      return _github(assets);
    });
    addTearDown(client.close);
    Future<AppUpdate?> check() => checkForAppUpdate(
      client,
      current: '26.12.01+3',
      target: UpdateTarget.macos,
    );

    final installer = (await check())!.asset!;
    expect(installer.name, 'NeProSto-26.12.01+4-macOS.pkg');
    expect(installer.sha256, _digest);
    expect(installer.url.host, 'github.com');
    expect(installer.url.toString(), contains('v26.12.01%2B4/'));
    expect(installer.url.pathSegments, [
      'delletenebre',
      'neprosto',
      'releases',
      'download',
      'v26.12.01+4',
      installer.name,
    ]);
    assets.removeLast();
    expect((await check())!.asset!.isDiskImage, isTrue);
  });

  test(
    'Windows ignores the ZIP and rejects an installer without a valid digest',
    () async {
      final assets = [
        _asset('Windows-x64.zip'),
        _asset('Windows-x64-Setup.exe', digest: 'bad'),
      ];
      final client = MockClient((_) async => _github(assets));
      addTearDown(client.close);
      final update = await checkForAppUpdate(
        client,
        current: '26.12.01+3',
        target: UpdateTarget.windows,
      );
      expect(update?.version, '26.12.01+4');
      expect(update?.asset, isNull);
    },
  );

  test('Linux chooses the matching release bundle', () async {
    final client = MockClient(
      (_) async => _github([_asset('Linux-x64.tar.gz')]),
    );
    addTearDown(client.close);
    final update = await checkForAppUpdate(
      client,
      current: '26.12.01+3',
      target: UpdateTarget.linux,
    );
    expect(update?.asset?.name, 'NeProSto-26.12.01+4-Linux-x64.tar.gz');
  });

  test('Web waits for deployment before it can reload', () async {
    final base = Uri.parse('https://example.com/editor/');
    var deployed = '26.12.01+3';
    var githubRequests = 0;
    final client = MockClient((request) async {
      if (request.url.host == 'api.github.com') {
        githubRequests++;
        return _github([]);
      }
      expect(request.url.path, '/editor/neprosto-release.json');
      expect(request.url.queryParameters['check'], isNotEmpty);
      return http.Response(jsonEncode({'version': deployed}), 200);
    });
    addTearDown(client.close);
    Future<AppUpdate?> check() => checkForAppUpdate(
      client,
      current: '26.12.01+3',
      target: UpdateTarget.web,
      webBase: base,
    );
    expect((await check())?.waitingForWeb, isTrue);
    deployed = '26.12.01+4';
    final update = await check();
    expect(update?.version, deployed);
    expect(update?.waitingForWeb, isFalse);
    expect(githubRequests, 1);
  });
}
