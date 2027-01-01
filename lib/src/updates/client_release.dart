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

import 'client_build.dart';

/// One downloadable package of a [ClientRelease].
class ClientReleaseAsset {
  const ClientReleaseAsset({
    required this.platform,
    required this.name,
    required this.url,
    required this.sha256,
    required this.size,
  });

  /// The platform name `scripts/release_manifest.py` writes, e.g. `linux`.
  final String platform;
  final String name;
  final Uri url;

  /// Lower-case hexadecimal.
  final String sha256;
  final int size;
}

/// The newest client release, as `latest.json` describes it.
class ClientRelease {
  const ClientRelease({
    required this.version,
    required this.build,
    required this.publicApiMajor,
    required this.assets,
  });

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  final String version;
  final ClientBuild build;
  final int publicApiMajor;
  final List<ClientReleaseAsset> assets;

  /// The package for [platform], or null when this release has none.
  ClientReleaseAsset? assetFor(String? platform) {
    final matches = assets.where((asset) => asset.platform == platform);
    return matches.isEmpty ? null : matches.first;
  }

  /// Reads a decoded manifest. Unknown fields are ignored; a missing or
  /// mistyped one throws a [FormatException].
  factory ClientRelease.fromJson(Object? json) {
    if (json case {
      'version': final String version,
      'build': final String buildText,
      'public_api_major': final int publicApiMajor,
      'assets': final List<dynamic> assets,
    }) {
      final build = ClientBuild.tryParse(buildText);
      if (build != null) {
        return ClientRelease(
          version: version,
          build: build,
          publicApiMajor: publicApiMajor,
          assets: List.unmodifiable(assets.map(_asset)),
        );
      }
    }
    throw const FormatException('not a client release manifest');
  }

  static ClientReleaseAsset _asset(Object? json) {
    if (json case {
      'platform': final String platform,
      'name': final String name,
      'url': final String urlText,
      'sha256': final String sha256,
      'size': final int size,
    }) {
      final url = Uri.tryParse(urlText);
      if (url != null && url.hasScheme && _sha256Pattern.hasMatch(sha256)) {
        return ClientReleaseAsset(
          platform: platform,
          name: name,
          url: url,
          sha256: sha256,
          size: size,
        );
      }
    }
    throw const FormatException('not a client release asset');
  }
}
