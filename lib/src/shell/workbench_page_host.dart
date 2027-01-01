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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'workbench_destination.dart';
import 'workbench_page.dart';
import 'workbench_page_body_builder.dart';
import 'workbench_page_controller.dart';
import 'workbench_region_focus.dart';

/// Identifies the mounted editor of [pageId], so the element -- and with it the
/// unsaved edits -- moves between the desktop host and the phone shell when the
/// window is resized instead of being rebuilt.
@immutable
class WorkbenchEditorKey extends GlobalKey {
  const WorkbenchEditorKey(this.controller, this.pageId) : super.constructor();

  final WorkbenchPageController controller;
  final String pageId;

  @override
  bool operator ==(Object other) =>
      other is WorkbenchEditorKey &&
      identical(other.controller, controller) &&
      other.pageId == pageId;

  @override
  int get hashCode => Object.hash(identityHashCode(controller), pageId);
}

// REQ-UI-136: the main area. Shows one page: the rail destination or the run
// monitor / pipeline editor the controller names. A page is mounted while it is
// shown and closed when the user leaves it, so its live subscriptions last as
// long as it is on screen; the controller remembers what brings the user back
// to where they were (the node a run was left on) and asks before an editor
// with unsaved changes is left.
//
// The destinations shown so far stay mounted behind the page: they are few,
// and coming back to a list should find its scroll position and filters.
class WorkbenchPageHost extends StatefulWidget {
  const WorkbenchPageHost({super.key});

  @override
  State<WorkbenchPageHost> createState() => _WorkbenchPageHostState();
}

class _WorkbenchPageHostState extends State<WorkbenchPageHost> {
  // The Overview is mounted from the start: it is the landing surface and owns
  // the OS window title.
  final Set<WorkbenchDestination> _visited = {WorkbenchDestination.overview};

  @override
  Widget build(BuildContext context) {
    final pages = context.watch<WorkbenchPageController>();
    final page = pages.activePage;
    final destination = pages.activeDestination;
    if (destination != null) _visited.add(destination);
    final mounted = [
      for (final candidate in WorkbenchDestination.values)
        if (_visited.contains(candidate)) candidate,
    ];
    const bodyBuilder = WorkbenchPageBodyBuilder();
    return WorkbenchRegionScope(
      region: WorkbenchRegion.main,
      child: IndexedStack(
        index: destination == null
            ? mounted.length
            : mounted.indexOf(destination),
        children: [
          for (final candidate in mounted)
            KeyedSubtree(
              key: ValueKey('destination:${candidate.name}'),
              child: bodyBuilder.buildDestination(context, candidate),
            ),
          if (page != null)
            KeyedSubtree(
              key: page.kind == WorkbenchPageKind.pipelineEditor
                  ? WorkbenchEditorKey(pages, page.id)
                  : ValueKey(page.id),
              child: bodyBuilder.build(context, page),
            ),
        ],
      ),
    );
  }
}
