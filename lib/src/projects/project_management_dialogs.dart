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

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/add_project_result.dart';
import '../models/project.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import 'project_api_service.dart';
import 'project_list_controller.dart';

/// Callback type for picking a directory path. Returns `null` when cancelled.
typedef DirectoryPicker = Future<String?> Function();

/// Keys of the add / rename / remove project dialogs and the snackbars they
/// raise. The string values are stable: the MCP drive harnesses and existing
/// finders locate these widgets by value.
class ProjectManagementKeys {
  const ProjectManagementKeys._();

  static const projectNameFieldKey = Key('project-name-field');
  static const workspacePathFieldKey = Key('workspace-path-field');
  static const browsePathButtonKey = Key('browse-path-button');
  static const createProjectConfirmKey = Key('create-project-confirm');
  static const renameProjectNameFieldKey = Key('rename-project-name-field');
  static const renameProjectConfirmKey = Key('rename-project-confirm');
  static const removeProjectConfirmKey = Key('remove-project-confirm');
  static const removeProjectDialogKey = Key('remove-project-dialog');
  static const removeProjectErrorKey = Key('remove-project-error');
  static const removeProjectSnackBarKey = Key('remove-project-snackbar');
  static const pipelineErrorsSnackBarKey = Key('pipeline-errors-snackbar');
  static const registrationWarningsSnackBarKey = Key(
    'registration-warnings-snackbar',
  );
  static const untrackedOptionKey = Key('untracked-option');
  static const configRootToggleKey = Key('add-project-config-root-toggle');
  static const configRootFieldKey = Key('add-project-config-root-field');
  static const repairConfigDialogKey = Key('repair-config-dialog');
  static const repairConfigAcceptKey = Key('repair-config-accept');
  static const repairConfigDeclineKey = Key('repair-config-decline');
}

/// Whether the signed-in user may rename or remove [project].
///
/// REQ-UI-075 AC-004: the rename action is offered only to the project's
/// owner, which `Project.canModify` says. `Project.ownerId` only names the
/// account that registered the project, and the same person has another one
/// with Google than without. It decides for a server that does not send
/// `can_modify`; a null ownerId then hides the action. Server enforcement (`_require_owner`) remains authoritative
/// regardless of what this check renders.
///
/// REQ-SERVER-040: the home project is refused rename and remove server-side
/// (`home_project_immutable`), so the actions are not offered for it either.
bool canModifyProject(Project project, String? currentUserId) {
  final isOwner =
      project.canModify ??
      (project.ownerId != null && project.ownerId == currentUserId);
  return isOwner && !project.home;
}

/// Operator-facing warning naming every pipeline an install failed to register.
String _pipelineErrorsWarning(List<PackPipelineError> errors) {
  final subject = errors.length == 1 ? 'pipeline' : 'pipelines';
  final details = errors.map((error) => error.description).join('; ');
  return '${errors.length} $subject could not be registered — $details';
}

/// Opens the add-project dialog. Resolves to the successful
/// [AddProjectResult] so the caller can switch to the new project, or `null`
/// when the dialog was cancelled or the add failed.
Future<AddProjectResult?> showAddProjectDialog(
  BuildContext context, {
  DirectoryPicker? directoryPicker,
}) {
  final controller = context.read<ProjectListController>();
  return showDialog<AddProjectResult>(
    context: context,
    builder: (dialogContext) => _CreateProjectDialog(
      controller: controller,
      directoryPicker: directoryPicker,
    ),
  );
}

/// Opens the rename dialog for [project].
Future<void> showRenameProjectDialog(BuildContext context, Project project) {
  final controller = context.read<ProjectListController>();
  return showDialog<void>(
    context: context,
    builder: (dialogContext) =>
        _RenameProjectDialog(controller: controller, project: project),
  );
}

/// Opens the remove confirmation for [project]. On success it states what the
/// removal cleared (AC-002) and resolves to the result; `null` on cancel.
Future<RemoveProjectResult?> showRemoveProjectDialog(
  BuildContext context,
  Project project,
) async {
  final controller = context.read<ProjectListController>();
  final messenger = ScaffoldMessenger.of(context);
  final result = await showDialog<RemoveProjectResult>(
    context: context,
    builder: (dialogContext) =>
        _RemoveProjectDialog(controller: controller, project: project),
  );
  if (result != null) {
    messenger.showSnackBar(
      SnackBar(
        key: ProjectManagementKeys.removeProjectSnackBarKey,
        content: Text(result.summary),
      ),
    );
  }
  return result;
}

