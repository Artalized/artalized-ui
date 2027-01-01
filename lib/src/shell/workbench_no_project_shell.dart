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
import '../connection/connection_controller.dart';
import '../connection/connection_status.dart';
import '../endpoints/endpoint_chip.dart';
import '../models/project.dart';
import '../projects/launch_project_resolver.dart';
import '../projects/project_list_controller.dart';
import '../projects/project_management_dialogs.dart';
import '../screens/settings_screen.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/connection_status_banner.dart';
import '../widgets/error_notice.dart';

/// REQ-UI-120 AC-4: the workbench's no-project state, shown when launch could
/// not resolve a project -- the server is unreachable, the project list failed
/// to load, or the list is empty.
///
/// It is shell-shaped (a rail on wide screens, an app bar on compact) rather
/// than a separate screen: it carries the server switcher, the connection
/// state, Settings and sign-out, and hands over to the workbench through
/// [onProjectAvailable] as soon as the project list holds a project -- after a
/// retry that succeeds, a reconnect, or the first project being added.
class WorkbenchNoProjectShell extends StatefulWidget {
  const WorkbenchNoProjectShell({
    super.key,
    required this.onProjectAvailable,
    this.recordedProjectId,
  });

  /// Called once with the project to open when the list holds one.
  final ValueChanged<Project> onProjectAvailable;

  /// The project that was open last time on this server. A launch that failed
  /// to load the list still returns to it once the list arrives.
  final String? recordedProjectId;

  static const rootKey = Key('workbench-no-project');
  static const retryKey = Key('workbench-no-project-retry');
  static const addProjectKey = Key('workbench-no-project-add');
  static const settingsKey = Key('workbench-no-project-settings');
  static const signOutKey = Key('workbench-no-project-sign-out');
  static const disconnectedKey = Key('workbench-no-project-disconnected');
  static const emptyKey = Key('workbench-no-project-empty');
  static const loadingKey = Key('workbench-no-project-loading');
  static const menuKey = Key('workbench-no-project-menu');

  @override
  State<WorkbenchNoProjectShell> createState() =>
      _WorkbenchNoProjectShellState();
}

