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

/// A client version with its build number, e.g. `0.2.0+7`, in release order.
class ClientBuild implements Comparable<ClientBuild> {
  const ClientBuild(this.major, this.minor, this.patch, [this.buildNumber]);

  static final RegExp _pattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$');

  final int major;
  final int minor;
  final int patch;

  /// Null when the build does not say which one it is.
  final int? buildNumber;

  /// Parses `X.Y.Z` or `X.Y.Z+B`; null for anything else.
  static ClientBuild? tryParse(String text) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) {
      return null;
    }
    final build = match.group(4);
    return ClientBuild(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      build == null ? null : int.parse(build),
    );
  }

  /// Compares the version, then the build number. An unknown build number
  /// equals any other, so it never makes the same version look newer.
  @override
  int compareTo(ClientBuild other) {
    for (final (own, others) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (own != others) {
        return own.compareTo(others);
      }
    }
    final ownBuild = buildNumber;
    final otherBuild = other.buildNumber;
    return ownBuild == null || otherBuild == null
        ? 0
        : ownBuild.compareTo(otherBuild);
  }

  @override
  String toString() => buildNumber == null
      ? '$major.$minor.$patch'
      : '$major.$minor.$patch+$buildNumber';
}
