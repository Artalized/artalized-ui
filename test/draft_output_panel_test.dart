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

// Widget tests for DraftOutputPanel — the reusable draft renderer used by the
// unified thread screen (REQ-UI-050 AC-007). The panel dispatches to a
// per-draft-type renderer; this verifies that dispatch in isolation. The
// host-screen integration (show on draft, hide when absent) is covered by the
// node_detail integration tests (TC-007). Previously the renderer matrix lived
// in the monitor-pane draft_panel_test; that pane no longer renders drafts
// (arch-004), so the matrix moves here as a focused widget test.

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('DraftOutputPanel renderer dispatch (AC-007)', () {
    testWidgets('variables draft renders the variables renderer',
        (tester) async {
      await tester.pumpWidget(_wrap(const DraftOutputPanel(
        draft: VariablesDraft(
          nodeRunId: 'nrn-1',
          variables: {'alpha': 'one', 'beta': 'two'},
        ),
      )));

      expect(find.byKey(DraftVariablesRenderer.contentKey), findsOneWidget);
      expect(find.byKey(DraftFileRenderer.contentKey), findsNothing);
      expect(find.byKey(DraftJsonBlobRenderer.contentKey), findsNothing);
    });

    testWidgets('file draft renders the file renderer with its path',
        (tester) async {
      await tester.pumpWidget(_wrap(const DraftOutputPanel(
        draft: FileDraft(
          nodeRunId: 'nrn-1',
          path: '/tmp/output.txt',
          content: 'file body',
        ),
      )));

      expect(find.byKey(DraftFileRenderer.contentKey), findsOneWidget);
      expect(find.byKey(DraftVariablesRenderer.contentKey), findsNothing);
      expect(find.byKey(DraftJsonBlobRenderer.contentKey), findsNothing);
      expect(find.text('/tmp/output.txt'), findsOneWidget);
    });

    testWidgets('json_blob draft renders the json renderer', (tester) async {
      await tester.pumpWidget(_wrap(DraftOutputPanel(
        draft: JsonBlobDraft(
          nodeRunId: 'nrn-1',
          data: const {'key': 'value'},
        ),
      )));

      expect(find.byKey(DraftJsonBlobRenderer.contentKey), findsOneWidget);
      expect(find.byKey(DraftFileRenderer.contentKey), findsNothing);
      expect(find.byKey(DraftVariablesRenderer.contentKey), findsNothing);
    });

    testWidgets('a null draft renders the placeholder, not a renderer',
        (tester) async {
      await tester.pumpWidget(_wrap(const DraftOutputPanel(draft: null)));

      expect(find.byKey(DraftOutputPanel.placeholderKey), findsOneWidget);
      expect(find.byKey(DraftVariablesRenderer.contentKey), findsNothing);
      expect(find.byKey(DraftFileRenderer.contentKey), findsNothing);
      expect(find.byKey(DraftJsonBlobRenderer.contentKey), findsNothing);
    });
  });
}
