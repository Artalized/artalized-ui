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
import 'package:provider/provider.dart';

/// Builds the window/tab title for the given open project.
///
/// Returns the plain brand name when no project is open (`projectName` is
/// null or blank), and `'Artalized — <projectName>'` otherwise. The
/// separator is written as the escape `—` (em dash) rather than a
/// literal glyph so the source is unambiguous and tests can assert the
/// code point directly.
String buildWindowTitle(String? projectName) {
  final trimmed = projectName?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return 'Artalized';
  }
  return 'Artalized — $trimmed';
}

/// Tracks which project-scoped screen is currently topmost and exposes the
/// window title that corresponds to it.
///
/// Project-scoped screens push their name on [initState] and pop it on
/// [dispose] via [ProjectTitleScope]. A stack (rather than a single nullable
/// field) is required because project-scoped screens nest — e.g. Overview
/// pushes Monitor on top of it — so popping the innermost screen must
/// restore the enclosing screen's title, not fall back to the bare brand
/// name.
class WindowTitleController extends ChangeNotifier {
  final List<String> _projectNameStack = [];
  bool _disposed = false;

  /// The current window title, reflecting the innermost open project scope
  /// or the plain brand name when no project scope is active.
  String get title => buildWindowTitle(
    _projectNameStack.isEmpty ? null : _projectNameStack.last,
  );

  /// Pushes [name] as the new topmost project scope.
  void pushProject(String name) {
    final previousTitle = title;
    _projectNameStack.add(name);
    if (title != previousTitle) {
      _notifyListenersAfterThisFrame();
    }
  }

  /// Removes the last stack entry matching [name].
  ///
  /// Removing the last match (rather than always removing the top of the
  /// stack) keeps pop correct even if scopes are ever disposed out of push
  /// order.
  void popProject(String name) {
    final previousTitle = title;
    final index = _projectNameStack.lastIndexOf(name);
    if (index != -1) {
      _projectNameStack.removeAt(index);
    }
    if (title != previousTitle) {
      _notifyListenersAfterThisFrame();
    }
  }

  /// Defers [notifyListeners] to a microtask.
  ///
  /// [pushProject] and [popProject] run from [State.initState] and
  /// [State.dispose] of [ProjectTitleScope], both of which fire mid-build
  /// (mounting/unmounting a subtree while an ancestor -- the
  /// `InheritedProvider` wrapping this controller -- is still being built or
  /// torn down). Calling `notifyListeners` synchronously there hits
  /// Flutter's "setState() or markNeedsBuild() called during build" guard,
  /// because the provider element cannot be marked dirty while the
  /// framework is mid-traversal.
  ///
  /// A microtask (rather than `WidgetsBinding.instance.addPostFrameCallback`,
  /// the pattern used elsewhere in this client for post-build
  /// initialization) is used deliberately: `addPostFrameCallback` requires a
  /// live `WidgetsBinding`, which plain `test()`-style unit tests for this
  /// controller (see `test/window_title_test.dart`) never initialize --
  /// only `testWidgets` does. Dart drains the microtask queue once the
  /// current synchronous call stack unwinds back to the event loop, which
  /// for a widget rebuild happens only after the whole build phase (and its
  /// lock) completes, so this is just as safe against the build-lock guard
  /// while working in both a widget tree and a bare Dart test. [title]
  /// itself stays synchronous either way -- callers see the new value
  /// immediately; only the listener fan-out is deferred.
  ///
  /// The microtask can outlive the controller: a project-scoped screen may
  /// pop (scheduling a notify) in the same teardown pass that disposes the
  /// app-scoped controller itself -- e.g. an integration test tearing down
  /// its whole widget tree. [_disposed] guards against firing
  /// [notifyListeners] on an already-disposed [ChangeNotifier], which throws.
  void _notifyListenersAfterThisFrame() {
    scheduleMicrotask(() {
      if (!_disposed) {
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Looks up the app-scoped [WindowTitleController] from [context], or
/// returns null when none is registered.
///
/// Widget tests that pump a project-scoped screen in isolation (without the
/// full `ArtalizedApp` provider tree) have no [WindowTitleController] to
/// find. Falling back to null rather than throwing keeps those screens
/// testable standalone -- [ProjectTitleScope] treats a null controller as a
/// no-op, so the window-title mechanism simply does not activate there.
WindowTitleController? readWindowTitleController(BuildContext context) {
  try {
    return context.read<WindowTitleController>();
  } on ProviderNotFoundException {
    return null;
  }
}

/// Marks a subtree as belonging to [projectName] for the lifetime of the
/// widget, driving [controller]'s push/pop.
///
/// [controller] is nullable so a project-scoped screen can be pumped in a
/// widget test without a [WindowTitleController] in scope -- see
/// [readWindowTitleController]. A null controller makes this widget a
/// transparent pass-through.
class ProjectTitleScope extends StatefulWidget {
  const ProjectTitleScope({
    super.key,
    required this.controller,
    required this.projectName,
    required this.child,
  });

  final WindowTitleController? controller;
  final String projectName;
  final Widget child;

  @override
  State<ProjectTitleScope> createState() => _ProjectTitleScopeState();
}

class _ProjectTitleScopeState extends State<ProjectTitleScope> {
  @override
  void initState() {
    super.initState();
    widget.controller?.pushProject(widget.projectName);
  }

  @override
  void dispose() {
    widget.controller?.popProject(widget.projectName);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