class _CreateProjectDialog extends StatefulWidget {
  const _CreateProjectDialog({required this.controller, this.directoryPicker});

  final ProjectListController controller;
  final DirectoryPicker? directoryPicker;

  @override
  State<_CreateProjectDialog> createState() => _CreateProjectDialogState();
}

class _CreateProjectDialogState extends State<_CreateProjectDialog> {
  final _nameController = TextEditingController();
  final _pathController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _submitting = false;
  bool _keepUntracked = false;
  bool _externalConfigRoot = false;
  final _configRootController = TextEditingController();
  String? _configRootError;
  String? _submitError;

  @override
  void dispose() {
    _nameController.dispose();
    _pathController.dispose();
    _configRootController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add project'),
      scrollable: true,
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: ProjectManagementKeys.projectNameFieldKey,
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'Project name'),
              autofocus: true,
              validator: (value) =>
                  (value == null || value.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    key: ProjectManagementKeys.workspacePathFieldKey,
                    controller: _pathController,
                    decoration: const InputDecoration(
                      labelText: 'Workspace path',
                      hintText: '/absolute/path/to/project',
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Required';
                      }
                      if (!value.trim().startsWith('/')) {
                        return 'Must be an absolute path';
                      }
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: IconButton(
                    key: ProjectManagementKeys.browsePathButtonKey,
                    icon: const Icon(Icons.folder_open),
                    tooltip: AppTooltips.projects.browseWorkspacePath,
                    onPressed: _browsePath,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Tooltip(
              message: AppTooltips.projects.untrackedOption,
              child: CheckboxListTile(
                key: ProjectManagementKeys.untrackedOptionKey,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _keepUntracked,
                onChanged: (_submitting || _externalConfigRoot)
                    ? null
                    : (value) =>
                          setState(() => _keepUntracked = value ?? false),
                title: const Text('Keep .artalized out of version control'),
                subtitle: const Text(
                  "Adds .artalized/ to this repository's local git exclude file. "
                  'No .gitignore or git config is changed. Set once at creation.',
                ),
              ),
            ),
            Tooltip(
              message: AppTooltips.projects.externalConfigRoot,
              child: CheckboxListTile(
                key: ProjectManagementKeys.configRootToggleKey,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _externalConfigRoot,
                onChanged: _submitting
                    ? null
                    : (value) => setState(() {
                        _externalConfigRoot = value ?? false;
                        _configRootError = null;
                      }),
                title: const Text('Store configuration outside the repository'),
                subtitle: const Text(
                  'Keeps the project configuration in a directory you choose, '
                  'so no .artalized/ folder is created in the repository. '
                  'Set once at creation.',
                ),
              ),
            ),
            if (_externalConfigRoot)
              TextFormField(
                key: ProjectManagementKeys.configRootFieldKey,
                controller: _configRootController,
                decoration: InputDecoration(
                  labelText: 'Configuration directory',
                  hintText: '/absolute/path/to/config',
                  errorText: _configRootError,
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return 'Required';
                  if (!value.trim().startsWith('/') &&
                      !value.trim().startsWith('~')) {
                    return 'Must be an absolute path';
                  }
                  return null;
                },
              ),
            if (_submitError != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _submitError!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: AppTypeScale.label.fontSize,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        Tooltip(
          message: AppTooltips.projects.cancelCreateProject,
          child: TextButton(
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        Tooltip(
          message: AppTooltips.projects.createProject,
          child: FilledButton(
            key: ProjectManagementKeys.createProjectConfirmKey,
            onPressed: _submitting ? null : _submit,
            child: _submitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Create'),
          ),
        ),
      ],
    );
  }

  Future<void> _browsePath() async {
    final picker = widget.directoryPicker;
    final String? path;
    if (picker != null) {
      path = await picker();
    } else {
      path = await FilePicker.getDirectoryPath(
        dialogTitle: 'Select workspace directory',
      );
    }
    if (path != null && mounted) {
      _pathController.text = path;
    }
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _submitting = true;
      _submitError = null;
      _configRootError = null;
    });

    // Captured before the await: the warning is shown after this dialog is
    // popped, so its own context is gone by then. The messenger lives above the
    // dialog route and survives the pop.
    final messenger = ScaffoldMessenger.of(context);
    final name = _nameController.text.trim();
    final path = _pathController.text.trim();
    try {
      final result = await widget.controller.addProject(
        name,
        path,
        ignoreMode: _externalConfigRoot
            ? 'external'
            : (_keepUntracked ? 'local-exclude' : 'tracked'),
        configRoot: _externalConfigRoot
            ? _configRootController.text.trim()
            : null,
      );
      if (mounted) Navigator.of(context).pop(result);
      // The project was created, so this is a warning rather than a failure:
      // one of its declared packs shipped a pipeline that did not register, and
      // the operator would otherwise just find it missing from the list.
      final pipelineErrors = result?.pipelineErrors ?? const [];
      final warnings = result?.warnings ?? const <String>[];
      if (pipelineErrors.isNotEmpty || warnings.isNotEmpty) {
        // One SnackBar carries both so neither hides the other.
        final messages = [
          if (pipelineErrors.isNotEmpty) _pipelineErrorsWarning(pipelineErrors),
          ...warnings,
        ];
        messenger.showSnackBar(
          SnackBar(
            key: warnings.isNotEmpty
                ? ProjectManagementKeys.registrationWarningsSnackBarKey
                : ProjectManagementKeys.pipelineErrorsSnackBarKey,
            content: Text(messages.join('\n')),
          ),
        );
      }
    } on ProjectApiException catch (e) {
      // AC-001: a corrupt/outdated workspace gets a repair offer instead of a
      // dead-end validation error. Every other `addProject` failure keeps the
      // existing inline-error behavior.
      if (e.isRepairableConfig && mounted) {
        // Stop the button's spinner before showing the repair prompt on top
        // of this dialog — otherwise its indeterminate animation keeps
        // scheduling frames indefinitely underneath the modal.
        setState(() => _submitting = false);
        await _offerRepair(e, name: name, path: path);
        return;
      }
      if (mounted) {
        final isConfigRootError = e.field == 'config_root';
        setState(() {
          _submitting = false;
          _configRootError = isConfigRootError ? e.message : null;
          _submitError = isConfigRootError ? null : e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _submitError = e.toString();
        });
      }
    }
  }

