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

// REQ-PIPELINE-108 AC-008: the replay launch dialog -- original versus
// patched, the N default, the server's rejection and a refusal reason shown
// inline.

class _ReplayCall {
  _ReplayCall(this.nodeRunId, this.samples, this.patchPrompt, this.patchAssets);

  final String nodeRunId;
  final int? samples;
  final String? patchPrompt;
  final Map<String, String>? patchAssets;
}

class _FakeReplaySource with MonitorNodeReplaySource {
  _FakeReplaySource({this.failure});

  final Object? failure;
  final calls = <_ReplayCall>[];

  @override
  Future<NodeReplayLaunch> launchNodeReplay(
    String nodeRunId, {
    int? samples,
    String? patchPrompt,
    Map<String, String>? patchAssets,
  }) async {
    calls.add(_ReplayCall(nodeRunId, samples, patchPrompt, patchAssets));
    if (samples == 25) {
      throw PipelineMonitorApiException(
        'samples must be an integer from 1 to 20',
        code: 'invalid_input',
        field: 'samples',
      );
    }
    if (failure != null) {
      throw failure!;
    }
    return const NodeReplayLaunch(
      replayRunId: 'run-r',
      comparisonId: 'cmp-1',
      samplesPerSide: 3,
      dispatchClass: 'sampled',
    );
  }

  @override
  Future<NodeReplayComparison> getReplayComparison(String comparisonId) =>
      throw UnimplementedError();

  @override
  Future<NodeReplayComparisonList> listReplayComparisons(
    String identity, {
    String? hashA,
    String? hashB,
  }) =>
      throw UnimplementedError();
}

// Opens the dialog from a button and records what it returned.
class _Host {
  NodeReplayLaunch? result;
  bool closed = false;
}

Future<_Host> _open(
  WidgetTester tester,
  _FakeReplaySource source, {
  NodeReplayDefinitionLoader? loader,
}) async {
  final host = _Host();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              host.result = await showNodeReplayDialog(
                context,
                source: source,
                nodeRunId: 'nr-9',
                nodeIdentity: 'pack:pipe/draft',
                definitionLoader: loader,
              );
              host.closed = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return host;
}

NodeReplayDefinitionLoader _agentLoader() => () async =>
    const NodeReplayDefinition(nodeType: 'agent', prompt: 'Summarise it.');

NodeReplayDefinitionLoader _scriptLoader() => () async =>
    const NodeReplayDefinition(
      nodeType: 'script',
      assets: {'scripts/check.sh': 'echo ok', 'scripts/other.sh': 'echo other'},
    );

