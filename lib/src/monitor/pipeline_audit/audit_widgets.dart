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

import '../../copy/copy_format.dart';
import '../../copy/status_labels.dart';
import '../../models/pipeline_audit.dart';
import '../../theme/app_tokens.dart';
import '../node_history/node_history_screen.dart';
import '../pipeline_monitor_api_service.dart';

// REQ-UI-138: the pieces the pipeline audit and the deep audit share.

final RegExp _thousands = RegExp(r'\B(?=(\d{3})+$)');

/// `12,345 tokens`: exact, because a person decides on a cap with it.
String formatTokens(int tokens) =>
    '${'$tokens'.replaceAll(_thousands, ',')} ${tokens == 1 ? 'token' : 'tokens'}';

/// What to say when the server refused or failed an audit request.
String auditErrorText(Object error, {required String feature}) {
  final String text;
  if (error is PipelineMonitorApiException && error.isUnknownRequest) {
    text = 'This server does not offer $feature. Update the server to use it.';
  } else if (error is PipelineMonitorApiException) {
    text = error.message;
  } else {
    text = '$error';
  }
  return text;
}

bool isUnsupported(Object? error) =>
    error is PipelineMonitorApiException && error.isUnknownRequest;

/// One bordered block of an audit screen.
class AuditCard extends StatelessWidget {
  const AuditCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.card,
        border: Border.all(color: colors.line),
        borderRadius: AppRadius.cardRadius,
      ),
      // The buttons and rows inside paint their ink on this layer, above the
      // card's own fill.
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// A caption in the muted text colour.
class AuditCaption extends StatelessWidget {
  const AuditCaption(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: AppTypeScale.caption.copyWith(
      color: context.tokens.colors.textMuted,
    ),
  );
}

/// What to call the runs and executions of an audit, by id. One that is not
/// named here shows its short id.
@immutable
class AuditEvidenceLabels {
  const AuditEvidenceLabels({this.runs = const {}, this.executions = const {}});

  /// Runs read as `#7`, executions as `#7 Failed`, so the ones that differ
  /// stand out.
  factory AuditEvidenceLabels.of(PipelineAudit? audit) {
    final runs = {
      for (final run in audit?.runs ?? const <AuditedRun>[])
        if (run.runNumber != null) run.runId: '#${run.runNumber}',
    };
    return AuditEvidenceLabels(
      runs: runs,
      executions: {
        for (final node in audit?.nodes ?? const <AuditedNode>[])
          for (final attempt in node.attempts)
            if (runs[attempt.runId] case final run?)
              attempt.nodeRunId: '$run ${runStatusLabel(attempt.status)}',
      },
    );
  }

  final Map<String, String> runs;
  final Map<String, String> executions;
}

/// The runs and executions something rests on, each a link. Long lists start
/// folded.
class AuditEvidenceLinks extends StatefulWidget {
  const AuditEvidenceLinks({
    super.key,
    required this.source,
    this.nodeRunIds = const [],
    this.runIds = const [],
    this.labels = const AuditEvidenceLabels(),
    this.onOpenRun,
    this.showsCounts = true,
  });

  /// The monitor service; an execution opens only when it serves node history.
  final Object source;
  final List<String> nodeRunIds;
  final List<String> runIds;

  final AuditEvidenceLabels labels;

  /// Null when runs cannot be opened from here; they are then plain labels.
  final ValueChanged<String>? onOpenRun;

  /// Whether a row says how many there are; off beside text that already does.
  final bool showsCounts;

  static const int foldedCount = 6;

  static Key executionKey(String nodeRunId) =>
      Key('audit-evidence-execution-$nodeRunId');
  static Key runKey(String runId) => Key('audit-evidence-run-$runId');

  @override
  State<AuditEvidenceLinks> createState() => _AuditEvidenceLinksState();
}

class _AuditEvidenceLinksState extends State<AuditEvidenceLinks> {
  bool _showsAll = false;

  static String _short(String id) => id.length > 8 ? id.substring(0, 8) : id;

  Iterable<String> _visible(List<String> ids) =>
      _showsAll ? ids : ids.take(AuditEvidenceLinks.foldedCount);

  @override
  Widget build(BuildContext context) {
    final hidden = [widget.runIds, widget.nodeRunIds].fold<int>(
      0,
      (sum, ids) => sum + ids.length - _visible(ids).length,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.runIds.isNotEmpty)
          _row(countLabel(widget.runIds.length, 'run'), [
            for (final id in _visible(widget.runIds)) _runLink(id),
          ]),
        if (widget.nodeRunIds.isNotEmpty)
          _row(countLabel(widget.nodeRunIds.length, 'execution'), [
            for (final id in _visible(widget.nodeRunIds)) _executionLink(id),
          ]),
        if (hidden > 0 || _showsAll)
          TextButton(
            onPressed: () => setState(() => _showsAll = !_showsAll),
            child: Text(_showsAll ? 'Show fewer' : 'Show $hidden more'),
          ),
      ],
    );
  }

  Widget _row(String label, List<Widget> links) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: AppSpacing.xs,
    children: [if (widget.showsCounts) AuditCaption('$label:'), ...links],
  );

  Widget _runLink(String runId) {
    final onOpenRun = widget.onOpenRun;
    return _Link(
      key: AuditEvidenceLinks.runKey(runId),
      label: widget.labels.runs[runId] ?? _short(runId),
      onPressed: onOpenRun == null ? null : () => onOpenRun(runId),
    );
  }

  Widget _executionLink(String nodeRunId) => _Link(
    key: AuditEvidenceLinks.executionKey(nodeRunId),
    label: widget.labels.executions[nodeRunId] ?? _short(nodeRunId),
    onPressed: widget.source is MonitorNodeHistorySource
        ? () => unawaited(
            openNodeHistoryForExecution(context, widget.source, nodeRunId),
          )
        : null,
  );
}

class _Link extends StatelessWidget {
  const _Link({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      textStyle: AppTypeScale.identifier,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      minimumSize: Size.zero,
    ),
    child: Text(label),
  );
}
