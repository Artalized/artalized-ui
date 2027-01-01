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
import '../models/dag_view.dart';
import 'copy_format.dart';
import 'status_labels.dart';

// REQ-UI-131: the words for groups and folded skipped nodes, shared by the
// drawn text and the screen reader labels.

/// The kind label of a group, beside the node kind labels.
const groupKindLabel = 'Group';

/// Shown in an open group whose nodes are all part of a marker outside it.
const foldedOutsideLabel = 'Its skipped nodes are folded outside this group.';

/// The number of nodes per status, e.g. `2 succeeded, 1 failed`.
String stateCountsLabel(Map<DagNodeState, int> counts) => [
  for (final state in DagNodeState.values)
    if (counts[state] case final count?)
      '$count ${nodeStateLabel(state).toLowerCase()}',
].join(', ');

/// What a marker stands for, e.g. `3 nodes skipped`.
String skippedMarkerLabel(int count) => '${countLabel(count, 'node')} skipped';

/// The name of a drawn item where an edge refers to it.
String dagViewItemLabel(DagViewItem item) => switch (item) {
  DagViewNode(:final node) => node.label,
  DagViewGroup(:final name) => name,
  DagViewSkippedMarker(:final count) => skippedMarkerLabel(count),
};
