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

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'public_api_version.dart';

/// The running build's own version and the public API major it speaks.
///
/// Loaded from platform-native package metadata (`PackageInfo.fromPlatform`)
/// -- the same version each `flutter build` invocation embeds into the
/// installable artifact for its target (`Info.plist` on macOS/iOS,
/// `AndroidManifest.xml` on Android, the generated Windows resource file,
/// `version.json` on web, the Linux bundle's packaging metadata), all
/// populated from `pubspec.yaml`'s `version:` field at build time. What this
/// reports is therefore always the version the running artifact was actually
/// built from -- never a hand-maintained duplicate that can drift from it.
///
/// The short commit the build came from is a compile-time constant
/// (`--dart-define=ARTALIZED_BUILD_COMMIT=<sha>`, passed by
/// `scripts/release-ui.py` to every `flutter build`), so an installed build
/// with no repository checkout still reports it. A build made without the
/// define reports [unknownBuildCommit] rather than an empty string.
///
/// A [ChangeNotifier] because the platform lookup is asynchronous; [version]
/// and [buildNumber] are `null` until it resolves, after which listeners are
/// notified once.
class AppVersionInfo extends ChangeNotifier {
  AppVersionInfo({PackageInfo? packageInfo, String? buildCommit})
      : buildCommit = normaliseBuildCommit(
          buildCommit ?? _compiledBuildCommit,
        ) {
    if (packageInfo != null) {
      _apply(packageInfo);
    } else {
      _load();
    }
  }

  /// The marker reported when a build carries no commit.
  static const String unknownBuildCommit = 'unknown';

  static const String _compiledBuildCommit =
      String.fromEnvironment('ARTALIZED_BUILD_COMMIT');

  /// `X.Y.Z+B` of this build. On web the package metadata comes from the host,
  /// which can be newer than the cached build that runs, so this one wins.
  static const String _compiledVersion =
      String.fromEnvironment('ARTALIZED_BUILD_VERSION');

  /// Maps an empty or whitespace-only commit to [unknownBuildCommit].
  static String normaliseBuildCommit(String? commit) {
    final trimmed = commit?.trim() ?? '';
    return trimmed.isEmpty ? unknownBuildCommit : trimmed;
  }

  /// The short commit this build came from, or `"unknown"`; never empty.
  final String buildCommit;

  String? _version;
  String? _buildNumber;

  /// The app version, e.g. `"1.0.0"`, or `null` until loaded.
  String? get version => _version;

  /// The build number, e.g. `"1"`, or `null` until loaded.
  String? get buildNumber => _buildNumber;

  /// The public add-on API major this client speaks.
  int get publicApiMajor => kClientPublicApiMajor;

  /// The release stage shown beside every version string: Artalized is a
  /// public beta (REQ-PLATFORM-066, see doc/beta.md).
  static const String releaseStage = 'beta';

  /// A single line combining version, release stage, commit, and API major
  /// for the login screen and the Settings licence/About page, e.g.
  /// `"v0.1.0 beta (abc1234) - API major 1"`, or `null` until [version] has
  /// loaded.
  String? get displayLabel {
    final version = _version;
    if (version == null) {
      return null;
    }
    // The Flutter build number (`+B`) is a platform packaging detail (e.g. the
    // Android versionCode), not part of the release version, so it is never
    // shown: the client reports the VERSION source, X.Y.Z.
    return 'v$version $releaseStage ($buildCommit) - API major $publicApiMajor';
  }

  Future<void> _load() async {
    if (_compiledVersion.isNotEmpty) {
      _setVersion(_compiledVersion);
      return;
    }
    try {
      final info = await PackageInfo.fromPlatform();
      _apply(info);
    } catch (_) {
      // No platform channel available (e.g. a widget-test host with no
      // package_info_plus platform implementation registered) -- version
      // stays null and displayLabel stays hidden rather than crashing the
      // app over what is purely an informational display.
    }
  }

  void _apply(PackageInfo info) {
    _version = info.version.split('+').first;
    _buildNumber = info.buildNumber;
    notifyListeners();
  }

  void _setVersion(String versionAndBuild) {
    final parts = versionAndBuild.split('+');
    _version = parts.first;
    _buildNumber = parts.length > 1 ? parts[1] : '';
    notifyListeners();
  }
}
