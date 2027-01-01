// Copyright 2026 Dennis Logghe
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

// REQ-PLATFORM-081 AC-004: the Linux client installs a verified archive beside
// the running version and restarts into it, and a bad archive changes nothing.
// Everything happens below a scratch directory with stand-in bundles; the
// scripts are the real ones (tools/tests/test_linux_launcher.py tests them).

import 'dart:io';

import 'package:artalized_ui/src/updates/client_installer.dart';
import 'package:artalized_ui/src/updates/client_release.dart';
import 'package:artalized_ui/src/updates/client_start_report_io.dart';
import 'package:artalized_ui/src/updates/linux_updater.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

late Directory _scratch;

String get _root => '${_scratch.path}/home/.local/opt/artalized-ui';

Map<String, String> get _environment => {
  'PATH': Platform.environment['PATH']!,
  'HOME': '${_scratch.path}/home',
  'XDG_DATA_HOME': '${_scratch.path}/data',
};

/// Lays down a bundle of [version], e.g. `0.2.0+7`, whose client is a stand-in.
Directory _bundle(String path, String version) {
  final [name, build] = version.split('+');
  void write(String file, String content) => File('$path/$file')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
  write('artalized_ui', '#!/bin/sh\necho $version\n');
  write(
    'data/flutter_assets/version.json',
    '{"version":"$name","build_number":"$build"}',
  );
  write('share/icons/hicolor/256x256/apps/artalized_ui.png', 'icon');
  write(
    'share/applications/com.artalized.artalized_ui.desktop',
    '[Desktop Entry]\nExec=artalized_ui\n',
  );
  Directory('$path/share/artalized-ui').createSync();
  for (final script in ['launcher.sh', 'install-version.sh']) {
    File('linux/launcher/$script').copySync('$path/share/artalized-ui/$script');
  }
  _run('chmod', ['755', '$path/artalized_ui']);
  return Directory(path);
}

void _run(String command, List<String> arguments) {
  final result = Process.runSync(command, arguments);
  expect(result.exitCode, 0, reason: '${result.stderr}');
}

/// Packs [members], relative to [directory], as the release script does.
List<int> _archive(String directory, List<String> members) {
  final file = '${_scratch.path}/packed.tar.gz';
  _run('tar', ['-czPf', file, '-C', directory, ...members]);
  return File(file).readAsBytesSync();
}

List<int> _goodArchive() {
  _bundle('${_scratch.path}/build/bundle', '0.2.0+7');
  return _archive('${_scratch.path}/build', ['bundle']);
}

ClientReleaseAsset _asset(List<int> archive, {String? sha, int? size}) =>
    ClientReleaseAsset(
      platform: 'linux',
      name: 'artalized_ui-0.2.0+7-linux-x64.tar.gz',
      url: Uri.parse('https://artalized.com/downloads/client/linux.tar.gz'),
      sha256: sha ?? sha256.convert(archive).toString(),
      size: size ?? archive.length,
    );

late List<String> _restarts;

LinuxUpdater _updater(
  List<int> archive, {
  Directory? running,
  int status = 200,
}) => LinuxUpdater(
  client: MockClient((_) async => http.Response.bytes(archive, status)),
  environment: _environment,
  runningBundle: running ?? _bundle('${_scratch.path}/unpacked', '0.1.0+3'),
  restart: (launcher) async => _restarts.add(launcher),
);

Matcher _isRefused(String part) => throwsA(
  isA<ClientInstallException>().having((e) => e.message, 'message', contains(part)),
);

void _expectNothingInstalled() {
  final left = Directory(_root).existsSync()
      ? Directory(_root).listSync(recursive: true)
      : const [];
  expect(left, isEmpty);
  expect(Directory('${_scratch.path}/data').existsSync(), isFalse);
  expect(_restarts, isEmpty);
}

