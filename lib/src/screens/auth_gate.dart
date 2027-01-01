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
import 'package:provider/provider.dart';

import '../auth/auth_controller.dart';
import '../endpoints/endpoint_list_controller.dart';
import '../models/project.dart';
import '../projects/launch_project_resolver.dart';
import '../projects/project_list_controller.dart';
import '../shell/last_active_project_preferences.dart';
import '../shell/workbench_no_project_shell.dart';
import '../shell/workbench_shell.dart';
import 'login_screen.dart';

// REQ-UI-082 AC-005: the app's only surface reached through the pre-auth
// route flow (bootstrap check -> login -> workbench). Everything this widget
// renders is, by construction, the "pre-auth login/auth-gate flow" the
// requirement exempts from the no-back-arrow rule: none of it is a route
// pushed above an already-mounted [WorkbenchShell].
//
// REQ-UI-120: launch always resolves to a project. On every authenticated
// session this widget loads the project list and opens the project recorded
// for this user in [LastActiveProjectPreferences] when it is still listed,
// else the home project, else the first listed one (see
// [resolveLaunchProject]). Only an unreachable server, a list that failed to
// load or an empty list leaves no project, and that renders
// [WorkbenchNoProjectShell] -- never a separate project-picking screen. See
// [_ResolutionState] for the three-state machine this requires: a nullable
// `Project?` field cannot distinguish "still resolving" from "resolved to
// none", and the former must never flash the no-project state.
//
// [_activeProject] is owned here because the workbench shell is scoped to
// exactly one project ([WorkbenchShell.project] is required, non-nullable) --
// something has to decide which project that is before the shell can mount.
// The no-project shell hands a project back via [_selectProject] once the
// list holds one.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  /// Upper bound on how long launch resolution waits for the project list.
  /// Past it the gate resolves to the no-project workbench -- which carries
  /// the server switcher and Retry -- rather than holding a blank frame for a
  /// server that never answers. A late result still hands over through the
  /// no-project shell's project-list listener.
  static Duration resolutionTimeout = const Duration(seconds: 30);

  @override
  State<AuthGate> createState() => _AuthGateState();
}

enum _ResolutionState { resolving, resolvedToProject, resolvedToNone }

class _AuthGateState extends State<AuthGate> {
  Project? _activeProject;

  /// The recorded project read by the current resolution, handed to the
  /// no-project shell so a later hand-off resumes it rather than the home one.
  String? _recordedProjectId;
  _ResolutionState _resolution = _ResolutionState.resolving;

