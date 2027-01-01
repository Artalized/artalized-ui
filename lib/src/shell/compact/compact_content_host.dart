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

import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

// REQ-UI-093 AC-001: hosts a destination body plus, optionally, one piece of
// "detail" content (a run monitor, a launcher) *above* that body but still
// below `CompactShell`'s `bottomNavigationBar` -- unlike the
// `Navigator.of(context).push(MaterialPageRoute(...))` calls this replaces,
// which push onto the *root* navigator and therefore cover the whole
// `Scaffold` including its nav bar.
//
// The body lives outside the nested `Navigator` entirely, as a plain widget
// in a `Stack`, so it keeps rebuilding normally whenever the shell's own
// `setState` changes which destination is selected. The nested `Navigator`
// carries only a transparent placeholder as its root route -- detail content
// is pushed as a second, opaque route on top of it. This keeps `Navigator`
// in the ancestry of hosted screens (so their own `Navigator.of(context)
// .pop()` calls, e.g. the pipeline launcher's cancel/trigger, keep resolving
// against this nested instance) without making the body part of a route that
// would otherwise need rebuilding through `onGenerateRoute`, which is only
// evaluated once per push.
class CompactContentHost extends StatefulWidget {
  const CompactContentHost({super.key, required this.bodyBuilder});

  /// Rebuilt on every `CompactContentHost` rebuild -- the destination body,
  /// owned and switched by the parent shell.
  final WidgetBuilder bodyBuilder;

  static const closeButtonKey = Key('compact-content-host-close');
  static const detailBarKey = Key('compact-content-host-detail-bar');

  @override
  State<CompactContentHost> createState() => CompactContentHostState();
}

