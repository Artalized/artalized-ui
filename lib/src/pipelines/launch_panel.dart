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

import '../copy/copy_format.dart';
import '../editor/pipeline_editor_api_service.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import '../screens/pipeline_launcher_screen.dart';
import '../theme/app_tokens.dart';
import '../widgets/skeleton.dart';
import 'pipeline_launch_summary.dart';
import 'pipeline_overview_controller.dart';
import 'topology_preview.dart';

// REQ-UI-086: the docked explain-and-launch panel the pipelines table shows
// beside itself (or full-width below the compact breakpoint) when a pipeline
// is selected for launch. Never a `Dialog`/modal -- it lives in the same
// widget tree as the table so the table stays visible beside it (AC-002).
//
// The explain header above the form is derived client-side from the
// pipeline's YAML (via [PipelineLaunchSummary]); the form itself re-hosts
// [PipelineLauncherScreen] in its `embedded` mode rather than forking a
// second launcher.
class LaunchPanel extends StatefulWidget {
  const LaunchPanel({
    super.key,
    required this.project,
    required this.pipeline,
    required this.onClose,
  });

  final Project project;
  final Pipeline pipeline;
  final VoidCallback onClose;

  static const panelKey = Key('launch-panel');
  static const summaryKey = Key('launch-panel-summary');
  static const nodeCountKey = Key('launch-panel-node-count');
  static const interactiveMarkerKey = Key('launch-panel-interactive-marker');
  static const topologyKey = Key('launch-panel-topology');
  static const footerKey = Key('launch-panel-footer');
  static const closeButtonKey = Key('launch-panel-close-button');

  @override
  State<LaunchPanel> createState() => _LaunchPanelState();
}

class _LaunchPanelState extends State<LaunchPanel> {
  PipelineLaunchSummary? _summary;
  // True when the best-effort YAML read failed -- the form still renders; a
  // launch must never be blocked by a failed read.
  bool _summaryUnavailable = false;

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  @override
  void didUpdateWidget(covariant LaunchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pipeline.id != widget.pipeline.id) {
      _summary = null;
      _summaryUnavailable = false;
      _loadSummary();
    }
  }

  Future<void> _loadSummary() async {
    try {
      final result = await context
          .read<PipelineEditorApiService>()
          .readPipeline(
            widget.project.workspacePath,
            widget.pipeline.pipelineConfig,
          );
      if (!mounted) return;
      setState(() {
        _summary = PipelineLaunchSummary.fromYaml(result.yaml);
      });
    } catch (_) {
      // Best-effort: the explain block degrades to a short unavailable
      // notice, but the form below is unaffected.
      if (!mounted) return;
      setState(() => _summaryUnavailable = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final isCompact = viewportWidth < AppSpacing.compactBreakpoint;
    final colorScheme = Theme.of(context).colorScheme;

    final panel = DecoratedBox(
      key: LaunchPanel.panelKey,
      decoration: BoxDecoration(
        color: context.tokens.colors.surface,
        border: Border(left: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: _buildExplainBlock(context),
          ),
          const Divider(height: 1),
          Expanded(
            child: PipelineLauncherScreen(
              project: widget.project,
              pipeline: widget.pipeline,
              embedded: true,
              onLaunched: widget.onClose,
            ),
          ),
          const Divider(height: 1),
          _buildFooter(context),
        ],
      ),
    );

    if (isCompact) return panel;
    return ConstrainedBox(
      constraints: const BoxConstraints(
        maxWidth: AppSpacing.launchPanelMaxWidth,
      ),
      child: panel,
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.pipeline.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          IconButton(
            key: LaunchPanel.closeButtonKey,
            icon: const Icon(Icons.close),
            tooltip: 'Close',
            onPressed: widget.onClose,
          ),
        ],
      ),
    );
  }

  Widget _buildExplainBlock(BuildContext context) {
    final theme = Theme.of(context);
    if (_summaryUnavailable) {
      return Text(
        'Pipeline details unavailable.',
        style: theme.textTheme.bodyMedium,
      );
    }
    final summary = _summary;
    if (summary == null) {
      // REQ-UI-102 AC-8: follows the same skeleton-loading convention the
      // editor uses, instead of a bare spinner.
      final color = context.tokens.colors.skeleton;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBlock(width: 220, height: 14, color: color),
          const SizedBox(height: AppSpacing.sm),
          SkeletonBlock(width: 100, height: 12, color: color),
        ],
      );
    }

    final summaryText = summary.summary.isNotEmpty
        ? summary.summary
        : summary.generatedSummary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (summaryText.isNotEmpty)
          Text(
            summaryText,
            key: LaunchPanel.summaryKey,
            style: theme.textTheme.bodyMedium,
            // Bug fix (found exercising the real agent-dialogue.yaml, whose
            // leading comment runs to 17+ lines): the summary is the YAML's
            // whole leading comment block verbatim (PipelineLaunchSummary
            // .fromYaml), unbounded in length. Left uncapped, a verbose
            // header -- common for any well-documented pipeline, not just
            // this one -- grows tall enough to starve the Expanded launcher
            // form below it of layout height entirely (observed: squeezed
            // to a 19px RenderFlex, overflowing). Capping the preview here
            // keeps the explain block informative without ever crowding out
            // the form, which is the panel's primary interactive surface.
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
          ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          countLabel(summary.nodeCount, 'node'),
          key: LaunchPanel.nodeCountKey,
          style: theme.textTheme.bodySmall,
        ),
        if (summary.isInteractive) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Pauses for input',
            key: LaunchPanel.interactiveMarkerKey,
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.tokens.colors.textMuted,
            ),
          ),
        ],
        if (summary.topology != null) ...[
          const SizedBox(height: AppSpacing.sm),
          KeyedSubtree(
            key: LaunchPanel.topologyKey,
            child: TopologyPreview(snapshot: summary.topology!),
          ),
        ],
      ],
    );
  }

  Widget _buildFooter(BuildContext context) {
    final controller = context.watch<PipelineOverviewController>();
    final projected = controller.projectedRunNumberFor(widget.pipeline.id);
    final lane = _summary?.runLane ?? 'main';
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Text(
        'Will start run #$projected on lane $lane',
        key: LaunchPanel.footerKey,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
