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

import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'client_installer.dart';
import 'client_package_download.dart';
import 'client_release.dart';

/// Installs a release archive beside the running version and restarts through
/// the launcher, which goes back when the new version does not start. The
/// layout and both scripts are in `linux/launcher/`.
class LinuxUpdater implements ClientInstaller {
  /// The parameters stand in for the real client, environment and installation
  /// in tests.
  LinuxUpdater({
    http.Client? client,
    Map<String, String>? environment,
    Directory? runningBundle,
    Future<void> Function(String launcher)? restart,
  }) : _client = client ?? http.Client(),
       _environment = environment ?? Platform.environment,
       _runningBundle =
           runningBundle ?? File(Platform.resolvedExecutable).parent,
       _restart = restart ?? _startAndQuit;

  static const String _executable = 'artalized_ui';

  final http.Client _client;
  final Map<String, String> _environment;
  final Directory _runningBundle;
  final Future<void> Function(String launcher) _restart;

  @override
  String? get failedVersion => _environment['ARTALIZED_UI_FAILED_VERSION'];

  @override
  Future<bool> canDeliver(ClientReleaseAsset asset) async => true;

  @override
  Future<void> install(
    ClientReleaseAsset asset, {
    void Function(double share)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final root = _installationRoot();
    Directory? incoming;
    try {
      await root.create(recursive: true);
      incoming = await root.createTemp('incoming-');
      final archive = File('${incoming.path}/client.tar.gz');
      await downloadClientPackage(
        asset,
        archive,
        client: _client,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      final bundle = await _unpack(archive, incoming);
      if (isCancelled?.call() ?? false) {
        throw installCancelled;
      }
      await _run(
        '${_runningBundle.path}/share/artalized-ui/install-version.sh',
        [root.path, bundle.path, _runningBundle.path],
        failure: 'The new version could not be installed',
      );
    } on IOException catch (error) {
      throw ClientInstallException('The install failed: $error');
    } finally {
      await _deleteQuietly(incoming);
    }
    try {
      await _restart('${root.path}/$_executable');
    } on IOException {
      throw const ClientInstallException(
        'The new version is installed but could not be started. Close this '
        'client and start Artalized from the applications menu.',
      );
    }
  }

  /// The installation this client runs from, else the default one.
  Directory _installationRoot() {
    final versions = _runningBundle.parent;
    final home = _environment['HOME'] ?? '';
    final prefix = _environment['ARTALIZED_UI_PREFIX'] ?? '';
    final Directory root;
    if (versions.path.endsWith('/versions') &&
        Link('${versions.parent.path}/current').existsSync()) {
      root = versions.parent;
    } else if (prefix.isNotEmpty) {
      root = Directory(prefix);
    } else if (home.isNotEmpty) {
      root = Directory('$home/.local/opt/artalized-ui');
    } else {
      throw const ClientInstallException(
        'There is no home directory to install into.',
      );
    }
    return root;
  }

  Future<Directory> _unpack(File archive, Directory incoming) async {
    const failure = 'The release archive cannot be unpacked';
    // -P lists the names as they are stored; without it tar hides a leading /.
    final names = await _run('tar', ['-tzPf', archive.path], failure: failure);
    if (names.split('\n').any(_leavesDirectory)) {
      throw _reachesOutside;
    }
    final target = await Directory('${incoming.path}/unpacked').create();
    await _run('tar', [
      '-xzf',
      archive.path,
      '-C',
      target.path,
    ], failure: failure);
    await _refuseLinksOutside(target);
    final bundle = Directory('${target.path}/bundle');
    if (!await File('${bundle.path}/$_executable').exists()) {
      throw const ClientInstallException(
        'The release archive does not hold a client.',
      );
    }
    return bundle;
  }

  static const ClientInstallException _reachesOutside = ClientInstallException(
    'The release archive reaches outside its own directory, so it was refused.',
  );

  static bool _leavesDirectory(String name) =>
      name.startsWith('/') || name.split('/').contains('..');

  Future<void> _refuseLinksOutside(Directory directory) async {
    final inside = '${await directory.resolveSymbolicLinks()}/';
    await for (final entry in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entry is Link) {
        final String target;
        try {
          target = await entry.resolveSymbolicLinks();
        } on FileSystemException {
          throw _reachesOutside;
        }
        if (!target.startsWith(inside)) {
          throw _reachesOutside;
        }
      }
    }
  }

  /// Runs a command and returns what it prints.
  Future<String> _run(
    String command,
    List<String> arguments, {
    required String failure,
  }) async {
    final result = await Process.run(
      command,
      arguments,
      environment: _environment,
      includeParentEnvironment: false,
    );
    if (result.exitCode != 0) {
      throw ClientInstallException('$failure: ${'${result.stderr}'.trim()}');
    }
    return '${result.stdout}';
  }

  static Future<void> _deleteQuietly(Directory? directory) async {
    try {
      await directory?.delete(recursive: true);
    } on FileSystemException {
      // The launcher removes what is left behind after the next good start.
    }
  }

  static Future<void> _startAndQuit(String launcher) async {
    await Process.start(launcher, const [], mode: ProcessStartMode.detached);
    await ServicesBinding.instance.exitApplication(AppExitType.required);
  }
}
