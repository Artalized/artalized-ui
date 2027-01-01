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

// Guards the offline demo's REQ-PIPELINE-021 surface: the demo monitor fake
// must expose a `when`-gated node in the terminal `skipped` state (and its
// pruned descendant) so the offline demo build renders the distinct grayed-out
// "skipped" card without a live server.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('demo monitor DAG surfaces a when-gated skipped node and its pruned '
      'descendant', () async {
    final service = DemoPipelineMonitorApiService();
    final dag = await service.getDag('demo-run-12345678');

    final skipped = dag.nodes
        .where((node) => node.state == DagNodeState.skipped)
        .map((node) => node.id)
        .toSet();

    // REQ-EXTENSION-034 added a second, config-scope when-gated pair
    // (`preview_publish`/`announce_config`) to this same demo DAG, so the
    // skipped set now carries both pairs rather than only the original one.
    expect(
      skipped,
      {'publish', 'announce', 'preview_publish', 'announce_config'},
      reason: 'the falsy `when` gate skips `publish`/`preview_publish` and '
          'prunes their `announce`/`announce_config` descendants',
    );

    // The pruned descendant is reachable from the gated node, mirroring the
    // engine's skip-and-prune edge (edges are not re-routed).
    expect(
      dag.edges.any((e) => e.source == 'publish' && e.target == 'announce'),
      isTrue,
    );
    expect(
      dag.edges.any(
        (e) => e.source == 'preview_publish' && e.target == 'announce_config',
      ),
      isTrue,
    );

    service.dispose();
  });
}
