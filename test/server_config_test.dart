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

void main() {
  group('ServerConfig', () {
    test('trims whitespace and strips a single trailing slash', () {
      final config = ServerConfig(initialUrl: '  http://localhost:8080/  ');
      expect(config.url, 'http://localhost:8080');
    });

    test('does not notify when the URL is unchanged after normalization', () {
      final config = ServerConfig(initialUrl: 'http://localhost:8080');
      var notified = 0;
      config.addListener(() => notified++);
      config.setUrl('  http://localhost:8080/  ');
      expect(notified, 0);
    });

    test('notifies listeners on a real change', () {
      final config = ServerConfig(initialUrl: 'http://localhost:8080');
      var notified = 0;
      config.addListener(() => notified++);
      config.setUrl('http://localhost:9000');
      expect(notified, 1);
      expect(config.url, 'http://localhost:9000');
    });

    test('preserves the root slash on a bare-origin URL', () {
      final config = ServerConfig(initialUrl: 'http://localhost/');
      expect(config.url, 'http://localhost');
    });
  });
}
