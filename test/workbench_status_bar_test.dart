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

import 'package:artalized_ui/src/config/server_config.dart';
import 'package:artalized_ui/src/connection/connection_controller.dart';
import 'package:artalized_ui/src/connection/connection_status.dart';
import 'package:artalized_ui/src/shell/workbench_activity_controller.dart';
import 'package:artalized_ui/src/shell/workbench_status_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeConnection extends ChangeNotifier implements ConnectionController {
  @override
  ConnectionStatus get status => ConnectionStatus.connected;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeActivity extends ChangeNotifier
    implements WorkbenchActivityController {
  @override
  int get activeRunCount => 3;

  @override
  int get openIncidentCount => 2;

  @override
  int get unreadThreadCount => 1;

  @override
  int get waitingForYouCount => 4;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(WidgetTester tester, {required double width}) async {
  tester.view.physicalSize = Size(width, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ConnectionController>.value(
          value: _FakeConnection(),
        ),
        ChangeNotifierProvider<ServerConfig>.value(
          value: ServerConfig(initialUrl: 'http://localhost:8080'),
        ),
        ChangeNotifierProvider<WorkbenchActivityController>.value(
          value: _FakeActivity(),
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: WorkbenchStatusBar(),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('WorkbenchStatusBar', () {
    testWidgets('renders a visible word beside each count', (tester) async {
      await _pump(tester, width: 1200);

      const expected = {
        'Runs': ('3', WorkbenchStatusBar.activeRunCountKey),
        'Incidents': ('2', WorkbenchStatusBar.openIncidentCountKey),
        'Threads': ('1', WorkbenchStatusBar.unreadThreadCountKey),
        'Needs you': ('4', WorkbenchStatusBar.waitingForYouCountKey),
      };
      for (final entry in expected.entries) {
        final word = find.byKey(WorkbenchStatusBar.labelKey(entry.key));
        expect(word, findsOneWidget);
        expect(tester.widget<Text>(word).data, entry.key);
        expect(
          tester.widget<Text>(find.byKey(entry.value.$2)).data,
          entry.value.$1,
        );
        expect(
          find.ancestor(
            of: word,
            matching: find.byWidgetPredicate(
              (widget) => widget is Tooltip && widget.message == entry.key,
            ),
          ),
          findsOneWidget,
        );
      }
    });

    testWidgets('does not overflow at 900 px width', (tester) async {
      await _pump(tester, width: 900);
      expect(tester.takeException(), isNull);
    });
  });
}
