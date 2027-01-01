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

import '../models/dag_snapshot.dart';

// REQ-UI-098 AC-002: the single node-kind label mapping. Before this file,
// `nodeTypeLabel` (node_card_widget.dart, lowercase, 'hitl', 'fan_out') and
// `MonitorDetailSections.kindLabel` (monitor_detail_sections.dart, 'Human
// input', 'Fan-out') disagreed. Interactive agent/script nodes get their own
// distinct label instead of being silently swapped onto the `hitl` kind, as
// `DagNodeWidget._effectiveKind` does for colour/icon purposes only -- the
// label must come from `nodeKindLabel(node.kind, interactive:
// node.interactive)`.

/// Human label for a [DagNodeKind]. When [interactive] is true, `agent` and
/// `script` render as "Interactive agent" / "Interactive
/// script" instead of their plain label.
String nodeKindLabel(DagNodeKind kind, {bool interactive = false}) =>
    switch (kind) {
      DagNodeKind.start => 'Start',
      DagNodeKind.watch => 'Watch',
      DagNodeKind.agent => interactive ? 'Interactive agent' : 'Agent',
      DagNodeKind.script => interactive ? 'Interactive script' : 'Script',
      DagNodeKind.agentRouter => 'Agent router',
      DagNodeKind.hitl => 'Human input',
      DagNodeKind.fanOut => 'Fan-out',
      DagNodeKind.merge => 'Merge',
      DagNodeKind.pipeline => 'Sub-pipeline',
      DagNodeKind.review => 'Review',
    };
