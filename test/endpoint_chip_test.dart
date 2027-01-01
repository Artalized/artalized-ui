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

// REQ-UI-130 AC-003: the swatch chip shows no name, so its tooltip and
// semantics label carry the name, the connection state and the warning tags.

import 'dart:convert';

import 'package:artalized_ui/src/config/public_api_version.dart';
import 'package:artalized_ui/src/connection/connection_controller.dart';
import 'package:artalized_ui/src/connection/connection_status.dart';
import 'package:artalized_ui/src/endpoints/endpoint_chip.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_controller.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_store.dart';
import 'package:artalized_ui/src/endpoints/endpoint_probe.dart';
import 'package:artalized_ui/src/endpoints/server_endpoint.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

class _FakeConnection extends ChangeNotifier implements ConnectionController {
  ConnectionStatus _status = ConnectionStatus.connected;

  @override
  ConnectionStatus get status => _status;

  void report(ConnectionStatus status) {
    _status = status;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<EndpointListController> _endpoints(
  String url, {
  int apiMajor = kClientPublicApiMajor,
}) async {
  final controller = EndpointListController(
    store: InMemoryEndpointListStore(),
    probe: EndpointProbe(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'service': 'artalized', 'public_api_major': apiMajor}),
          200,
        ),
      ),
    ),
  );
  await controller.bootstrap(
    migrationSeedUrl: url,
    seedEndpoints: [
      ServerEndpoint(id: 'ep-a', url: url, name: 'Alpha', colorValue: 0),
    ],
  );
  return controller;
}

Future<void> _pumpChip(
  WidgetTester tester,
  EndpointListController endpoints, {
  ConnectionController? connection,
  bool iconOnly = true,
}) => tester.pumpWidget(
  MultiProvider(
    providers: [
      ChangeNotifierProvider<EndpointListController>.value(value: endpoints),
      if (connection != null)
        ChangeNotifierProvider<ConnectionController>.value(value: connection),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: Center(child: EndpointChip(iconOnly: iconOnly)),
      ),
    ),
  ),
);

/// The tooltip says [description]; the semantics label says it too, without
/// the swatch initial.
void _expectDescribed(WidgetTester tester, String description) {
  expect(find.byTooltip('Server: $description'), findsOneWidget);
  expect(
    tester.getSemantics(find.byKey(EndpointChip.chipKey)).label,
    'Server $description',
  );
}

void main() {
  testWidgets('swatch form carries the name and follows the connection state', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final connection = _FakeConnection();
    await _pumpChip(
      tester,
      await _endpoints('http://localhost:8765'),
      connection: connection,
    );

    expect(find.text('Alpha'), findsNothing);
    _expectDescribed(tester, 'Alpha, Connected');

    connection.report(ConnectionStatus.unreachable);
    await tester.pump();

    _expectDescribed(tester, 'Alpha, Unreachable');
    semantics.dispose();
  });

  testWidgets('swatch form names the insecure and incompatible API warnings', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final endpoints = await _endpoints(
      'http://192.168.1.50:8765',
      apiMajor: kClientPublicApiMajor + 1,
    );
    await endpoints.probe('ep-a');
    await _pumpChip(tester, endpoints, connection: _FakeConnection());

    _expectDescribed(tester, 'Alpha, Connected, Insecure, Incompatible API');
    semantics.dispose();
  });

  testWidgets('swatch form without a connection source says the name only', (
    tester,
  ) async {
    await _pumpChip(tester, await _endpoints('http://localhost:8765'));

    expect(find.byTooltip('Server: Alpha'), findsOneWidget);
  });

  // The labelled chip is the sign-in screen's, where nothing has checked the
  // connection yet, so it states no connection state.
  testWidgets('labelled form keeps the name-only description', (tester) async {
    await _pumpChip(
      tester,
      await _endpoints('http://localhost:8765'),
      connection: _FakeConnection(),
      iconOnly: false,
    );

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byTooltip('Server: Alpha'), findsOneWidget);
  });
}