  /// Presents the repair prompt for an `invalid_config` failure (AC-001) and
  /// carries out the accepted or declined outcome.
  ///
  /// Accepting sends `repair_project_config` for the same workspace path,
  /// then automatically retries the original `add_project` with the same
  /// name/path the user already entered (AC-002) — this dialog stays open
  /// underneath so the retry can reuse `_submit`'s own error handling. A
  /// repair failure is surfaced rather than silently retried against a still
  /// -invalid workspace (AC-005). Declining sends neither request and leaves
  /// the create-project form as-is (AC-003).
  Future<void> _offerRepair(
    ProjectApiException error, {
    required String name,
    required String path,
  }) async {
    final workspacePath = error.workspacePath ?? path;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: ProjectManagementKeys.repairConfigDialogKey,
        title: const Text('Repair workspace configuration?'),
        content: Text(
          '${error.details ?? error.message}\n\n'
          'Artalized can repair this workspace and continue adding it.',
        ),
        actions: [
          TextButton(
            key: ProjectManagementKeys.repairConfigDeclineKey,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: ProjectManagementKeys.repairConfigAcceptKey,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Repair'),
          ),
        ],
      ),
    );

    if (accepted != true) {
      setState(() {
        _submitting = false;
        _submitError = error.message;
      });
      return;
    }

    try {
      await widget.controller.repairProjectConfig(workspacePath);
    } on ProjectApiException catch (repairFailure) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitError = repairFailure.message;
      });
      return;
    }

    if (!mounted) return;
    await _submit();
  }
}

