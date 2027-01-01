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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

AppVersionInfo _info({String? buildCommit}) => AppVersionInfo(
      packageInfo: PackageInfo(
        appName: 'Artalized',
        packageName: 'com.artalized.artalizedUi',
        version: '0.1.0',
        buildNumber: '1',
      ),
      buildCommit: buildCommit,
    );

void main() {
  test('an empty or whitespace commit is reported as unknown, never blank', () {
    expect(_info(buildCommit: '').buildCommit, 'unknown');
    expect(_info(buildCommit: '   ').buildCommit, 'unknown');
  });

  test('a build without the compile-time define reports unknown', () {
    expect(_info().buildCommit, 'unknown');
  });

  test('the display label carries version, beta label, commit and API major',
      () {
    final info = _info(buildCommit: 'abc1234');
    expect(
      info.displayLabel,
      'v0.1.0 beta (abc1234) - API major $kClientPublicApiMajor',
    );
  });

  test('the beta label renders literally, never as template syntax', () {
    final label = _info(buildCommit: 'abc1234').displayLabel!;
    expect(AppVersionInfo.releaseStage, 'beta');
    for (final placeholder in [r'${', '{{', '}}', '<']) {
      expect(label, isNot(contains(placeholder)));
    }
  });

  test('the build-number suffix never leaks into the displayed version', () {
    final info = AppVersionInfo(
      packageInfo: PackageInfo(
        appName: 'Artalized',
        packageName: 'com.artalized.artalizedUi',
        version: '0.1.0+1',
        buildNumber: '1',
      ),
      buildCommit: 'abc1234',
    );
    expect(info.version, '0.1.0');
    expect(info.displayLabel, isNot(contains('+')));
  });
}
