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

import 'client_release.dart';

/// Installs a newer client in place of the running one. Each platform has its
/// own.
abstract interface class ClientInstaller {
  /// The version that was installed last but did not start, so that this one
  /// was put back; null when that did not happen.
  String? get failedVersion;

  /// Whether installing [asset] can still bring that version. False on web
  /// after a reload for it that gave the old version again.
  Future<bool> canDeliver(ClientReleaseAsset asset);

  /// Installs [asset], which comes from the verified manifest, and restarts
  /// the client, or hands it to the system installer, which asks the user.
  /// Throws a [ClientInstallException] when nothing was installed.
  ///
  /// [onProgress] gets the downloaded share, from 0 to 1. Once [isCancelled]
  /// answers true, the install stops as long as nothing has been replaced.
  Future<void> install(
    ClientReleaseAsset asset, {
    void Function(double share)? onProgress,
    bool Function()? isCancelled,
  });
}

const ClientInstallException installCancelled = ClientInstallException(
  'The install was cancelled.',
);

class ClientInstallException implements Exception {
  const ClientInstallException(this.message);

  /// Shown to the user.
  final String message;

  @override
  String toString() => 'ClientInstallException: $message';
}
