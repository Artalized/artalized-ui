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

import 'dart:async';

import 'package:flutter/widgets.dart';

// One named pane within a page's registered bottom-panel content (REQ-UI-091
// AC 4): a stable id (used for the pane's tab-strip key and as the selection
// key), a label shown in the tab strip, an optional count badge (e.g.
// 'Incidents 2') and a builder for the pane body.
class WorkbenchBottomPanelPane {
  const WorkbenchBottomPanelPane({
    required this.id,
    required this.label,
    required this.builder,
    this.count,
  });

  final String id;
  final String label;
  final int? count;
  final WidgetBuilder builder;

  String get displayLabel => count == null ? label : '$label $count';
}

// One page's registered content for the shell's `WorkbenchBottomPanel`
// (REQ-UI-083 AC-003, extended by REQ-UI-091 AC 4 to an ordered set of
// panes): a title shown in the collapsed edge bar, and the ordered panes
// rendered as a tab strip when expanded.
class WorkbenchBottomPanelContent {
  const WorkbenchBottomPanelContent({
    required this.title,
    required this.panes,
    this.expandOnFirstRegistration = true,
  });

  final String title;
  final List<WorkbenchBottomPanelPane> panes;

  /// Whether the shell expands a collapsed panel when this page first
  /// registers content (REQ-UI-083 AC-003). Supplementary content that
  /// registers as its page opens -- the run monitor's run-scope panes
  /// (REQ-UI-096) -- opts out, so opening a page never pushes the panel over
  /// it; the collapsed bar still names the content.
  final bool expandOnFirstRegistration;
}

// Tracks bottom-panel content contributed by the page shown, keyed by page id
// (REQ-UI-083 AC-003). Keyed rather than a single "current content" slot: while
// one page replaces another the new one registers before the old one is
// disposed, and an unkeyed slot would lose the new content to that dispose.
//
// A page registers once it has something to contribute (typically in its
// `initState`/on becoming content-eligible) and MUST unregister on dispose.
//
// REQ-UI-091 AC 4: a page may register several panes (Run log / Incidents /
// Threads for the run monitor). The controller stays a neutral registry -- it
// knows nothing about what a pane represents -- and remembers which pane id was
// last selected per page id, also after the page closed, so coming back to a
// run restores the pane the user had open.
class WorkbenchBottomPanelController extends ChangeNotifier {
  final Map<String, WorkbenchBottomPanelContent> _contentByPageId = {};
  final Map<String, String> _selectedPaneByPageId = {};

  void register(
    String pageId, {
    required String title,
    required List<WorkbenchBottomPanelPane> panes,
    bool expandOnFirstRegistration = true,
  }) {
    _contentByPageId[pageId] = WorkbenchBottomPanelContent(
      title: title,
      panes: panes,
      expandOnFirstRegistration: expandOnFirstRegistration,
    );
    final selected = _selectedPaneByPageId[pageId];
    if (selected == null || panes.every((p) => p.id != selected)) {
      if (panes.isNotEmpty) {
        _selectedPaneByPageId[pageId] = panes.first.id;
      }
    }
    notifyListeners();
  }

  void unregister(String pageId) {
    final removed = _contentByPageId.remove(pageId) != null;
    if (!removed) return;
    // REQ-UI-093 leave-it-better-fix: `unregister` is called from a page
    // body's `dispose()` (its documented contract, above), which can itself
    // run while Flutter's `BuildOwner` is mid-`finalizeTree` -- e.g. a
    // hosted screen (the run monitor, the pipeline editor) unmounted as a
    // side effect of a route pop that completes during another widget's
    // build/unmount pass. `notifyListeners()` synchronously marking this
    // controller's `Provider` scope dirty in that window hits "setState()
    // or markNeedsBuild() called when widget tree was locked" -- a real
    // crash discovered via REQ-UI-093's nested-Navigator run monitor host,
    // which changed the monitor's pop/dispose timing enough to make an
    // already-latent ordering hazard reachable (the same crash reproduces
    // for the pipeline editor page on pre-REQ-UI-093 `master`, so this is
    // not new behavior introduced here -- only newly triggered by it).
    // Deferring the notification by one microtask keeps it outside that
    // locked window without changing observable behavior: listeners still
    // see the update before the next frame renders.
    scheduleMicrotask(_notifyListenersIfNotDisposed);
  }

  WorkbenchBottomPanelContent? contentFor(String? pageId) {
    if (pageId == null) return null;
    return _contentByPageId[pageId];
  }

  /// The currently selected pane id for [pageId], or null when that page has
  /// registered no content (yet).
  String? selectedPaneFor(String? pageId) {
    if (pageId == null || !_contentByPageId.containsKey(pageId)) return null;
    return _selectedPaneByPageId[pageId];
  }

  /// Selects [paneId] for [pageId]. A no-op when the page has no registered
  /// pane with that id, so a stale selection can never point at nothing.
  void selectPane(String pageId, String paneId) {
    final content = _contentByPageId[pageId];
    if (content == null || content.panes.every((p) => p.id != paneId)) {
      return;
    }
    if (_selectedPaneByPageId[pageId] == paneId) return;
    _selectedPaneByPageId[pageId] = paneId;
    notifyListeners();
  }

  bool _openRequested = false;

  /// REQ-UI-129 AC-002: asks the shell to show [paneId] of [pageId] -- selects
  /// the pane and leaves an open request that [consumeOpenRequest] hands to
  /// the shell, which expands a collapsed panel. Notifies even when the pane
  /// is already selected, because the panel may be collapsed. A no-op when
  /// the page has no registered pane with that id.
  void requestOpenPane(String pageId, String paneId) {
    final content = _contentByPageId[pageId];
    if (content == null || content.panes.every((p) => p.id != paneId)) {
      return;
    }
    _selectedPaneByPageId[pageId] = paneId;
    _openRequested = true;
    notifyListeners();
  }

  /// Returns whether an open request is waiting, and clears it so a single
  /// request expands the panel once.
  bool consumeOpenRequest() {
    final requested = _openRequested;
    _openRequested = false;
    return requested;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // The microtask-deferred notification in `unregister` can outlive this
  // controller (e.g. a test's teardown disposes it before the microtask
  // queue drains) -- guard rather than let `notifyListeners()` throw
  // "used after being disposed".
  void _notifyListenersIfNotDisposed() {
    if (_disposed) return;
    notifyListeners();
  }
}