void main() {
  testWidgets('Original with the default N launches with no patch', (
    tester,
  ) async {
    final source = _FakeReplaySource();
    final host = await _open(tester, source, loader: _agentLoader());

    final samples = tester.widget<TextField>(
      find.byKey(NodeReplayDialog.samplesFieldKey),
    );
    expect(samples.controller!.text, '3');
    expect(find.textContaining('maximum 20'), findsOneWidget);
    expect(find.text('This node replays 3 times per side.'), findsOneWidget);

    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    final call = source.calls.single;
    expect(call.nodeRunId, 'nr-9');
    expect(call.samples, 3);
    expect(call.patchPrompt, isNull);
    expect(call.patchAssets, isNull);
    expect(host.result!.replayRunId, 'run-r');
  });

  testWidgets('Patched edits the prompt in place and sends N=5', (
    tester,
  ) async {
    final source = _FakeReplaySource();
    final host = await _open(tester, source, loader: _agentLoader());

    await tester.tap(find.byKey(NodeReplayDialog.patchedKey));
    await tester.pumpAndSettle();
    final editor = tester.widget<TextField>(
      find.byKey(NodeReplayDialog.promptEditorKey),
    );
    expect(editor.controller!.text, 'Summarise it.',
        reason: 'the editor is prefilled from the current prompt');

    await tester.enterText(
      find.byKey(NodeReplayDialog.promptEditorKey),
      'Summarise in one sentence.',
    );
    await tester.enterText(find.byKey(NodeReplayDialog.samplesFieldKey), '5');
    await tester.pump();
    expect(find.text('This node replays 5 times per side.'), findsOneWidget);
    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    final call = source.calls.single;
    expect(call.samples, 5);
    expect(call.patchPrompt, 'Summarise in one sentence.');
    expect(call.patchAssets, isNull);
    expect(host.result, isNotNull);
  });

  testWidgets('a script execution patches a picked asset and hints one sample', (
    tester,
  ) async {
    final source = _FakeReplaySource();
    await _open(tester, source, loader: _scriptLoader());

    expect(find.textContaining('replays once; output diff'), findsOneWidget);
    await tester.tap(find.byKey(NodeReplayDialog.patchedKey));
    await tester.pumpAndSettle();

    // A script node offers the asset target, not the prompt.
    expect(find.byKey(NodeReplayDialog.promptEditorKey), findsNothing);
    final editor = tester.widget<TextField>(
      find.byKey(NodeReplayDialog.assetEditorKey),
    );
    expect(editor.controller!.text, 'echo ok');

    await tester.enterText(
      find.byKey(NodeReplayDialog.assetEditorKey),
      'echo patched',
    );
    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    final call = source.calls.single;
    expect(call.patchPrompt, isNull);
    expect(call.patchAssets, {'scripts/check.sh': 'echo patched'});
  });

  testWidgets('without a loader the asset path is typed in', (tester) async {
    final source = _FakeReplaySource();
    await _open(tester, source);

    await tester.tap(find.byKey(NodeReplayDialog.patchedKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(NodeReplayDialog.targetPickerKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Script or asset').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(NodeReplayDialog.assetPathFieldKey),
      'scripts/new.sh',
    );
    await tester.enterText(
      find.byKey(NodeReplayDialog.assetEditorKey),
      'echo new',
    );
    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    expect(source.calls.single.patchAssets, {'scripts/new.sh': 'echo new'});
  });

  testWidgets('the server rejection of N=25 is shown inline, unclamped', (
    tester,
  ) async {
    final source = _FakeReplaySource();
    final host = await _open(tester, source, loader: _agentLoader());

    await tester.enterText(find.byKey(NodeReplayDialog.samplesFieldKey), '25');
    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    expect(source.calls.single.samples, 25,
        reason: 'the client never clamps; the server owns the limit');
    expect(
      find.descendant(
        of: find.byKey(NodeReplayDialog.errorKey),
        matching: find.text('samples must be an integer from 1 to 20'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(NodeReplayDialog.launchKey), findsOneWidget,
        reason: 'the dialog stays open');
    expect(host.closed, isFalse);
  });

  testWidgets('a refusal reason is shown verbatim and nothing navigates', (
    tester,
  ) async {
    const reason = 'snapshot_pruned: retention pruned the replay snapshot';
    final source = _FakeReplaySource(
      failure: PipelineMonitorApiException(reason, code: 'snapshot_pruned'),
    );
    final host = await _open(tester, source, loader: _agentLoader());

    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(NodeReplayDialog.errorKey),
        matching: find.text(reason),
      ),
      findsOneWidget,
    );
    expect(host.closed, isFalse);
    expect(host.result, isNull);
  });

  testWidgets('a non-numeric N is flagged without calling the server', (
    tester,
  ) async {
    final source = _FakeReplaySource();
    await _open(tester, source, loader: _agentLoader());

    await tester.enterText(find.byKey(NodeReplayDialog.samplesFieldKey), 'abc');
    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    expect(source.calls, isEmpty);
    expect(find.text('Samples must be a whole number.'), findsOneWidget);
  });

  testWidgets('Cancel closes without launching', (tester) async {
    final source = _FakeReplaySource();
    final host = await _open(tester, source);

    await tester.tap(find.byKey(NodeReplayDialog.cancelKey));
    await tester.pumpAndSettle();

    expect(source.calls, isEmpty);
    expect(host.closed, isTrue);
    expect(host.result, isNull);
  });
}