void main() {
  setUp(() {
    _scratch = Directory.systemTemp.createTempSync('linux-updater-test-');
    _restarts = [];
  });
  tearDown(() => _scratch.deleteSync(recursive: true));

  test('a good archive is installed beside the running version', () async {
    final archive = _goodArchive();
    final shares = <double>[];

    await _updater(archive).install(_asset(archive), onProgress: shares.add);

    expect(Link('$_root/current').existsSync(), isTrue);
    expect(Link('$_root/current').targetSync(), 'versions/0.2.0+7');
    expect(Link('$_root/previous').targetSync(), 'versions/0.1.0+3');
    for (final version in ['0.1.0+3', '0.2.0+7']) {
      final client = File('$_root/versions/$version/artalized_ui');
      expect(client.readAsStringSync(), contains(version));
    }
    expect(File('$_root/unproven').readAsStringSync().trim(), '0.2.0+7');
    expect(shares.last, 1);
    expect(_restarts, ['$_root/artalized_ui']);
    expect(
      Directory(_root).listSync().map((entry) => entry.path),
      isNot(contains(contains('incoming'))),
    );
  });

  test('an installed client updates the place it runs from', () async {
    final archive = _goodArchive();
    final elsewhere = '${_scratch.path}/elsewhere';
    final running = _bundle('$elsewhere/versions/0.1.0+3', '0.1.0+3');
    Link('$elsewhere/current').createSync('versions/0.1.0+3');

    await _updater(archive, running: running).install(_asset(archive));

    expect(Link('$elsewhere/current').targetSync(), 'versions/0.2.0+7');
    expect(Link('$elsewhere/previous').targetSync(), 'versions/0.1.0+3');
    expect(Directory(_root).existsSync(), isFalse);
  });

  test('a download that is not the one in the manifest is refused', () async {
    final archive = _goodArchive();
    for (final (asset, status, message) in [
      (_asset(archive, sha: 'a' * 64), 200, 'checksum'),
      (_asset(archive, size: archive.length - 1), 200, 'checksum'),
      (_asset(archive), 404, '404'),
    ]) {
      await expectLater(
        _updater(archive, status: status).install(asset),
        _isRefused(message),
      );
      _expectNothingInstalled();
    }
  });

  test('an archive that reaches outside its directory is refused', () async {
    final build = '${_scratch.path}/build';
    _bundle('$build/bundle', '0.2.0+7');
    File('${_scratch.path}/outside').writeAsStringSync('outside');
    Link('$build/linked').createSync('/etc');
    Directory('$build/other').createSync();
    _bundle('$build/other/bundle', '0.2.0+7');
    Link('$build/other/bundle/data/up').createSync('../../../..');
    for (final (directory, member) in [
      (build, '../outside'),
      (build, '${_scratch.path}/outside'),
      (build, 'linked'),
      ('$build/other', 'bundle/data/up'),
    ]) {
      final archive = _archive(directory, ['bundle', member]);

      await expectLater(
        _updater(archive).install(_asset(archive)),
        _isRefused('outside'),
        reason: member,
      );
      _expectNothingInstalled();
    }
  });

  test('an archive without a client is refused', () async {
    File('${_scratch.path}/readme').writeAsStringSync('nothing');
    for (final archive in [
      _archive(_scratch.path, ['readme']),
      'no archive'.codeUnits,
    ]) {
      await expectLater(
        _updater(archive).install(_asset(archive)),
        throwsA(isA<ClientInstallException>()),
      );
      _expectNothingInstalled();
    }
  });

  test('a cancelled install changes nothing', () async {
    final archive = _goodArchive();

    await expectLater(
      _updater(archive).install(_asset(archive), isCancelled: () => true),
      _isRefused('cancelled'),
    );
    _expectNothingInstalled();
  });

  test('a start is reported in the file the launcher names', () {
    final report = File('${_scratch.path}/started');

    reportClientStart(const {});
    expect(report.existsSync(), isFalse);
    reportClientStart({'ARTALIZED_UI_START_REPORT': report.path});
    expect(report.existsSync(), isTrue);
  });
}