class CompactContentHostState extends State<CompactContentHost> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  String? _detailId;
  String? _detailTitle;
  String Function(BuildContext context)? _detailLiveTitle;

  bool get hasDetail => _detailId != null;

  /// Pushes [builder] as detail content above the destination body. Calling
  /// this again for a different [id] while a detail is already open pushes a
  /// second route on top of the first, rather than replacing it -- a caller
  /// that wants to supersede its own still-open detail (e.g. REQ-UI-102
  /// AC-5's launcher-to-monitor handoff) must pop that detail's own route
  /// first (its own `Navigator.of(context).pop()`), before calling this
  /// again for the new one. [onClosed] is captured per call and always
  /// fires with that route's own pop result once it closes, independent of
  /// whether a later `openDetail` call has since superseded the bookkeeping
  /// below (callers are expected to guard against a duplicate open for the
  /// same [id] themselves, mirroring the previous `_pushedMonitorTabId`
  /// behaviour).
  ///
  /// [onClosed], when given, receives whatever value the hosted screen's own
  /// `Navigator.of(context).pop(result)` supplied (or `null` for a plain
  /// `pop()`) -- REQ-UI-093 task-05: `PipelineLauncherScreen` pops `true`
  /// only on a successful trigger, letting its caller distinguish that from
  /// a cancel without the host needing to know anything about the launcher
  /// specifically.
  ///
  /// [liveTitle], when given, replaces [title] and is asked again on every
  /// build, for a name that may load or change while the detail is open.
  void openDetail({
    required String id,
    required WidgetBuilder builder,
    required String title,
    String Function(BuildContext context)? liveTitle,
    ValueChanged<Object?>? onClosed,
  }) {
    setState(() {
      _detailId = id;
      _detailTitle = title;
      _detailLiveTitle = liveTitle;
    });
    unawaited(
      _navigatorKey.currentState!
          .push(MaterialPageRoute<Object?>(builder: builder))
          // [onClosed] is captured here (this push's own callback), not read
          // back from the `_onDetailClosed` field in `_handleDetailPopped` --
          // a caller that opens a second detail (superseding this one)
          // before this route's pop settles would otherwise overwrite that
          // field first, silently dropping this route's own close
          // notification (e.g. REQ-UI-102 AC-5: the pipeline launcher pops
          // itself, then immediately opens the run-monitor detail; without
          // this, its own "closed with launched=true" notification never
          // reached its caller).
          .then((result) => _handleDetailPopped(id, onClosed, result)),
    );
  }

  void _handleDetailPopped(
    String id,
    ValueChanged<Object?>? onClosed,
    Object? result,
  ) {
    // Bookkeeping (`_detailId`/`_detailTitle`) is only cleared when this pop
    // still belongs to the currently-displayed detail -- a later `openDetail`
    // call for a different id has already moved that state forward, and this
    // stale pop must not clobber it. The close notification below still
    // fires regardless: it reports this specific route's own outcome to its
    // own caller, independent of whether another detail has since opened.
    if (mounted && _detailId == id) {
      setState(() {
        _detailId = null;
        _detailTitle = null;
        _detailLiveTitle = null;
      });
    }
    onClosed?.call(result);
  }

  /// Closes the open detail, if any. A no-op when no detail is open.
  void closeTopDetail() {
    if (_detailId == null) {
      return;
    }
    _navigatorKey.currentState?.pop();
  }

  @override
  Widget build(BuildContext context) {
    final detailTitle = _detailLiveTitle?.call(context) ?? _detailTitle;
    return PopScope(
      canPop: detailTitle == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && detailTitle != null) {
          closeTopDetail();
        }
      },
      child: Column(
        children: [
          if (detailTitle != null)
            Material(
              key: CompactContentHost.detailBarKey,
              color: context.tokens.colors.surface,
              elevation: 1,
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: context.chromeHeight(kToolbarHeight),
                  child: Row(
                    children: [
                      IconButton(
                        key: CompactContentHost.closeButtonKey,
                        icon: const Icon(Icons.close),
                        tooltip: 'Close',
                        onPressed: closeTopDetail,
                      ),
                      Expanded(
                        child: Text(
                          detailTitle,
                          style: Theme.of(context).textTheme.titleMedium,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                // Covered by an open detail, the body leaves the semantics
                // tree too, so a screen reader reads only what is on screen.
                ExcludeSemantics(
                  excluding: hasDetail,
                  child: widget.bodyBuilder(context),
                ),
                // The nested `Navigator` stays permanently mounted (never
                // conditionally built) so its placeholder root route is
                // always there for a pushed detail route to pop back to --
                // `Navigator.pop()` on a Navigator with only one route is
                // invalid, so a hosted screen's own pop (the launcher's
                // cancel/trigger) needs that root route to exist even
                // before any detail has been opened.
                //
                // But `Overlay` (which every `Navigator` wraps its routes
                // in) hit-tests the FULL area it is given regardless of its
                // content's own size -- a placeholder route built as a bare
                // `SizedBox.shrink()` still silently absorbs every tap
                // across the whole body region underneath it in the
                // `Stack` above. Wrapping the entire `Navigator` (not just
                // its route content) in `IgnorePointer` is what actually
                // suppresses that: `IgnorePointer` stops hit-testing before
                // it ever reaches the `Overlay`'s internal machinery, so
                // taps fall through to the body while no detail is open.
                // Interactivity returns exactly when a detail is pushed.
                //
                // The same holds for accessibility: the placeholder route's
                // modal barrier carries `BlockSemantics`, which drops every
                // node painted before it -- the whole body -- from the
                // semantics tree, so a screen reader saw only the app bar and
                // the navigation bar. `IgnorePointer` does not affect
                // semantics, so the Navigator is also excluded from them
                // while no detail is open, and the body is excluded instead
                // while one is (above).
                ExcludeSemantics(
                  excluding: !hasDetail,
                  child: IgnorePointer(
                    ignoring: !hasDetail,
                    child: Navigator(
                      key: _navigatorKey,
                      onGenerateRoute: (settings) => PageRouteBuilder<void>(
                        settings: settings,
                        opaque: false,
                        pageBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
