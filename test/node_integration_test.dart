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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-PIPELINE-123: the node run `integration` object parser and the
// completion-card chip it drives.

Map<String, dynamic> _integrationJson({
  String status = 'started',
  String? runId = 'run-int-0001',
  String? reason,
}) => {
  'status': status,
  'pipeline': 'reference:example-watchdog-integrate',
  'integration_run_id': runId,
  'reason': reason,
  'finding_path': '/ws/.artalized/findings/deploy.json',
};

void main() {
  group('NodeIntegration.fromJson', () {
    test('reads every field of a started integration', () {
      final integration = NodeIntegration.fromJson(_integrationJson());

      expect(integration, isNotNull);
      expect(integration!.status, NodeIntegration.started);
      expect(integration.pipeline, 'reference:example-watchdog-integrate');
      expect(integration.pipelineName, 'example-watchdog-integrate');
      expect(integration.integrationRunId, 'run-int-0001');
      expect(integration.reason, isNull);
      expect(integration.findingPath, '/ws/.artalized/findings/deploy.json');
    });

    test('is tolerant of missing optional fields', () {
      final integration = NodeIntegration.fromJson({'status': 'starting'});

      expect(integration!.status, NodeIntegration.starting);
      expect(integration.pipeline, '');
      expect(integration.integrationRunId, isNull);
      expect(integration.reason, isNull);
    });

    test('returns null for a non-map, a null and a map without a status', () {
      expect(NodeIntegration.fromJson(null), isNull);
      expect(NodeIntegration.fromJson('started'), isNull);
      expect(NodeIntegration.fromJson(<String, dynamic>{}), isNull);
    });
  });

  group('parseNodeRunOutput carries the integration', () {
    Map<String, dynamic> nodeRun(Object? integration) => {
      'output': 'repaired',
      'output_detail':
          '{"kind": "script", "stdout": "repaired", "stderr": "", '
          '"recovered_by_watchdog": true, "watchdog_confidence": 0.9}',
      'integration': integration,
    };

    test('a node run with an integration object exposes it', () {
      final output = parseNodeRunOutput(nodeRun(_integrationJson()));

      expect(output!.recoveredByWatchdog, isTrue);
      expect(output.integration!.integrationRunId, 'run-int-0001');
    });

    test('a node run with a null or absent integration exposes none', () {
      expect(parseNodeRunOutput(nodeRun(null))!.integration, isNull);
      final absent = nodeRun(null)..remove('integration');
      expect(parseNodeRunOutput(absent)!.integration, isNull);
    });
  });

  group('MonitorIntegrationLink', () {
    Future<void> pump(WidgetTester tester, NodeIntegration integration) {
      return tester.pumpWidget(
        MaterialApp(
          theme: buildThemeFromTokens(AppTokens.dark, Brightness.dark),
          home: Scaffold(body: MonitorIntegrationLink(integration: integration)),
        ),
      );
    }

    testWidgets('started is a tappable affordance with the short run id', (
      tester,
    ) async {
      await pump(tester, NodeIntegration.fromJson(_integrationJson())!);

      expect(find.text('Patch integration: run run-int-'), findsOneWidget);
      expect(find.byType(InkWell), findsOneWidget);
    });

    testWidgets('starting is not interactive', (tester) async {
      await pump(
        tester,
        NodeIntegration.fromJson(
          _integrationJson(status: 'starting', runId: null),
        )!,
      );

      expect(find.text('Patch integration starting'), findsOneWidget);
      expect(find.byType(InkWell), findsNothing);
    });

    testWidgets('not started shows the reason and is not interactive', (
      tester,
    ) async {
      await pump(
        tester,
        NodeIntegration.fromJson(
          _integrationJson(
            status: 'not_started',
            runId: null,
            reason: 'the finding is gone',
          ),
        )!,
      );

      expect(
        find.text('Patch integration not started: the finding is gone'),
        findsOneWidget,
      );
      expect(find.byType(InkWell), findsNothing);
    });
  });
}
