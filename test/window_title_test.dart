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

import 'package:artalized_ui/src/window/window_title.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildWindowTitle', () {
    test('returns the bare brand name when no project is open', () {
      expect(buildWindowTitle(null), 'Artalized');
    });

    test('returns the bare brand name for a blank project name', () {
      expect(buildWindowTitle(''), 'Artalized');
      expect(buildWindowTitle('   '), 'Artalized');
    });

    test('appends the project name with an em dash separator', () {
      expect(buildWindowTitle('Acme Pipelines'), 'Artalized — Acme Pipelines');
    });

    test('uses the U+2014 EM DASH code point as the separator', () {
      final title = buildWindowTitle('Acme');
      final separatorIndex = title.indexOf(' ', 'Artalized'.length);
      expect(title.codeUnitAt(separatorIndex + 1), 0x2014);
    });

    test('trims surrounding whitespace from the project name', () {
      expect(buildWindowTitle('  Acme  '), 'Artalized — Acme');
    });
  });

  group('WindowTitleController', () {
    test('defaults to the bare brand title with an empty stack', () {
      final controller = WindowTitleController();
      expect(controller.title, 'Artalized');
    });

    test('reflects the most recently pushed project', () {
      final controller = WindowTitleController();
      controller.pushProject('Overview');
      expect(controller.title, 'Artalized — Overview');
      controller.pushProject('Monitor');
      expect(controller.title, 'Artalized — Monitor');
    });

    test('popping the top of the stack restores the enclosing scope', () {
      final controller = WindowTitleController();
      controller.pushProject('Overview');
      controller.pushProject('Monitor');
      controller.popProject('Monitor');
      expect(controller.title, 'Artalized — Overview');
      controller.popProject('Overview');
      expect(controller.title, 'Artalized');
    });

    test('popping a name not on the stack is a no-op', () {
      final controller = WindowTitleController();
      controller.pushProject('Overview');
      controller.popProject('SomethingElse');
      expect(controller.title, 'Artalized — Overview');
    });

    test('notifies listeners only when the title actually changes', () async {
      // The controller defers notifyListeners to a microtask (see
      // WindowTitleController._notifyListenersAfterThisFrame) so it can be
      // called safely from ProjectTitleScope's initState/dispose without
      // hitting Flutter's build-lock guard; a flushed microtask queue is
      // needed before each assertion below.
      final controller = WindowTitleController();
      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.pushProject('Overview');
      await Future<void>.value();
      expect(notifications, 1);

      // Popping a name that is not present does not change the title, so
      // no listener should fire.
      controller.popProject('NotThere');
      await Future<void>.value();
      expect(notifications, 1);

      controller.popProject('Overview');
      await Future<void>.value();
      expect(notifications, 2);
    });

    test('handles nested pushes of the same project name', () {
      final controller = WindowTitleController();
      controller.pushProject('Same');
      controller.pushProject('Same');
      expect(controller.title, 'Artalized — Same');
      controller.popProject('Same');
      expect(controller.title, 'Artalized — Same');
      controller.popProject('Same');
      expect(controller.title, 'Artalized');
    });
  });
}