class _WorkbenchNoProjectShellState extends State<WorkbenchNoProjectShell> {
  ProjectListController? _projectList;
  ConnectionController? _connection;
  bool _sawConnectionError = false;
  bool _handedOff = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final projectList = context.read<ProjectListController>();
    if (!identical(projectList, _projectList)) {
      _projectList?.removeListener(_onProjectListChanged);
      _projectList = projectList..addListener(_onProjectListChanged);
      _scheduleHandOffCheck();
    }
    final connection = context.read<ConnectionController>();
    if (!identical(connection, _connection)) {
      _connection?.removeListener(_onConnectionChanged);
      _connection = connection..addListener(_onConnectionChanged);
      _onConnectionChanged();
    }
  }

  @override
  void dispose() {
    _projectList?.removeListener(_onProjectListChanged);
    _connection?.removeListener(_onConnectionChanged);
    super.dispose();
  }

  /// REQ-BUG-011: reload the list once the server comes back after an
  /// unreachable/disconnected spell.
  void _onConnectionChanged() {
    final status = _connection?.status;
    if (status == ConnectionStatus.unreachable ||
        status == ConnectionStatus.disconnected) {
      _sawConnectionError = true;
    } else if (status == ConnectionStatus.connected && _sawConnectionError) {
      _sawConnectionError = false;
      unawaited(_projectList?.loadProjects());
    }
  }

  void _onProjectListChanged() => _scheduleHandOffCheck();

  /// Deferred to after the frame: the hand-off rebuilds the parent, which must
  /// not happen while the list's own notification is still being delivered.
  void _scheduleHandOffCheck() {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _handOffIfProjectListed(),
    );
  }

  void _handOffIfProjectListed() {
    final projectList = _projectList;
    if (!mounted || _handedOff || projectList == null) return;
    if (projectList.isLoading || projectList.error != null) return;
    final project = resolveLaunchProject(
      projectList.projects,
      recordedProjectId: widget.recordedProjectId,
    );
    if (project == null) return;
    _handedOff = true;
    widget.onProjectAvailable(project);
  }

  void _retry() => unawaited(_projectList?.loadProjects());

  void _openSettings() {
    showDialog<void>(
      context: context,
      builder: (_) => const Dialog.fullscreen(child: SettingsScreen()),
    );
  }

  void _signOut() => unawaited(context.read<AuthController>().logout());

  Future<void> _addProject() async {
    await showAddProjectDialog(context);
  }

  @override
  Widget build(BuildContext context) {
    final body = Column(
      children: [
        const ConnectionStatusBanner(),
        Expanded(
          child: _StatePanel(onRetry: _retry, onAddProject: _addProject),
        ),
      ],
    );
    if (context.widthClass == AppWidthClass.compact) {
      return Scaffold(
        key: WorkbenchNoProjectShell.rootKey,
        appBar: AppBar(
          title: const Text('Artalized'),
          actions: [
            const EndpointChip(iconOnly: true),
            PopupMenuButton<VoidCallback>(
              key: WorkbenchNoProjectShell.menuKey,
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem<VoidCallback>(
                  key: WorkbenchNoProjectShell.settingsKey,
                  value: _openSettings,
                  child: const Text('Settings'),
                ),
                PopupMenuItem<VoidCallback>(
                  key: WorkbenchNoProjectShell.signOutKey,
                  value: _signOut,
                  child: const Text('Sign out'),
                ),
              ],
            ),
          ],
        ),
        body: body,
      );
    }
    return Scaffold(
      key: WorkbenchNoProjectShell.rootKey,
      body: Row(
        children: [
          NavigationRail(
            leading: const EndpointChip(iconOnly: true),
            selectedIndex: null,
            labelType: NavigationRailLabelType.all,
            onDestinationSelected: (index) =>
                index == 0 ? _openSettings() : _signOut(),
            destinations: [
              NavigationRailDestination(
                icon: Tooltip(
                  message: AppTooltips.projects.settings,
                  child: const Icon(
                    Icons.settings_outlined,
                    key: WorkbenchNoProjectShell.settingsKey,
                  ),
                ),
                label: const Text('Settings'),
              ),
              NavigationRailDestination(
                icon: Tooltip(
                  message: AppTooltips.projects.signOut,
                  child: const Icon(
                    Icons.logout,
                    key: WorkbenchNoProjectShell.signOutKey,
                  ),
                ),
                label: const Text('Sign out'),
              ),
            ],
          ),
          const VerticalDivider(width: 1, thickness: 1),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _StatePanel extends StatelessWidget {
  const _StatePanel({required this.onRetry, required this.onAddProject});

  final VoidCallback onRetry;
  final VoidCallback onAddProject;

  @override
  Widget build(BuildContext context) {
    final projectList = context.watch<ProjectListController>();
    final status = context.watch<ConnectionController>().status;
    final isConnectionError =
        status == ConnectionStatus.unreachable ||
        status == ConnectionStatus.disconnected;

    // While the server is unreachable the panel offers Retry only: no Add
    // project, and no skeleton for a load that cannot succeed (REQ-BUG-011).
    if (isConnectionError) {
      return Center(
        key: WorkbenchNoProjectShell.disconnectedKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'The server is ${status.name}.',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: WorkbenchNoProjectShell.retryKey,
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (projectList.isLoading) {
      // Retry stays reachable while a load is pending: a server that accepts
      // the connection but never answers keeps the load pending, and the user
      // must be able to re-issue it (or switch server) rather than wait.
      return Center(
        key: WorkbenchNoProjectShell.loadingKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: AppSpacing.md),
            TextButton(
              key: WorkbenchNoProjectShell.retryKey,
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (projectList.error != null) {
      return Center(
        child: ErrorNotice(
          message: 'Could not load projects.',
          onRetry: onRetry,
          details: projectList.error,
        ),
      );
    }
    if (projectList.projects.isNotEmpty) {
      // A project is listed and the hand-off is about to open it.
      return const Center(
        key: WorkbenchNoProjectShell.loadingKey,
        child: CircularProgressIndicator(),
      );
    }
    return Center(
      key: WorkbenchNoProjectShell.emptyKey,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.folder_open, size: 40),
            const SizedBox(height: AppSpacing.md),
            Text(
              'No projects yet',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'A project points at a workspace directory on disk — '
              'add one to start running pipelines against it.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.lg),
            Tooltip(
              message: AppTooltips.projects.addProject,
              child: FilledButton(
                key: WorkbenchNoProjectShell.addProjectKey,
                onPressed: onAddProject,
                child: const Text('Add project'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
