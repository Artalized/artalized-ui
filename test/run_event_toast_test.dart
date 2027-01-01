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

RunEventNotification _notification(String id, RunEventKind kind) =>
    RunEventNotification(
      id: id,
      kind: kind,
      runId: 'run-$id',
      pipelineId: 'pipeline-1',
      pipelineName: 'Demo Pipeline',
      runLabel: id,
    );

/// A thin stateful harness so the host's own dismiss callback can mutate the
/// notification list it renders from, the way a real caller (task 09) would.
class _Harness extends StatefulWidget {
  const _Harness({
    required this.initial,
    required this.onOpenRun,
    this.autoDismissAfter = const Duration(seconds: 6),
  });

  final List<RunEventNotification> initial;
  final ValueChanged<String> onOpenRun;
  final Duration autoDismissAfter;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  late List<RunEventNotification> notifications = widget.initial;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            RunEventToastHost(
              notifications: notifications,
              onOpenRun: widget.onOpenRun,
              autoDismissAfter: widget.autoDismissAfter,
              onDismissed: (id) {
                setState(() {
                  notifications =
                      notifications.where((n) => n.id != id).toList();
                });
              },
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  group('RunEventToast', () {
    testWidgets('each kind renders its own headline and icon', (tester) async {
      const cases = {
        RunEventKind.finished: ('Run finished', Icons.check_circle),
        RunEventKind.failed: ('Run failed', Icons.cancel),
        RunEventKind.waitingForYou: ('Waiting for you', Icons.front_hand),
      };

      for (final entry in cases.entries) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RunEventToast(
                notification: _notification('a', entry.key),
                onOpenRun: (_) {},
                onDismiss: (_) {},
              ),
            ),
          ),
        );

        expect(find.text(entry.value.$1), findsOneWidget);
        expect(find.byIcon(entry.value.$2), findsOneWidget);
      }
    });

    testWidgets('tapping the body invokes onOpenRun with the run id',
        (tester) async {
      String? openedRunId;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RunEventToast(
              notification: _notification('a', RunEventKind.finished),
              onOpenRun: (runId) => openedRunId = runId,
              onDismiss: (_) {},
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(RunEventToast.openKey));
      await tester.pump();

      expect(openedRunId, 'run-a');
    });

    testWidgets('the close button dismisses immediately', (tester) async {
      String? dismissedId;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RunEventToast(
              notification: _notification('a', RunEventKind.finished),
              onOpenRun: (_) {},
              onDismiss: (id) => dismissedId = id,
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(RunEventToast.dismissKey));
      await tester.pump();

      expect(dismissedId, 'a');
    });
  });

  group('RunEventToastHost', () {
    testWidgets('a toast auto-dismisses after the configured duration',
        (tester) async {
      await tester.pumpWidget(
        _Harness(
          initial: [_notification('a', RunEventKind.finished)],
          onOpenRun: (_) {},
          autoDismissAfter: const Duration(milliseconds: 200),
        ),
      );
      await tester.pump();

      expect(find.byKey(RunEventToast.toastKeyFor('run-a')), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(RunEventToast.toastKeyFor('run-a')), findsNothing);
    });

    testWidgets('more than three queued notifications renders only three',
        (tester) async {
      final notifications = List.generate(
        5,
        (i) => _notification('$i', RunEventKind.finished),
      );

      await tester.pumpWidget(
        _Harness(
          initial: notifications,
          onOpenRun: (_) {},
          autoDismissAfter: const Duration(minutes: 5),
        ),
      );
      await tester.pump();

      expect(find.byType(RunEventToast), findsNWidgets(3));
      // The newest three (2, 3, 4) are kept; the oldest two are dropped.
      expect(find.byKey(RunEventToast.toastKeyFor('run-0')), findsNothing);
      expect(find.byKey(RunEventToast.toastKeyFor('run-1')), findsNothing);
      expect(find.byKey(RunEventToast.toastKeyFor('run-4')), findsOneWidget);
    });
  });
}
