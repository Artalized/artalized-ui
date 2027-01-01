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

// REQ-PLATFORM-081 AC-004: the Android client hands a verified APK to the
// system installer, and nothing else. The Kotlin side (MainActivity.kt) is a
// stand-in here; the installer itself needs a device.

import 'dart:io';

import 'package:artalized_ui/src/updates/android_updater.dart';
import 'package:artalized_ui/src/updates/client_installer.dart';
import 'package:artalized_ui/src/updates/client_release.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final List<int> _apk = List.generate(4096, (index) => index % 251);

late Directory _updates;
late List<String> _calls;
late List<int>? _handedOver;
late bool _mayInstall;
late int _requests;

Future<Object?> _android(MethodCall call) async {
  _calls.add(call.method);
  switch (call.method) {
    case 'canInstall':
      return _mayInstall;
    case 'packageDirectory':
      return _updates.path;
    case 'openInstaller':
      _handedOver = File(call.arguments as String).readAsBytesSync();
  }
  return null;
}

ClientReleaseAsset _asset({String? sha}) => ClientReleaseAsset(
  platform: 'android',
  name: 'artalized_ui-0.2.0+7-android.apk',
  url: Uri.parse('https://artalized.com/downloads/client/android.apk'),
  sha256: sha ?? sha256.convert(_apk).toString(),
  size: _apk.length,
);

AndroidUpdater _updater() => AndroidUpdater(
  client: MockClient((_) async {
    _requests++;
    return http.Response.bytes(_apk, 200);
  }),
);

Matcher _isRefused(String part) => throwsA(
  isA<ClientInstallException>().having((e) => e.message, 'message', contains(part)),
);

void _mockAndroid(Future<Object?> Function(MethodCall call)? handler) =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AndroidUpdater.channel, handler);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _updates = Directory.systemTemp.createTempSync('android-updater-test-');
    _calls = [];
    _handedOver = null;
    _mayInstall = true;
    _requests = 0;
    _mockAndroid(_android);
  });
  tearDown(() {
    _mockAndroid(null);
    _updates.deleteSync(recursive: true);
  });

  test('the verified APK is handed to the system installer', () async {
    final shares = <double>[];

    await _updater().install(_asset(), onProgress: shares.add);

    expect(_handedOver, _apk);
    expect(shares.last, 1);
  });

  test('a changed APK is deleted before the installer opens', () async {
    await expectLater(
      _updater().install(_asset(sha: 'a' * 64)),
      _isRefused('checksum'),
    );

    expect(_calls, isNot(contains('openInstaller')));
    expect(_updates.listSync(), isEmpty);
  });

  test('without the permission the setting opens and nothing is downloaded',
      () async {
    _mayInstall = false;

    await expectLater(_updater().install(_asset()), _isRefused('Allow'));

    expect(_calls, ['canInstall', 'openInstallSetting']);
    expect(_requests, 0);
  });

  test('a cancelled install never opens the installer', () async {
    var isCancelled = false;

    // Cancelled with the last piece, when the download itself has passed.
    await expectLater(
      _updater().install(
        _asset(),
        onProgress: (_) => isCancelled = true,
        isCancelled: () => isCancelled,
      ),
      _isRefused('cancelled'),
    );

    expect(_calls, isNot(contains('openInstaller')));
    expect(_updates.listSync(), isEmpty);
  });

  test('a refusal by Android is reported', () async {
    _mockAndroid((call) async {
      if (call.method == 'openInstaller') {
        throw PlatformException(code: 'error', message: 'no installer');
      }
      return _android(call);
    });

    await expectLater(_updater().install(_asset()), _isRefused('no installer'));
  });
}
