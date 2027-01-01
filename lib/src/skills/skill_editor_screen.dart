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
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import 'skill_api_service.dart';
import 'skill_editor_controller.dart';

/// Full-screen editor for one skill (`context.md`): markdown source beside a
/// live rendered preview, tabs at compact width.
class SkillEditorScreen extends StatefulWidget {
  const SkillEditorScreen({
    super.key,
    required this.workspace,
    required this.skillRef,
    this.binding,
  });

  final String workspace;
  final String skillRef;

  /// The pipeline [skillRef] is a node contract of; null opens it as a
  /// plain reference.
  final SkillBinding? binding;

  static const sourceFieldKey = Key('skillEditorSourceField');
  static const previewKey = Key('skillEditorPreview');
  static const sourceTabKey = Key('skillEditorSourceTab');
  static const previewTabKey = Key('skillEditorPreviewTab');
  static const saveButtonKey = Key('skillEditorSaveButton');
  static const dirtyIndicatorKey = Key('skillEditorDirtyIndicator');
  static const readOnlyBannerKey = Key('skillEditorReadOnlyBanner');
  static const unsavedDialogKey = Key('skillEditorUnsavedDialog');
  static const unsavedSaveKey = Key('skillEditorUnsavedSave');
  static const unsavedDiscardKey = Key('skillEditorUnsavedDiscard');
  static const unsavedCancelKey = Key('skillEditorUnsavedCancel');
  static const conflictDialogKey = Key('skillEditorConflictDialog');
  static const conflictReloadKey = Key('skillEditorConflictReload');
  static const conflictOverwriteKey = Key('skillEditorConflictOverwrite');
  static const pathLabelKey = Key('skillEditorPathLabel');

  static Future<void> open(
    BuildContext context, {
    required String workspace,
    required String skillRef,
    SkillBinding? binding,
  }) {
    return Navigator.of(context).push<void>(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => SkillEditorScreen(
          workspace: workspace, skillRef: skillRef, binding: binding),
    ));
  }

  @override
  State<SkillEditorScreen> createState() => _SkillEditorScreenState();
}

