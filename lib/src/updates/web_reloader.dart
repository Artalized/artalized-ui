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

import 'package:shared_preferences/shared_preferences.dart';

import 'client_installer.dart';
import 'client_release.dart';

/// Reloads the web client past the browser cache. There is nothing to install:
/// the host of the page decides which version the reload gives.
class WebReloader implements ClientInstaller {
  /// [refetch] gets a path below the page past the browser cache, replaces the
  /// cached copy and returns the text. It throws when the host has no answer.
  WebReloader({
    required Future<String> Function(String path) refetch,
    required void Function() reload,
  }) : _refetch = refetch,
       _reload = reload;

  static const String _versionFile = 'version.json';

  /// The files that decide which build starts. The empty path is the page.
  static const List<String> _entryFiles = [
    '',
    'flutter_bootstrap.js',
    'main.dart.js',
    'assets/AssetManifest.bin.json',
    'assets/FontManifest.json',
  ];

  /// The package of the last reload, and the version file of the host then.
  static const String _lastReloadKey = 'updates/last_web_reload';

  final Future<String> Function(String path) _refetch;
  final void Function() _reload;

  /// A page that does not start cannot go back by itself.
  @override
  String? get failedVersion => null;

  /// The plan asks this only while [asset] is newer than the running client,
  /// so an earlier reload for it gave the old version. Another try makes sense
  /// once the host serves something else.
  @override
  Future<bool> canDeliver(ClientReleaseAsset asset) async {
    final preferences = await SharedPreferences.getInstance();
    final lastReload = preferences.getStringList(_lastReloadKey);
    if (lastReload == null ||
        lastReload.length != 2 ||
        lastReload.first != asset.name) {
      return true;
    }
    try {
      return await _refetch(_versionFile) != lastReload.last;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> install(
    ClientReleaseAsset asset, {
    void Function(double share)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final String hostVersion;
    try {
      (hostVersion, _) = await (
        _refetch(_versionFile),
        _entryFiles.map(_refetch).wait,
      ).wait;
    } catch (_) {
      throw const ClientInstallException(
        'The host of this web client did not answer, so nothing was reloaded.',
      );
    }
    if (isCancelled?.call() ?? false) {
      throw installCancelled;
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(_lastReloadKey, [asset.name, hostVersion]);
    _reload();
  }
}