/// Renames [project]. A name collision comes back from
/// [ProjectListController.renameProject] as a [ProjectApiException] with
/// `field == 'name'`, rendered inline under the text field (AC-003) rather
/// than as a generic dialog-level error — matching the requirement's "not a
/// generic failure" wording exactly, unlike [_CreateProjectDialog]'s
/// controller-swallowed `addProject` path.
class _RenameProjectDialog extends StatefulWidget {
  const _RenameProjectDialog({required this.controller, required this.project});

  final ProjectListController controller;
  final Project project;

  @override
  State<_RenameProjectDialog> createState() => _RenameProjectDialogState();
}

class _RenameProjectDialogState extends State<_RenameProjectDialog> {
  late final _nameController = TextEditingController(text: widget.project.name);
  final _formKey = GlobalKey<FormState>();
  bool _submitting = false;
  String? _fieldError;
  String? _generalError;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename project'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: ProjectManagementKeys.renameProjectNameFieldKey,
              controller: _nameController,
              decoration: InputDecoration(
                labelText: 'Project name',
                errorText: _fieldError,
              ),
              autofocus: true,
              validator: (value) =>
                  (value == null || value.trim().isEmpty) ? 'Required' : null,
            ),
            if (_generalError != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _generalError!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: AppTypeScale.label.fontSize,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        Tooltip(
          message: AppTooltips.projects.cancelRenameProject,
          child: TextButton(
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        Tooltip(
          message: AppTooltips.projects.confirmRenameProject,
          child: FilledButton(
            key: ProjectManagementKeys.renameProjectConfirmKey,
            onPressed: _submitting ? null : _submit,
            child: _submitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Rename'),
          ),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final newName = _nameController.text.trim();
    if (newName == widget.project.name) {
      Navigator.of(context).pop();
      return;
    }

    setState(() {
      _submitting = true;
      _fieldError = null;
      _generalError = null;
    });

    try {
      await widget.controller.renameProject(widget.project.id, newName);
      if (mounted) Navigator.of(context).pop();
    } on ProjectApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        if (e.field == 'name') {
          _fieldError = e.message;
        } else {
          _generalError = e.message;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _generalError = e.toString();
        });
      }
    }
  }
}

/// Confirms deregistering [project] before it is removed (AC-001).
///
/// The confirmation names the project explicitly and states that the workspace
/// directory and its files on disk are left alone (AC-003), so the action
/// cannot be mistaken for a delete. A refusal — the server blocking a project
/// whose runs are still in flight (AC-004) — is rendered inside the dialog and
/// leaves the entry in the list, rather than closing on a failure.
class _RemoveProjectDialog extends StatefulWidget {
  const _RemoveProjectDialog({required this.controller, required this.project});

  final ProjectListController controller;
  final Project project;

  @override
  State<_RemoveProjectDialog> createState() => _RemoveProjectDialogState();
}

class _RemoveProjectDialogState extends State<_RemoveProjectDialog> {
  bool _submitting = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: ProjectManagementKeys.removeProjectDialogKey,
      title: const Text('Remove project'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Remove "${widget.project.name}" from Artalized?'),
          const SizedBox(height: AppSpacing.md),
          Text(
            'This deregisters the project: its registered pipelines and '
            'allowlist entries are cleared. The workspace folder '
            '"${widget.project.workspacePath}" and its files on disk are '
            'not deleted.',
            style: theme.textTheme.bodySmall,
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              _error!,
              key: ProjectManagementKeys.removeProjectErrorKey,
              style: TextStyle(
                color: theme.colorScheme.error,
                fontSize: AppTypeScale.label.fontSize,
              ),
            ),
          ],
        ],
      ),
      actions: [
        Tooltip(
          message: AppTooltips.projects.cancelRemoveProject,
          child: TextButton(
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        Tooltip(
          message: AppTooltips.projects.confirmRemoveProject,
          child: FilledButton(
            key: ProjectManagementKeys.removeProjectConfirmKey,
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: _submitting ? null : _submit,
            child: _submitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Remove'),
          ),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final result = await widget.controller.removeProject(widget.project.id);
      if (mounted) Navigator.of(context).pop(result);
    } on ProjectApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }
}