class _SkillEditorScreenState extends State<SkillEditorScreen> {
  SkillEditorController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller == null) {
      final service = maybeSkillApiService(context);
      if (service != null) {
        _controller = SkillEditorController(
          service: service,
          workspace: widget.workspace,
          skillRef: widget.skillRef,
          binding: widget.binding,
        )..reload();
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _save(SkillEditorController controller) async {
    final result = await controller.save();
    if (!mounted) return;
    if (result is SkillSaveConflict) {
      await _showConflict(controller);
    }
  }

  Future<void> _showConflict(SkillEditorController controller) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        key: SkillEditorScreen.conflictDialogKey,
        title: const Text('Skill changed on disk'),
        content: const Text(
            'The skill file changed on disk since it was opened.'),
        actions: [
          TextButton(
            key: SkillEditorScreen.conflictReloadKey,
            onPressed: () => Navigator.of(context).pop('reload'),
            child: const Text('Reload'),
          ),
          TextButton(
            key: SkillEditorScreen.conflictOverwriteKey,
            onPressed: () => Navigator.of(context).pop('overwrite'),
            child: const Text('Overwrite'),
          ),
        ],
      ),
    );
    if (choice == 'reload') {
      await controller.reload();
    } else if (choice == 'overwrite') {
      await controller.save(overwrite: true);
    }
  }

  Future<void> _confirmClose(SkillEditorController controller) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        key: SkillEditorScreen.unsavedDialogKey,
        title: const Text('Unsaved changes'),
        content: const Text('Save your changes to this skill before closing?'),
        actions: [
          TextButton(
            key: SkillEditorScreen.unsavedCancelKey,
            onPressed: () => Navigator.of(context).pop('cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: SkillEditorScreen.unsavedDiscardKey,
            onPressed: () => Navigator.of(context).pop('discard'),
            child: const Text('Discard'),
          ),
          if (!controller.readOnly)
            TextButton(
              key: SkillEditorScreen.unsavedSaveKey,
              onPressed: () => Navigator.of(context).pop('save'),
              child: const Text('Save'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'discard') {
      Navigator.of(context).pop();
    } else if (choice == 'save') {
      final result = await controller.save();
      if (!mounted) return;
      if (result is SkillSaveOk) {
        Navigator.of(context).pop();
      } else if (result is SkillSaveConflict) {
        await _showConflict(controller);
      }
    }
  }

  Future<void> _openLink(String? href) async {
    final uri = href == null ? null : Uri.tryParse(href);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.skillRef)),
        body: const Center(child: Text('Skill editing is not available')),
      );
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => PopScope(
        canPop: !controller.isDirty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _confirmClose(controller);
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
              if (controller.canSave) _save(controller);
            },
            const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
              if (controller.canSave) _save(controller);
            },
          },
          child: Focus(
            autofocus: true,
            child: _buildScaffold(context, controller),
          ),
        ),
      ),
    );
  }

  Widget _buildScaffold(BuildContext context, SkillEditorController controller) {
    final actions = <Widget>[
      if (controller.isDirty)
        Padding(
          key: SkillEditorScreen.dirtyIndicatorKey,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Center(
            child: Text(
              'Unsaved changes',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ),
      if (!controller.readOnly &&
          controller.loadState == SkillLoadState.loaded)
        TextButton(
          key: SkillEditorScreen.saveButtonKey,
          onPressed: controller.canSave ? () => _save(controller) : null,
          child: const Text('Save'),
        ),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.skillRef),
        actions: actions,
      ),
      body: switch (controller.loadState) {
        SkillLoadState.loading =>
          const Center(child: CircularProgressIndicator()),
        SkillLoadState.failed => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(controller.loadError ?? 'Failed to load skill'),
                const SizedBox(height: AppSpacing.md),
                FilledButton(
                  onPressed: controller.reload,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        SkillLoadState.loaded => _buildLoaded(context, controller),
      },
    );
  }

  Widget _buildLoaded(BuildContext context, SkillEditorController controller) {
    final scheme = Theme.of(context).colorScheme;
    final banners = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xs),
        child: Text(
          controller.path,
          key: SkillEditorScreen.pathLabelKey,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (controller.readOnly)
        Container(
          key: SkillEditorScreen.readOnlyBannerKey,
          width: double.infinity,
          color: scheme.secondaryContainer,
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Text(
            controller.readOnlyReason ?? 'This skill is read-only',
            style: TextStyle(color: scheme.onSecondaryContainer),
          ),
        ),
      if (controller.saveError != null)
        Container(
          width: double.infinity,
          color: scheme.errorContainer,
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Text(
            controller.saveError!,
            style: TextStyle(color: scheme.onErrorContainer),
          ),
        ),
    ];
    final source = _buildSource(controller);
    final preview = _buildPreview(controller);
    final compact = context.widthClass == AppWidthClass.compact;
    return Column(
      children: [
        ...banners,
        Expanded(
          child: compact
              ? DefaultTabController(
                  length: 2,
                  child: Column(
                    children: [
                      const TabBar(tabs: [
                        Tab(key: SkillEditorScreen.sourceTabKey, text: 'Source'),
                        Tab(
                            key: SkillEditorScreen.previewTabKey,
                            text: 'Preview'),
                      ]),
                      Expanded(
                        child: TabBarView(
                          physics: const NeverScrollableScrollPhysics(),
                          children: [source, preview],
                        ),
                      ),
                    ],
                  ),
                )
              : Row(
                  children: [
                    Expanded(child: source),
                    const VerticalDivider(width: 1),
                    Expanded(child: preview),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildSource(SkillEditorController controller) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: TextField(
        key: SkillEditorScreen.sourceFieldKey,
        controller: controller.textController,
        readOnly: controller.readOnly,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        keyboardType: TextInputType.multiline,
        style: AppTypeScale.code,
        decoration: const InputDecoration(border: OutlineInputBorder()),
      ),
    );
  }

  Widget _buildPreview(SkillEditorController controller) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller.textController,
      builder: (context, value, _) => Markdown(
        key: SkillEditorScreen.previewKey,
        data: value.text,
        selectable: false,
        extensionSet: md.ExtensionSet.gitHubFlavored,
        onTapLink: (text, href, title) => _openLink(href),
      ),
    );
  }
}
