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

// REQ-UI-118 AC-001 / AC-004: the viewer shows the script with syntax
// highlighting, offers no edit or save action, and labels a pack script as
// read-only with its source pack.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Widget _host(String scriptRef, {ScriptApiService? service}) {
  final screen = MaterialApp(
    home: ScriptViewerScreen(workspace: '/ws', scriptRef: scriptRef),
  );
  return service == null
      ? screen
      : Provider<ScriptApiService>.value(value: service, child: screen);
}

List<InlineSpan> _spans(WidgetTester tester) {
  final text = tester.widget<SelectableText>(
    find.byKey(ScriptViewerScreen.contentKey),
  );
  return (text.textSpan!.children ?? const <InlineSpan>[]).toList();
}

void main() {
  testWidgets('a shell script is shown highlighted and read-only', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host('demo/scripts/deploy.sh', service: DemoScriptApiService()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(ScriptViewerScreen.contentKey), findsOneWidget);
    expect(find.byKey(ScriptViewerScreen.pathLabelKey), findsOneWidget);
    expect(find.text('demo/scripts/deploy.sh'), findsWidgets);
    final spans = _spans(tester).whereType<TextSpan>().toList();
    final keyword = spans.firstWhere((span) => span.text == 'set');
    final plain = spans.firstWhere((span) => span.text == 'fi');
    expect(keyword.style?.color, isNotNull);
    expect(plain.style?.color, isNotNull);
    final comment = spans.firstWhere(
      (span) => (span.text ?? '').startsWith('# Deploys'),
    );
    expect(comment.style?.color, isNot(keyword.style?.color));
  });

  testWidgets('a Python script is highlighted by its extension', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host('demo/check.py', service: DemoScriptApiService()),
    );
    await tester.pumpAndSettle();

    final spans = _spans(tester).whereType<TextSpan>().toList();
    expect(
      spans.firstWhere((span) => span.text == 'import').style?.color,
      isNotNull,
    );
  });

  testWidgets('a prompt file is plain monospaced text', (tester) async {
    await tester.pumpWidget(
      _host('reference:pipelines/prompt.txt', service: DemoScriptApiService()),
    );
    await tester.pumpAndSettle();

    final spans = _spans(tester).whereType<TextSpan>().toList();
    expect(spans.every((span) => span.style == null), isTrue);
    expect(
      find.textContaining('Summarise the upstream output', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('a pack script is labelled read-only with its source pack', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        'reference:scripts/flaky-deploy.sh',
        service: DemoScriptApiService(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(ScriptViewerScreen.readOnlyBannerKey), findsOneWidget);
    expect(
      find.textContaining("Read-only. This script belongs to pack 'reference'"),
      findsOneWidget,
    );
    expect(find.text('reference:scripts/flaky-deploy.sh'), findsWidgets);
  });

  testWidgets('a workspace script is read-only too, naming no pack', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host('demo/scripts/deploy.sh', service: DemoScriptApiService()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(ScriptViewerScreen.readOnlyBannerKey), findsOneWidget);
    expect(find.textContaining('belongs to pack'), findsNothing);
  });

  testWidgets('the viewer offers no edit or save action', (tester) async {
    await tester.pumpWidget(
      _host(
        'reference:scripts/flaky-deploy.sh',
        service: DemoScriptApiService(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.widgetWithText(TextButton, 'Save'), findsNothing);
    expect(find.text('Save'), findsNothing);
    expect(find.byIcon(Icons.edit), findsNothing);
    expect(find.byIcon(Icons.save), findsNothing);
  });

  testWidgets('a missing script reports the server message and can retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        'demo/scripts/ghost.sh',
        service: DemoScriptApiService(
          missingScripts: {'demo/scripts/ghost.sh'},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(ScriptViewerScreen.errorKey), findsOneWidget);
    expect(
      find.text('Script not found: demo/scripts/ghost.sh'),
      findsOneWidget,
    );
    expect(find.byKey(ScriptViewerScreen.retryKey), findsOneWidget);
    expect(find.byKey(ScriptViewerScreen.contentKey), findsNothing);
  });

  testWidgets('a refused reference reports the refusal', (tester) async {
    await tester.pumpWidget(
      _host('../secret.sh', service: DemoScriptApiService()),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('is malformed'), findsOneWidget);
  });

  testWidgets('without a service the viewer says viewing is unavailable', (
    tester,
  ) async {
    await tester.pumpWidget(_host('demo/scripts/deploy.sh'));
    await tester.pumpAndSettle();

    expect(find.text('Script viewing is not available'), findsOneWidget);
  });
}
