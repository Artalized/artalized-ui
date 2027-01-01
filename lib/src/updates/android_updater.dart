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

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'client_installer.dart';
import 'client_package_download.dart';
import 'client_release.dart';

/// Downloads the APK to the app's private storage and hands it to the system
/// installer, which asks the user and replaces the app in place. The other end
/// of [channel] is `MainActivity.kt`.
class AndroidUpdater implements ClientInstaller {
  AndroidUpdater({http.Client? client}) : _client = client ?? http.Client();

  static const MethodChannel channel = MethodChannel(
    'artalized/client_installer',
  );

  final http.Client _client;

  /// Android keeps the running version when an install fails.
  @override
  String? get failedVersion => null;

  @override
  Future<bool> canDeliver(ClientReleaseAsset asset) async => true;

  @override
  Future<void> install(
    ClientReleaseAsset asset, {
    void Function(double share)? onProgress,
    bool Function()? isCancelled,
  }) async {
    try {
      await _requirePermission();
      final directory = await channel.invokeMethod<String>('packageDirectory');
      final apk = File('$directory/client.apk');
      await downloadClientPackage(
        asset,
        apk,
        client: _client,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      if (isCancelled?.call() ?? false) {
        await apk.delete();
        throw installCancelled;
      }
      await channel.invokeMethod<void>('openInstaller', apk.path);
    } on PlatformException catch (error) {
      throw ClientInstallException(
        'Android could not install the client: ${error.message}',
      );
    } on IOException catch (error) {
      throw ClientInstallException('The install failed: $error');
    }
  }

  /// Asked before the download, because Android can end the app when the user
  /// changes this setting.
  Future<void> _requirePermission() async {
    final canInstall = await channel.invokeMethod<bool>('canInstall') ?? false;
    if (!canInstall) {
      await channel.invokeMethod<void>('openInstallSetting');
      throw const ClientInstallException(
        'Allow Artalized to install apps in the Android setting that opened, '
        'then come back and install the client again.',
      );
    }
  }
}