  /// The user id resolution last started for, or is in progress for. Guards
  /// against a stale async resolution (started for a since-signed-out user)
  /// applying its result after a different user has since signed in.
  String? _resolvingForUserId;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    // While bootstrap() is still resolving the startup session, avoid flashing
    // LoginScreen — render a blank placeholder so the first visible screen
    // matches the eventual authenticated state. On a first launch with no
    // persisted session that resolution also includes the no-auth probe, which
    // neither throws nor outlives its own timeout, so it adds a bounded delay
    // here. The secure-storage read ahead of it is itself bounded by its own
    // timeout (see AuthController.bootstrap), so a wedged keyring platform
    // channel degrades to unauthenticated rather than holding this frame
    // forever.
    if (!auth.bootstrapped) {
      return const SizedBox.shrink();
    }
    if (!auth.isAuthenticated) {
      // A signed-out session has no active project to resume — drop it (both
      // in memory and in the persisted store) so a subsequent login starts
      // back at resolution rather than re-entering a stale project's shell.
      _resetForSignOut();
      return const LoginScreen();
    }
    _maybeStartResolution(auth.userId);
    if (_resolution == _ResolutionState.resolving) {
      // REQ-UI-120 AC-1: never flash the no-project state while resolution is
      // in flight -- this placeholder is that guarantee.
      return const SizedBox.shrink();
    }
    final activeProject = _activeProject;
    if (activeProject == null) {
      return WorkbenchNoProjectShell(
        onProjectAvailable: _selectProject,
        recordedProjectId: _recordedProjectId,
      );
    }
    // Keyed by project id so switching from a null-project rebuild always
    // mounts a fresh [WorkbenchShell] for the newly chosen project; switching
    // between two already-active projects instead goes through
    // [WorkbenchProjectSwitcher] inside an already-mounted shell (the rail's
    // project switcher), which this widget never rebuilds for.
    return WorkbenchShell(
      key: ValueKey('workbench-shell-${activeProject.id}'),
      project: activeProject,
      // REQ-UI-094 AC-3: the rail's in-place project switcher persists
      // through `_recordActiveProject` only -- never `_setActiveProject`,
      // which `setState`s and would change this widget's `ValueKey` above,
      // remounting the shell mid-switch and undoing the in-place work
      // `WorkbenchShell.switchProject` just did.
      onProjectSwitched: _recordActiveProject,
      // REQ-UI-120 AC-3: the active project was removed and none is left to
      // fall back to; drop to the no-project workbench.
      onNoProjectAvailable: _clearActiveProject,
    );
  }

  /// Starts resolution once per authenticated session for [userId]. A no-op
  /// once resolution has started (or finished) for the same user; a change
  /// of user (sign-out then a different sign-in) re-arms it.
  void _maybeStartResolution(String? userId) {
    if (_resolvingForUserId == userId) return;
    _resolvingForUserId = userId;
    _resolution = _ResolutionState.resolving;
    // Kicked off post-frame rather than inline in `build`: resolution ends
    // in a `setState`, which must not run during this same build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolve(userId));
  }

  Future<void> _resolve(String? userId) async {
    final resolved = await _resolveActiveProject(userId);
    if (!mounted) return;
    // A newer resolution (a different user) has since started -- this one's
    // result is stale and must not apply.
    if (_resolvingForUserId != userId) return;
    setState(() {
      _activeProject = resolved;
      _resolution = resolved == null
          ? _ResolutionState.resolvedToNone
          : _ResolutionState.resolvedToProject;
    });
  }

  /// Resolution algorithm (REQ-UI-120 AC-1): always loads the live project
  /// list, then opens the recorded project when it is still listed, else the
  /// home project, else the first listed one. Resolves to `null` only when the
  /// load failed or the list is empty -- the caller shows the no-project
  /// workbench.
  Future<Project?> _resolveActiveProject(String? userId) async {
    if (userId == null) return null;
    // Both controllers are read synchronously, before any `await`, so this
    // function never touches `context` again once the widget could have
    // been unmounted out from under it.
    final prefs = context.read<LastActiveProjectPreferences>();
    final scopedUserId = _scopeToEndpoint(userId);
    final projectList = context.read<ProjectListController>();
    final endpoints = context.read<EndpointListController>();
    // The pre-endpoints record (`last-active-project/<userId>`) belongs to
    // the single server the client used before saved endpoints; only the
    // endpoint seeded from it on this launch may resume it.
    final ownsLegacyRecord =
        endpoints.seededEndpoint != null &&
        endpoints.seededEndpoint?.id == endpoints.active?.id;
    var savedId = await prefs.load(scopedUserId);
    if (savedId == null && ownsLegacyRecord) {
      savedId = await prefs.load(userId);
    }
    if (_resolvingForUserId == userId) _recordedProjectId = savedId;
    // The live list must be loaded, not merely sampled -- reading it before
    // its fetch completes returns an empty list, which would be misread as
    // "the project no longer exists" (AC-2's other case) rather than "not
    // loaded yet".
    try {
      await projectList.loadProjects().timeout(AuthGate.resolutionTimeout);
    } on TimeoutException {
      return null;
    }
    if (projectList.error != null) return null;
    return resolveLaunchProject(
      projectList.projects,
      recordedProjectId: savedId,
    );
  }

  void _resetForSignOut() {
    if (_activeProject == null &&
        _resolution == _ResolutionState.resolving &&
        _resolvingForUserId == null) {
      return;
    }
    // `AuthController.logout()`/a failed bootstrap already nulled `userId` by
    // the time this build runs, so the id to clear is the one resolution was
    // last running for, captured before that transition.
    final previousUserId = _resolvingForUserId;
    // Mutating state during build is safe here: the rebuild is already
    // driven by this same `auth` change, and no `setState` is needed since a
    // later build already follows from it.
    _activeProject = null;
    _recordedProjectId = null;
    _resolution = _ResolutionState.resolving;
    _resolvingForUserId = null;
    if (previousUserId != null) {
      unawaited(
        context.read<LastActiveProjectPreferences>().clear(
          _scopeToEndpoint(previousUserId),
        ),
      );
    }
  }

  /// The no-project-shell path: sets the in-memory active project (mounting
  /// a fresh `WorkbenchShell` for it) and persists it. Never used for the
  /// in-place switch -- see [_recordActiveProject].
  Future<void> _setActiveProject(Project project) async {
    setState(() => _activeProject = project);
    await _recordActiveProject(project);
  }

  /// The rail-switch path (REQ-UI-094 AC-3, task-07): persists only, with
  /// no `setState`, so it never changes this widget's `ValueKey` and never
  /// remounts the already-switched `WorkbenchShell`.
  Future<void> _recordActiveProject(Project project) async {
    final userId = context.read<AuthController>().userId;
    if (userId != null) {
      await context.read<LastActiveProjectPreferences>().save(
        _scopeToEndpoint(userId),
        project.id,
      );
    }
  }

  /// REQ-UI-108: the remembered project is per endpoint and user, so a
  /// project id from one server is never resumed on another. Yields the
  /// stored key `last-active-project/<endpointId>/<userId>`.
  String _scopeToEndpoint(String userId) {
    final endpointId = context.read<EndpointListController>().active?.id;
    return endpointId == null ? userId : '$endpointId/$userId';
  }

  /// Leaves the workbench for the no-project state; nothing is persisted, so
  /// the next launch resolves afresh.
  void _clearActiveProject() {
    setState(() {
      _activeProject = null;
      _recordedProjectId = null;
      _resolution = _ResolutionState.resolvedToNone;
    });
  }

  void _selectProject(Project project) {
    unawaited(_setActiveProject(project));
  }
}
