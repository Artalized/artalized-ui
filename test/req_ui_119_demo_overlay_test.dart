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

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_project_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-119: the offline demo marks the same nodes, with the same values, as
// the real server does for the reference pack's overlay fixture, in both the
// run monitor and the editor.

Map<String, dynamic> _fixture() => jsonDecode(
      File('integration_test/fixtures/overlay_wire.json').readAsStringSync(),
    ) as Map<String, dynamic>;

void main() {
  test('the demo DAG marks step and override like the real wire, begin not at all', () {
    final wire = DagSnapshot.fromJson(_fixture()['runs_dag']['dag'] as Map<String, dynamic>);
    final demo = demoProjectOverlayDag('demo-run-1');

    final wireOverlays = {for (final n in wire.nodes) n.id: n.overlay};
    final demoOverlays = {for (final n in demo.nodes) n.id: n.overlay};
    expect(demoOverlays, wireOverlays);
    expect(demoOverlays['begin'], isNull);
  });

  test('the demo editor read reports the same node_overlays as the real wire', () async {
    final wire = NodeOverlay.parseByNode(_fixture()['pipeline_read_ok']['node_overlays']);

    final result = await DemoPipelineEditorApiService().readPipeline(
      '/demo',
      demoProjectOverlayPipelineConfig,
    );

    expect(result.nodeOverlays, wire);
  });

  test('another pipeline carries no marker in the demo', () async {
    final result = await DemoPipelineEditorApiService().readPipeline(
      '/demo',
      'reference:pipelines/example-context-presets.yaml',
    );

    expect(result.nodeOverlays, isEmpty);
  });
}
