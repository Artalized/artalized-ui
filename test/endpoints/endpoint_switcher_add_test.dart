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

// Adding a server from the switcher switches to it. A link that another app
// opened only saves it, because its address was not the user's own choice.

import 'package:artalized_ui/src/endpoints/add_endpoint_dialog.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_controller.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_store.dart';
import 'package:artalized_ui/src/endpoints/endpoint_probe.dart';
import 'package:artalized_ui/src/endpoints/endpoint_switcher_sheet.dart';
import 'package:artalized_ui/src/endpoints/server_endpoint.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const _openSwitcherKey = Key('open-switcher');
const _openLinkKey = Key('open-link');
const _saveKey = ValueKey('add-endpoint-save');

Future<EndpointListController> _pump(WidgetTester tester) async {
  final controller = EndpointListController(
    store: InMemoryEndpointListStore(),
    probe: EndpointProbe(
      client: MockClient((_) async => http.Response('', 503)),
    ),
  );
  await controller.bootstrap(
    migrationSeedUrl: 'http://localhost:8765',
    seedEndpoints: const [
      ServerEndpoint(
        id: 'local',
        url: 'http://localhost:8765',
        name: 'Local',
        colorValue: 0,
      ),
    ],
  );
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<EndpointListController>.value(value: controller),
        // The sign-in screen has no open pages to leave.
        ChangeNotifierProvider<WorkbenchPageController?>.value(value: null),
      ],
      child: _AppRemountingOnSwitch(
        child: Builder(
          builder: (context) => Column(
            children: [
              TextButton(
                key: _openSwitcherKey,
                onPressed: () => showEndpointSwitcher(context),
                child: const Text('Switcher'),
              ),
              TextButton(
                key: _openLinkKey,
                onPressed: () => showAddEndpointDialog(
                  context,
                  initialPayload:
                      'artalized://connect?url=https%3A%2F%2Fteam.example',
                ),
                child: const Text('Link'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return controller;
}

/// Rebuilds the app and replaces its screen on a switch, as the real app does.
class _AppRemountingOnSwitch extends StatelessWidget {
  const _AppRemountingOnSwitch({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final active = context.watch<EndpointListController>().active;
    return MaterialApp(
      home: Scaffold(key: ValueKey(active?.id), body: child),
    );
  }
}

Future<void> _openAddDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(_openSwitcherKey));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(endpointAddKey));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a server added in the switcher becomes the active one', (
    tester,
  ) async {
    final controller = await _pump(tester);
    await _openAddDialog(tester);
    await tester.enterText(
      find.byKey(const ValueKey('add-endpoint-url')),
      'https://team.example',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_saveKey));
    await tester.pumpAndSettle();

    expect(controller.active?.url, 'https://team.example');
  });

  testWidgets('cancelling the dialog keeps the active server', (tester) async {
    final controller = await _pump(tester);
    await _openAddDialog(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(controller.endpoints, hasLength(1));
    expect(controller.active?.id, 'local');
  });

  testWidgets('a server added from a link is saved but not switched to', (
    tester,
  ) async {
    final controller = await _pump(tester);
    await tester.tap(find.byKey(_openLinkKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_saveKey));
    await tester.pumpAndSettle();

    expect(controller.endpoints, hasLength(2));
    expect(controller.active?.id, 'local');
  });
}
