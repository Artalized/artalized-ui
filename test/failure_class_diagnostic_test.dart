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

import 'package:artalized_ui/src/models/failure_diagnostic.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_detail_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-PIPELINE-113 AC-004: the run view's failed-node diagnostic names the
// failure class beside the cause text.
void main() {
  const environmental =
      '{"node_id": "push", "node_type": "script", "declared_inputs": [], '
      '"declared_outputs": [], "granted_capabilities": [], '
      '"configuration_finding": true, '
      '"configuration_finding_detail": "a git remote is unreachable", '
      '"failure_class": "git_remote_unavailable"}';
  const codeDefect =
      '{"node_id": "deploy", "node_type": "script", "declared_inputs": [], '
      '"declared_outputs": [], "granted_capabilities": [], '
      '"configuration_finding": false, "configuration_finding_detail": null, '
      '"failure_class": "code_or_definition"}';
  const legacy =
      '{"node_id": "old", "configuration_finding": true, '
      '"configuration_finding_detail": "no route"}';

  Future<void> pumpSection(WidgetTester tester, String raw) async {
    final diagnostic = FailureDiagnostic.tryParse(raw)!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                MonitorDetailSections.buildFailureDiagnosticSection(
                  context,
                  diagnostic,
                ),
          ),
        ),
      ),
    );
  }

  test('the model reads the failure class and tolerates its absence', () {
    expect(
      FailureDiagnostic.tryParse(environmental)!.failureClass,
      'git_remote_unavailable',
    );
    expect(FailureDiagnostic.tryParse(legacy)!.failureClass, isNull);
  });

  testWidgets('an environmental failure names its class beside the cause', (
    tester,
  ) async {
    await pumpSection(tester, environmental);

    final text = tester.widget<Text>(
      find.byKey(MonitorDetailSections.failureClassKey),
    );
    expect(
      text.data,
      'Configuration finding (git_remote_unavailable): '
      'a git remote is unreachable',
    );
  });

  testWidgets('a code or definition failure shows no finding line', (
    tester,
  ) async {
    await pumpSection(tester, codeDefect);

    expect(find.byKey(MonitorDetailSections.failureClassKey), findsNothing);
  });

  testWidgets('a payload without a class renders the finding as before', (
    tester,
  ) async {
    await pumpSection(tester, legacy);

    final text = tester.widget<Text>(
      find.byKey(MonitorDetailSections.failureClassKey),
    );
    expect(text.data, 'Configuration finding: no route');
  });
}
