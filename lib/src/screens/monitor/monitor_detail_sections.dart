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

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../copy/copy_format.dart';
import '../../copy/node_kind_labels.dart' as copy;
import '../../copy/status_labels.dart';
import '../../models/dag_snapshot.dart';
import '../../models/failure_diagnostic.dart';
import '../../models/incident.dart';
import '../../models/node_integration.dart';
import '../../models/node_output.dart';
import '../../models/node_run_detail.dart';
import '../../pipelines/pipeline_overview_controller.dart';
import '../../run_fix/run_fix_scope.dart';
import '../../shell/workbench_page.dart';
import '../../shell/workbench_page_controller.dart';
import '../../theme/app_tokens.dart';
import '../../theme/status_text.dart';
import '../../tooltips/app_tooltips.dart';
import '../../scripts/script_api_service.dart';
import '../../scripts/script_reference.dart';
import '../../scripts/script_viewer_screen.dart';
import '../../skills/skill_api_service.dart';
import '../../skills/skill_editor_screen.dart';
import '../../widgets/overlay_marker.dart';
import '../../widgets/section_header.dart';
import '../incidents_screen.dart'
    show incidentStateColor, incidentStateTextColor;
import '../pipeline_monitor_screen.dart';

// REQ-UI-083 task-05: the REQ-UI-036 detail-panel sub-section builders,
// extracted unchanged (same keys, same gating, same rendering) from the
// former `_NodeDetailPaneState` so the tabbed inspector's Overview / Inputs /
// Output / Incidents tabs can each render the sub-sections the Rationale maps
// onto them without duplicating the logic. Every method here is a pure
// function of its explicit arguments -- no implicit `widget.*` access -- so
// any tab can call the sections it needs.
class MonitorDetailSections {
  const MonitorDetailSections._();

  // -------------------------------------------------------------------
  // Shared row primitives
  // -------------------------------------------------------------------

  // A single "Label: value" scalar row rendered as one Text so a whole-string
  // finder (e.g. 'Duration: 0.5s') resolves it.
  static Widget kvRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Text(
        '$label: $value',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }

  // REQ-UI-037 AC-004: the full inline prompt, verbatim (not JSON-encoded),
  // in the same read-only monospace code-block chrome as [jsonRow].
  static Widget promptRow(BuildContext context, String prompt) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Prompt:',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.xs),
          MonitorOutputBox(
            child: SelectableText(
              prompt,
              key: PipelineMonitorScreen.configPromptKey,
              style: AppTypeScale.code.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // A labelled block rendering a structured (map/list) value as pretty JSON in
  // a bordered box -- used for the Inputs / Outputs schema rows (AC-002).
  static Widget jsonRow(BuildContext context, String label, Object value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label:',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.xs),
          MonitorOutputBox(
            child: SelectableText(
              prettyPrintValue(value),
              style: AppTypeScale.code.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // A timeline timestamp row: human-readable inline, full ISO string on hover.
  static Widget timestampRow(BuildContext context, String label, String iso) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Tooltip(
        message: iso,
        child: Text(
          '$label: ${humanTime(iso)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    );
  }

  static String humanTime(String iso) {
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) {
      return iso;
    }
    final local = parsed.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${local.year}-${two(local.month)}-${two(local.day)}';
    final time = '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
    return '$date $time';
  }

  static String prettyPrintValue(Object value) {
    try {
      return const JsonEncoder.withIndent('  ').convert(value);
    } catch (_) {
      return value.toString();
    }
  }

  // -------------------------------------------------------------------
  // Node-kind label helpers
  // -------------------------------------------------------------------

  // Human-readable label for a node kind, used in the Configuration section's
  // Type row. Delegates to the shared [copy.nodeKindLabel] mapping (task-01)
  // so this widget agrees with the canvas/card/palette labels.
  static String kindLabel(DagNodeKind kind, {bool interactive = false}) =>
      copy.nodeKindLabel(kind, interactive: interactive);

  // REQ-UI-058 bug-005: `node.resource` carries a different concept per node
  // kind (server-derived, see `_derive_node_resource` / REQ-UI-035) -- a git
  // branch for a start node, a script path for a script node, a skill name
  // for an agent/agent router node, etc. Give each kind its own label.
  static String resourceLabel(DagNodeKind kind) => switch (kind) {
        DagNodeKind.start => 'Branch',
        DagNodeKind.script => 'Script',
        DagNodeKind.agent => 'Skill',
        DagNodeKind.agentRouter => 'Skill',
        DagNodeKind.watch => 'Condition',
        DagNodeKind.pipeline => 'Sub-pipeline',
        DagNodeKind.fanOut => 'Items',
        DagNodeKind.review => 'Reviewed node',
        DagNodeKind.hitl || DagNodeKind.merge => 'Resource',
      };

  // REQ-PIPELINE-057: node kinds that execute user/agent logic and are
  // expected to produce output (so their absence of output is noteworthy).
  static bool isOutputBearing(DagNodeKind kind) =>
      kind == DagNodeKind.script ||
      kind == DagNodeKind.agent ||
      kind == DagNodeKind.agentRouter;

  static String completionSummary(DagNodeKind kind) => switch (kind) {
        DagNodeKind.start => 'Pipeline entry point triggered successfully.',
        DagNodeKind.watch => 'Watch condition fired.',
        DagNodeKind.agent => 'Agent execution completed.',
        DagNodeKind.script => 'Script executed successfully.',
        DagNodeKind.agentRouter => 'Branch decision evaluated.',
        DagNodeKind.hitl => 'Human input accepted.',
        DagNodeKind.fanOut => 'Fan-out branches dispatched.',
        DagNodeKind.merge => 'All branches synchronised.',
        DagNodeKind.pipeline => 'Sub-pipeline completed.',
        DagNodeKind.review => 'Review decision recorded.',
      };

  // REQ-UI-058 bug-007: pretty-print a structured (JSON) final answer; a
  // prose agent answer (not JSON) or a still-streaming partial blob falls
  // through to the raw text unchanged.
  static String prettyPrintIfJson(String text) {
    final trimmed = text.trim();
    if (!(trimmed.startsWith('{') || trimmed.startsWith('['))) {
      return text;
    }
    try {
      final decoded = jsonDecode(trimmed);
      return const JsonEncoder.withIndent('  ').convert(decoded);
    } on FormatException {
      return text;
    }
  }

  static String lastLines(String text, int count) {
    final lines = text.trimRight().split('\n');
    if (lines.length <= count) {
      return text.trimRight();
    }
    return lines.sublist(lines.length - count).join('\n');
  }

  // -------------------------------------------------------------------
  // AC-002: Configuration -- type, auto-derived resource, and type-specific
  // fields (model / condition.type / interactive / output routing / inputs +
  // outputs schemas).
  // -------------------------------------------------------------------
  static Widget buildConfigurationSection(BuildContext context, DagNode node) {
    final config = node.config;
    final rows = <Widget>[
      kvRow(
        context,
        'Type',
        kindLabel(node.kind, interactive: node.interactive),
      ),
    ];

    if (node.resource != null && node.resource!.isNotEmpty) {
      // REQ-UI-139: a file-sourced agent's resource is its prompt file.
      final label = node.resource == _promptFileOf(node)
          ? 'Prompt file'
          : resourceLabel(node.kind);
      rows.add(kvRow(context, label, node.resource!));
    }
    if (config.model != null && config.model!.isNotEmpty) {
      rows.add(kvRow(context, 'Model', config.model!));
    }
    final conditionType = config.condition?['type'];
    if (conditionType != null) {
      rows.add(kvRow(context, 'Condition', conditionType.toString()));
    }
    if (node.kind == DagNodeKind.script ||
        node.kind == DagNodeKind.agent) {
      rows.add(kvRow(context, 'Interactive', yesNo(node.interactive)));
    }
    // REQ-UI-037 AC-004: inline-prompt agents show their full prompt text in
    // a read-only code-block-style view.
    final prompt = config.prompt;
    if (prompt != null && prompt.isNotEmpty) {
      rows.add(promptRow(context, prompt));
    }
    final inputs = config.inputs;
    if (inputs != null && inputs.isNotEmpty) {
      rows.add(jsonRow(context, 'Inputs', inputs));
    }
    final outputs = config.outputs;
    if (outputs != null) {
      rows.add(jsonRow(context, 'Outputs', outputs));
    }

    // REQ-UI-119: the overlay the run applied marks the node it changed, ahead
    // of the rows, so a reader sees why the configuration differs from the pack.
    final overlay = node.overlay;
    return Column(
      key: PipelineMonitorScreen.configurationSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Configuration'),
        const SizedBox(height: 8),
        if (overlay != null) OverlayMarker(overlay: overlay),
        ...rows,
      ],
    );
  }

  // REQ-UI-139 AC-003: the prompt file an agent node reads. A run recorded
  // with the removed script_with_context type reads as an agent node and names
  // its prompt file under `script`.
  static String? _promptFileOf(DagNode node) {
    if (node.kind != DagNodeKind.agent) return null;
    final address = (node.config.promptFile ?? node.config.script)?.trim();
    return address == null || address.isEmpty ? null : address;
  }

  // AC-006: Source -- a clickable link to the script / agent-contract /
  // agent prompt file, or "(inline prompt)" for an inline-prompt agent, or a
  // plain path otherwise.
  static Widget buildSourceSection(
    BuildContext context,
    DagNode node, {
    String? workspacePath,
    SkillBinding? skillBinding,
    bool offerOpenSkill = true,
  }) {
    final theme = Theme.of(context);
    final config = node.config;
    final promptFile = _promptFileOf(node);
    Widget body;
    if (config.hasInlinePrompt) {
      body = Text(
        '(inline prompt)',
        key: PipelineMonitorScreen.sourceInlinePromptKey,
        style: theme.textTheme.bodySmall
            ?.copyWith(fontStyle: FontStyle.italic),
      );
    } else {
      final relative = promptFile ??
          config.script ??
          config.contract ??
          ((node.kind == DagNodeKind.script ||
                  node.kind == DagNodeKind.agent ||
                  node.kind == DagNodeKind.agentRouter)
              ? node.resource
              : null);
      if (relative != null && relative.isNotEmpty) {
        final contract = config.contract;
        final isContractAgent = node.kind == DagNodeKind.agent &&
            contract != null &&
            contract.isNotEmpty;
        final skillService =
            isContractAgent ? maybeSkillApiService(context) : null;
        final hasWorkspace = workspacePath != null && workspacePath.isNotEmpty;
        final canOpenSkill = isContractAgent &&
            offerOpenSkill &&
            hasWorkspace &&
            skillService != null;
        // REQ-UI-118: a script node's script opens in the read-only viewer
        // when it is a file reference; the installed script is shown, never a
        // run's patched copy.
        final script = config.script;
        final canOpenScript = node.kind == DagNodeKind.script &&
            script != null &&
            isScriptFileReference(script) &&
            workspacePath != null &&
            workspacePath.isNotEmpty &&
            maybeScriptApiService(context) != null;
        if (isContractAgent) {
          // REQ-BUG-031: a contract is not a workspace path, so SOURCE shows it
          // as declared until the server names the file it resolved to.
          final source = _ContractSource(
            contract: contract,
            workspacePath: workspacePath,
            service: canOpenSkill ? skillService : null,
            binding: skillBinding,
          );
          body = canOpenSkill
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    source,
                    const SizedBox(height: 4),
                    OutlinedButton.icon(
                      key: PipelineMonitorScreen.sourceOpenSkillKey,
                      icon: const Icon(Icons.description_outlined),
                      label: const Text('Open skill'),
                      onPressed: () => SkillEditorScreen.open(
                        context,
                        workspace: workspacePath,
                        skillRef: contract,
                        binding: skillBinding,
                      ),
                    ),
                  ],
                )
              : source;
          if (promptFile != null) {
            // The engine hands the file's text to the contract's skill, so both
            // sources are shown.
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                body,
                const SizedBox(height: AppSpacing.sm),
                _PromptFileSource(
                  address: promptFile,
                  workspacePath: workspacePath,
                ),
              ],
            );
          }
        } else if (promptFile != null) {
          body = _PromptFileSource(
            address: promptFile,
            workspacePath: workspacePath,
          );
        } else {
          final link = _SourceLink(
            relativePath: relative,
            workspacePath: workspacePath,
          );
          body = canOpenScript
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      link,
                      const SizedBox(height: 4),
                      OutlinedButton.icon(
                        key: PipelineMonitorScreen.sourceOpenScriptKey,
                        icon: const Icon(Icons.code),
                        label: const Text('Open script'),
                        onPressed: () => ScriptViewerScreen.open(
                          context,
                          workspace: workspacePath,
                          scriptRef: script.trim(),
                        ),
                      ),
                    ],
                  )
              : link;
        }
      } else {
        body = Text('—', style: theme.textTheme.bodySmall);
      }
    }
    return Column(
      key: PipelineMonitorScreen.sourceSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Source'),
        const SizedBox(height: 8),
        body,
      ],
    );
  }

  // AC-003: Resolved Inputs -- each param with its resolved runtime value;
  // large values collapse with a click-to-expand affordance and a raw view.
  static Widget buildResolvedInputsSection(
    BuildContext context,
    NodeRunDetail detail,
  ) {
    final tiles = <Widget>[];
    detail.resolvedInputs.forEach((name, value) {
      tiles.add(MonitorResolvedInputTile(name: name, value: value));
    });
    return Column(
      key: PipelineMonitorScreen.resolvedInputsSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Resolved Inputs'),
        const SizedBox(height: 8),
        ...tiles,
      ],
    );
  }

  // AC-004: Status Timeline -- started / ended timestamps, duration, exit
  // code (script), and branch fired (logic).
  static Widget buildStatusTimelineSection(
    BuildContext context,
    DagNode node,
    NodeRunDetail? detail,
    NodeOutput? output,
  ) {
    final rows = <Widget>[];
    if (detail?.startedAt != null && detail!.startedAt!.isNotEmpty) {
      rows.add(timestampRow(context, 'Started', detail.startedAt!));
    }
    if (detail?.endedAt != null && detail!.endedAt!.isNotEmpty) {
      rows.add(timestampRow(context, 'Ended', detail.endedAt!));
    }
    final elapsed = node.elapsedSeconds;
    if (elapsed != null) {
      rows.add(kvRow(context, 'Duration', '${elapsed.toStringAsFixed(1)}s'));
    }
    if (node.kind == DagNodeKind.script) {
      if (node.state == DagNodeState.completed) {
        rows.add(kvRow(context, 'Exit code', '0'));
      } else if (node.exitCode != null) {
        rows.add(kvRow(context, 'Exit code', '${node.exitCode}'));
      }
    }
    if (node.kind == DagNodeKind.agentRouter && output is AgentRouterNodeOutput) {
      rows.add(kvRow(context, 'Branch fired', output.branchDecision));
    }
    if (rows.isEmpty) {
      rows.add(kvRow(context, 'Status', nodeStateLabel(node.state)));
    }
    return Column(
      key: PipelineMonitorScreen.statusTimelineSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Status Timeline'),
        const SizedBox(height: 8),
        ...rows,
      ],
    );
  }

  // AC-005: Failure Detail -- the structured error envelope plus a script's
  // stderr tail or an agent's last message. Only rendered for a failed node.
  // REQ-UI-083 task-05: the incident block this section used to nest is now
  // its own Incidents tab (see inspector_incidents_tab.dart) -- callers no
  // longer pass incidents in here.
  static Widget buildFailureDetailSection(
    BuildContext context,
    DagNode node,
    NodeOutput? output,
    NodeRunDetail? detail,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final children = <Widget>[];
    final reason = node.failureReason;
    if (reason != null && reason.isNotEmpty) {
      children.add(
        MonitorOutputBox(
          child: SelectableText(
            reason,
            key: MonitorDetailSections.failureReasonKey,
            style: AppTypeScale.code.copyWith(color: scheme.error),
          ),
        ),
      );
    }
    if (output is ScriptNodeOutput && output.stderr.isNotEmpty) {
      children
        ..add(const SizedBox(height: 8))
        ..add(const SectionHeader(title: 'STDERR (last 20 lines)'))
        ..add(const SizedBox(height: 6))
        ..add(
          MonitorOutputBox(
            child: SelectableText(
              lastLines(output.stderr, 20),
              style: AppTypeScale.code.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
          ),
        );
    } else if (output is ScriptNodeOutput && output.stdout.isNotEmpty) {
      // AC-005 requires "stderr or stdout": a script that printed its
      // diagnostic to stdout then exited non-zero (empty stderr) still gets
      // its tail surfaced here instead of falling through to the empty note.
      children
        ..add(const SizedBox(height: 8))
        ..add(const SectionHeader(title: 'STDOUT (last 20 lines)'))
        ..add(const SizedBox(height: 6))
        ..add(
          MonitorOutputBox(
            child: SelectableText(
              lastLines(output.stdout, 20),
              style: AppTypeScale.code.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
          ),
        );
    } else if (output is AgentNodeOutput && output.transcript.isNotEmpty) {
      children
        ..add(const SizedBox(height: 8))
        ..add(const SectionHeader(title: 'Last message'))
        ..add(const SizedBox(height: 6))
        ..add(
          MonitorOutputBox(
            child: SelectableText(
              lastLines(output.transcript, 20),
              style: AppTypeScale.code.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
          ),
        );
    }
    if (children.isEmpty) {
      children.add(
        Text(
          'Node failed; no additional detail was captured.',
          style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
        ),
      );
    }
    // REQ-PIPELINE-072: the declared-contract-vs-observed diagnostic -- the
    // same composed payload the Agent Watchdog recovery prompt and the
    // persisted node_run carry, rendered here as the UI's failed-node view.
    final diagnostic = detail?.failureDiagnostic;
    if (diagnostic != null) {
      children
        ..add(const SizedBox(height: 12))
        ..add(buildFailureDiagnosticSection(context, diagnostic));
    }
    return Column(
      key: PipelineMonitorScreen.failureDetailSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.error_outline, color: scheme.error, size: 18),
            const SizedBox(width: 6),
            const SectionHeader(title: 'Failure Detail'),
          ],
        ),
        const SizedBox(height: 8),
        ...children,
        RunFixButton.forNode(node.id, placement: RunFixPlacement.detail),
      ],
    );
  }

  static const failureReasonKey = Key('monitor-node-failure-reason');

  // REQ-UI-114 AC-003: the detail panel of a node under Agent Watchdog
  // recovery -- the original failure the recovery is working on, and the
  // recovery attempt counter, both from the public node-run payload.
  static const recoveringSectionKey = Key('monitor-node-recovering-section');
  static const recoveringFailureReasonKey =
      Key('monitor-node-recovering-failure-reason');
  static const recoveringAttemptKey = Key('monitor-node-recovering-attempt');

  static Widget buildRecoveringSection(BuildContext context, DagNode node) {
    final tokens = context.tokens;
    final color = tokens.status.forState(DagNodeState.recovering);
    final recovery = node.recovery;
    final reason = node.failureReason;
    final bindingLabel = recovery?.binding == 'pipeline'
        ? 'repair pipeline'
        : 'recovery skill';
    return Column(
      key: recoveringSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              tokens.status.iconForState(DagNodeState.recovering),
              color: color,
              size: 18,
            ),
            const SizedBox(width: 6),
            const SectionHeader(title: 'Agent Watchdog recovering'),
          ],
        ),
        const SizedBox(height: 8),
        if (recovery != null)
          Text(
            'Recovery ${recoveryAttemptText(recovery)} ($bindingLabel)',
            key: recoveringAttemptKey,
            style: AppTypeScale.body.copyWith(
              color: tokens.statusTextForState(DagNodeState.recovering),
              fontWeight: FontWeight.w600,
            ),
          ),
        const SizedBox(height: 8),
        const SectionHeader(title: 'Original failure'),
        const SizedBox(height: 6),
        MonitorOutputBox(
          child: SelectableText(
            reason != null && reason.isNotEmpty
                ? reason
                : 'No failure reason recorded.',
            key: recoveringFailureReasonKey,
            style: AppTypeScale.code.copyWith(color: tokens.colors.textMuted),
          ),
        ),
      ],
    );
  }

  // REQ-PIPELINE-113 AC-004: the finding line that names the failure class
  // beside its cause.
  static const failureClassKey = Key('monitor-node-failure-class');

  // REQ-PIPELINE-072 AC-001/AC-002/AC-003: the declared-contract-vs-observed
  // diagnostic -- the same composed payload the Agent Watchdog recovery
  // prompt and the persisted node_run both carry.
  static Widget buildFailureDiagnosticSection(
    BuildContext context,
    FailureDiagnostic diagnostic,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rows = <Widget>[];
    if (diagnostic.declaredInputs.isNotEmpty) {
      rows.add(kvRow(context, 'Declared inputs', ''));
      for (final field in diagnostic.declaredInputs) {
        rows.add(declaredFieldRow(context, field, 'not supplied'));
      }
    }
    if (diagnostic.declaredOutputs.isNotEmpty) {
      rows.add(kvRow(context, 'Declared outputs', ''));
      for (final field in diagnostic.declaredOutputs) {
        rows.add(declaredFieldRow(context, field, 'not produced'));
      }
    }
    final capabilitiesText = diagnostic.grantedCapabilities.isEmpty
        ? 'none'
        : diagnostic.grantedCapabilities.join(', ');
    rows.add(kvRow(context, 'Granted capabilities', capabilitiesText));
    final children = <Widget>[...rows];
    if (diagnostic.configurationFinding) {
      children
        ..add(const SizedBox(height: 6))
        ..add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.settings_outlined, color: scheme.error, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Configuration finding'
                  '${diagnostic.failureClass == null ? '' : ' (${diagnostic.failureClass})'}: '
                  '${diagnostic.configurationFindingDetail ?? ''}',
                  key: failureClassKey,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
    }
    return Column(
      key: PipelineMonitorScreen.failureDiagnosticSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Declared Contract'),
        const SizedBox(height: 6),
        ...children,
      ],
    );
  }

  // One declared field paired with what the run actually observed -- the
  // "declared X, observed Y" evidence framing (never an instruction).
  static Widget declaredFieldRow(
    BuildContext context,
    DeclaredField field,
    String absentLabel,
  ) {
    final requiredLabel = field.required ? ', required' : '';
    final observedLabel =
        field.supplied ? (field.observed ?? '') : '($absentLabel)';
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.md, bottom: AppSpacing.xs),
      child: Text(
        '${field.name} (${field.type}$requiredLabel): $observedLabel',
        style: AppTypeScale.identifier.copyWith(
          color: context.tokens.colors.textMuted,
        ),
      ),
    );
  }

  // REQ-SERVER-028 AC-005: one compact incident row -- severity, the
  // deduplicated occurrence count, the resolved/open state chip, and --
  // while unresolved -- a Resolve action. [isResolving]/[onResolve] let the
  // Incidents tab (inspector_incidents_tab.dart) own the busy-while-resolving
  // state without this shared builder needing to.
  static Widget buildIncidentRow(
    BuildContext context,
    Incident incident, {
    required bool isResolving,
    required VoidCallback? onResolve,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.tokens;
    // REQ-UI-081 AC-003: shared with incidents_screen.dart's own incident
    // row so a resolved incident and a succeeded run read the same colour,
    // and an open incident and a failed run read the same colour.
    final stateColor = incidentStateColor(tokens, resolved: incident.resolved);
    // REQ-UI-078 AC-003: a genuine Agent Watchdog recovery attempt surfaces
    // its diagnosis and the action it attempted.
    final watchdogNote = incident.attemptedRecoveryNote;
    final notAttempted = incident.watchdogNotAttempted;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                incident.severity,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'x${incident.occurrenceCount}',
                key: PipelineMonitorScreen.incidentOccurrenceKey(incident.id),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(width: 8),
              Container(
                key: PipelineMonitorScreen.incidentStateChipKey(incident.id),
                padding:
                    const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xxs),
                decoration: BoxDecoration(
                  color: stateColor.withValues(alpha: 0.12),
                  borderRadius: AppRadius.phoneCardRadius,
                ),
                child: Text(
                  incident.resolved ? 'Resolved' : 'Open',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: incidentStateTextColor(
                      tokens,
                      resolved: incident.resolved,
                    ),
                  ),
                ),
              ),
              const Spacer(),
              if (!incident.resolved)
                Tooltip(
                  message: AppTooltips.monitor.resolveIncident,
                  child: FilledButton.tonal(
                    key: PipelineMonitorScreen.incidentResolveButtonKey(
                      incident.id,
                    ),
                    onPressed: isResolving ? null : onResolve,
                    child: isResolving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Resolve'),
                  ),
                ),
            ],
          ),
          // REQ-UI-115 AC-003: the not-attempted reason in words, naming the
          // failure class where one applies. Never beside the attempted note.
          if (watchdogNote == null && notAttempted != null) ...[
            const SizedBox(height: 6),
            Container(
              key: PipelineMonitorScreen.incidentWatchdogNotAttemptedKey(
                incident.id,
              ),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.colors.textMuted.withValues(alpha: 0.12),
                borderRadius: AppRadius.controlRadius,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.do_not_disturb_on,
                    color: tokens.colors.textMuted,
                    size: 14,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      notAttempted.summary,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (watchdogNote != null) ...[
            const SizedBox(height: 6),
            Container(
              key:
                  PipelineMonitorScreen.incidentWatchdogNoteKey(incident.id),
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.sm),
              decoration: BoxDecoration(
                color: tokens.status.waitingForHuman.withValues(alpha: 0.12),
                borderRadius: AppRadius.controlRadius,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(Icons.build_circle,
                          color: tokens.status.waitingText, size: 14),
                      const SizedBox(width: 6),
                      Text(
                        'Agent Watchdog attempted recovery',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.status.waitingText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Diagnosis: ${watchdogNote.diagnosis}',
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    'Action attempted: ${watchdogNote.action}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // AC-007: Output Preview -- the existing captured-output rendering scoped
  // to its own sub-section, preserving the "No output recorded for this
  // node." empty state.
  static Widget buildOutputPreviewSection(
    BuildContext context,
    DagNode node,
    NodeOutput? output,
    String liveOutput,
  ) {
    Widget body;
    if (output != null) {
      final outputBody = buildOutputBody(context, output, liveOutput);
      body = node.state == DagNodeState.completed
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                buildCompletionHeader(
                  context,
                  node,
                  output,
                  outputFollows: true,
                ),
                const Divider(height: 24),
                outputBody,
              ],
            )
          : outputBody;
    } else if (liveOutput.isNotEmpty) {
      // Plain Text (not SelectableText) so a still-streaming node's whole
      // transcript renders as one addressable Text widget.
      body = Text(
        liveOutput,
        style: AppTypeScale.code.copyWith(
          color: context.tokens.colors.textMuted,
        ),
      );
    } else if (node.state == DagNodeState.completed) {
      body = buildCompletionHeader(context, node, output, outputFollows: false);
    } else {
      body = const Text('No output recorded for this node.');
    }
    return Column(
      key: PipelineMonitorScreen.outputPreviewSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Output Preview'),
        const SizedBox(height: 8),
        body,
      ],
    );
  }

  static Widget buildOutputBody(
    BuildContext context,
    NodeOutput output,
    String liveOutput,
  ) =>
      switch (output) {
        // REQ-UI-058 bug-011: the agent result is framed as a structured
        // "Final result" section rather than a bare blob.
        AgentNodeOutput(:final transcript) => buildAgentResult(
            context,
            liveOutput.isNotEmpty ? transcript + liveOutput : transcript,
          ),
        ScriptNodeOutput(
          :final stdout,
          :final stderr,
          :final routedChannel
        ) =>
          buildScriptOutput(
            context,
            stdout: stdout,
            stderr: stderr,
            liveOutput: liveOutput,
            routedChannel: routedChannel,
          ),
        // REQ-UI-058 arch-002: a converge-form merge's pass-through output.
        MergeNodeOutput(:final passThrough, :final sourceLabel) =>
          buildMergeResult(context, passThrough, sourceLabel),
        // REQ-PIPELINE-135 AC-004: a `pipeline` node that captured its callee's ending.
        PipelineNodeOutput(:final text, :final capturedEnding) =>
          buildPipelineResult(context, text, capturedEnding),
        AgentRouterNodeOutput(:final branchDecision, :final rationale) => Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SectionHeader(title: 'BRANCH DECISION'),
                const SizedBox(height: 6),
                MonitorOutputBox(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.call_split, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            'Branch: $branchDecision',
                            key: PipelineMonitorScreen.logicBranchKey,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ),
                      // REQ-PIPELINE-057 AC-003: show the reasoning the logic
                      // node evaluated, not only which branch it chose.
                      if (rationale != null && rationale.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SelectableText(
                          rationale,
                          key: PipelineMonitorScreen.logicRationaleKey,
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
      };

  // REQ-UI-058 bug-011: frame an agent node's captured final result in a
  // labelled, bordered section.
  static Widget buildAgentResult(BuildContext context, String transcript) {
    final pretty = prettyPrintIfJson(transcript);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'FINAL RESULT'),
        const SizedBox(height: 6),
        MonitorOutputBox(
          key: PipelineMonitorScreen.agentResultSectionKey,
          // Plain Text (not SelectableText) so the whole transcript is one
          // addressable Text widget for anti-doubling assertions.
          child: Text(
            pretty,
            style: AppTypeScale.code.copyWith(
              color: context.tokens.colors.textMuted,
            ),
          ),
        ),
      ],
    );
  }

  // REQ-PIPELINE-135 AC-004: a `pipeline` node's output, headed by the ending
  // of the callee when the node captured one, so a captured ending reads as the
  // callee's ending and not as a completed callee.
  static Widget buildPipelineResult(
    BuildContext context,
    String text,
    CapturedEnding? capturedEnding,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (capturedEnding != null) ...[
          const SectionHeader(title: 'CALLEE ENDING'),
          const SizedBox(height: 6),
          MonitorOutputBox(
            key: PipelineMonitorScreen.capturedEndingKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Callee ended: ${capturedEnding.endStatus}',
                  style: theme.textTheme.titleMedium,
                ),
                if (capturedEnding.endMessage.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    capturedEnding.endMessage,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (text.isNotEmpty) ...[
          if (capturedEnding != null) const SizedBox(height: 12),
          const SectionHeader(title: 'OUTPUT'),
          const SizedBox(height: 6),
          MonitorOutputBox(
            child: Text(
              prettyPrintIfJson(text),
              style: AppTypeScale.code.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
          ),
        ],
      ],
    );
  }

  // REQ-UI-058 arch-002: surface a converge-form merge's pass-through output.
  static Widget buildMergeResult(
    BuildContext context,
    String passThrough,
    String? sourceLabel,
  ) {
    final theme = Theme.of(context);
    final pretty = prettyPrintIfJson(passThrough);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Icon(Icons.call_merge, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                sourceLabel != null && sourceLabel.isNotEmpty
                    ? 'Passed through from: $sourceLabel'
                    : 'Merged output (passed through from the resolving '
                        'branch)',
                key: PipelineMonitorScreen.mergePassThroughKey,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SelectableText(
          pretty,
          style: AppTypeScale.code.copyWith(
            color: context.tokens.colors.textMuted,
          ),
        ),
      ],
    );
  }

  // REQ-PIPELINE-057: render a script node's combined stdout/stderr.
  static Widget buildScriptOutput(
    BuildContext context, {
    required String stdout,
    required String stderr,
    required String liveOutput,
    String? routedChannel,
  }) {
    final combinedStdout = stdout + liveOutput;

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (combinedStdout.isNotEmpty)
          buildOutputSection(
            context,
            key: PipelineMonitorScreen.scriptStdoutSectionKey,
            label: 'STDOUT',
            body: combinedStdout,
          ),
        if (combinedStdout.isNotEmpty && stderr.isNotEmpty)
          const SizedBox(height: 16),
        if (stderr.isNotEmpty)
          buildOutputSection(
            context,
            key: PipelineMonitorScreen.scriptStderrSectionKey,
            label: 'STDERR',
            body: stderr,
          ),
      ],
    );

    if (routedChannel == null) {
      return body;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(
            children: [
              const Icon(Icons.call_split, size: 18),
              const SizedBox(width: 6),
              Text(
                'Routed to: $routedChannel',
                key: PipelineMonitorScreen.scriptRoutedChannelKey,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ],
          ),
        ),
        body,
      ],
    );
  }

  static Widget buildOutputSection(
    BuildContext context, {
    required Key key,
    required String label,
    required String body,
  }) {
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title: label),
        const SizedBox(height: 6),
        MonitorOutputBox(
          child: SelectableText(
            body,
            style: AppTypeScale.code.copyWith(
              color: context.tokens.colors.textMuted,
            ),
          ),
        ),
      ],
    );
  }

  // REQ-UI-058 bug-010 / REQ-UI-036: the completion identity band rendered
  // above a completed node's output.
  static Widget buildCompletionHeader(
    BuildContext context,
    DagNode node,
    NodeOutput? output, {
    required bool outputFollows,
  }) {
    final theme = Theme.of(context);

    return Column(
      key: PipelineMonitorScreen.completionHeaderKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.check_circle,
                color: context.tokens.status.succeeded, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                node.label,
                style: theme.textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        // REQ-UI-078 AC-002: a "recovered by Agent Watchdog" label alongside
        // the watchdog's confidence score.
        if (output?.recoveredByWatchdog == true) ...[
          const SizedBox(height: 8),
          MonitorRecoveredByWatchdogBadge(
            confidence: output!.watchdogConfidence,
          ),
          // REQ-PIPELINE-123 AC-006: where the proven repair went next.
          if (output.integration != null) ...[
            const SizedBox(height: 8),
            MonitorIntegrationLink(integration: output.integration!),
          ],
        ],
        if (!outputFollows) ...[
          const SizedBox(height: 8),
          Text(
            completionSummary(node.kind),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        // REQ-PIPELINE-057 AC-002: a completed output-bearing node with no
        // captured output states that explicitly.
        if (!outputFollows && isOutputBearing(node.kind)) ...[
          const SizedBox(height: 8),
          Text(
            'This node produced no output.',
            key: PipelineMonitorScreen.noOutputKey,
            style: theme.textTheme.bodySmall?.copyWith(
              fontStyle: FontStyle.italic,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  // REQ-UI-058 bug-008/bug-009: read-only detail for an un-taken (skipped)
  // branch node.
  static Widget buildSkippedCard(BuildContext context, DagNode node) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.do_not_disturb_on,
                  color: scheme.onSurfaceVariant, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  node.label,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const SectionHeader(
            key: PipelineMonitorScreen.skippedKey,
            title: 'Node skipped',
          ),
          const SizedBox(height: 6),
          MonitorOutputBox(
            child: Text(
              "This node's branch was not taken, so it never ran — a "
              'converge merge resolved via another branch, or a routing '
              'decision selected a different path.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// REQ-UI-078 AC-002: the "recovered by Agent Watchdog" label + confidence
// score shown above a recovered node's regular output.
class MonitorRecoveredByWatchdogBadge extends StatelessWidget {
  const MonitorRecoveredByWatchdogBadge({super.key, required this.confidence});

  final double? confidence;

  @override
  Widget build(BuildContext context) {
    final confidenceText = confidence != null
        ? ' (confidence: ${(confidence! * 100).toStringAsFixed(0)}%)'
        : '';
    final colors = context.tokens.colors;
    return Container(
      key: PipelineMonitorScreen.recoveredByWatchdogBadgeKey,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      // REQ-UI-090 AC-004: this badge is informational (it reports a fact
      // about the node, not a selection or a primary action), so it moves
      // off the accent wash onto a neutral `raised` ground with muted text.
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: AppRadius.controlRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.health_and_safety, color: colors.textMuted, size: 16),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Recovered by Agent Watchdog$confidenceText',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

// REQ-PIPELINE-123 AC-006: the watchdog patch integration of a recovered
// node. A started integration is a tappable link that opens the integration
// run's monitor (the run belongs to the integration pipeline, not to the one
// on screen); a declined one states why and is not interactive.
class MonitorIntegrationLink extends StatelessWidget {
  const MonitorIntegrationLink({super.key, required this.integration});

  final NodeIntegration integration;

  static String shortRunId(String runId) =>
      runId.length > 8 ? runId.substring(0, 8) : runId;

  String get _label {
    final runId = integration.integrationRunId;
    return switch (integration.status) {
      NodeIntegration.started when runId != null =>
        'Patch integration: run ${shortRunId(runId)}',
      NodeIntegration.starting => 'Patch integration starting',
      _ =>
        'Patch integration not started'
            '${integration.reason != null ? ': ${integration.reason}' : ''}',
    };
  }

  void _open(BuildContext context, String runId) {
    final pages = context.read<WorkbenchPageController>();
    String? pipelineId;
    var title = integration.pipelineName;
    try {
      final overview = context.read<PipelineOverviewController>();
      final packName = integration.pipeline.split(':').first;
      for (final pipeline in overview.allPipelines) {
        final packMatches =
            pipeline.packLabel == null || pipeline.packLabel == packName;
        if (pipeline.name == integration.pipelineName && packMatches) {
          pipelineId = pipeline.id;
          title = pipeline.name;
          break;
        }
      }
    } on ProviderNotFoundException {
      // No overview in scope: the monitor opens on a stand-in pipeline.
    }
    pages.open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(kind: WorkbenchPageKind.runMonitor, runId: runId),
        kind: WorkbenchPageKind.runMonitor,
        title: title,
        pipelineId: pipelineId,
        runId: runId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final runId = integration.integrationRunId;
    final tappable =
        integration.status == NodeIntegration.started && runId != null;
    final label = Text(
      _label,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        // accent: the started chip is a link, marked by the link colour.
        color: tappable ? colors.accentText : colors.textMuted,
        fontWeight: FontWeight.w600,
        decoration: tappable ? TextDecoration.underline : null,
      ),
      overflow: TextOverflow.ellipsis,
    );
    final chip = Container(
      key: PipelineMonitorScreen.integrationLinkKey,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      // Informational like the recovered badge: neutral `raised` ground.
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: AppRadius.controlRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.merge_type, color: colors.textMuted, size: 16),
          const SizedBox(width: 6),
          Flexible(child: label),
        ],
      ),
    );
    return Tooltip(
      message: AppTooltips.monitor.patchIntegration,
      child: tappable
          ? InkWell(
              borderRadius: AppRadius.controlRadius,
              onTap: () => _open(context, runId),
              child: chip,
            )
          : chip,
    );
  }
}

// REQ-UI-058 bug-012: shared bordered box used by every node-output render
// path so box chrome and top-alignment are enforced in one place.
class MonitorOutputBox extends StatelessWidget {
  const MonitorOutputBox({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.topLeft,
      decoration: BoxDecoration(
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        borderRadius: AppRadius.cardRadius,
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: child,
    );
  }
}

// REQ-UI-036 AC-006: the Source sub-section link.
// REQ-BUG-031: SOURCE of a contract-bound agent node. Asks the server which file
// the contract resolved to and shows the reply's path; until the reply arrives,
// and when it is an error, shows the contract as declared, never a path built
// from the workspace. Without a [service] nothing can resolve it, so the
// contract stays as declared.
class _ContractSource extends StatefulWidget {
  const _ContractSource({
    required this.contract,
    required this.workspacePath,
    required this.service,
    required this.binding,
  });

  final String contract;
  final String? workspacePath;
  final SkillApiService? service;
  final SkillBinding? binding;

  @override
  State<_ContractSource> createState() => _ContractSourceState();
}

class _ContractSourceState extends State<_ContractSource> {
  Future<String?>? _resolvedPath;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(_ContractSource oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contract != widget.contract ||
        oldWidget.binding != widget.binding ||
        oldWidget.workspacePath != widget.workspacePath ||
        oldWidget.service != widget.service) {
      _resolve();
    }
  }

  // The reply's path, or null when the read fails or names no path.
  void _resolve() {
    final service = widget.service;
    final workspace = widget.workspacePath;
    if (service == null || workspace == null) {
      _resolvedPath = null;
      return;
    }
    _resolvedPath = service
        .readSkill(workspace, widget.contract, binding: widget.binding)
        .then<String?>(
            (document) => document.path.isEmpty ? null : document.path)
        .catchError((Object _) => null);
  }

  @override
  Widget build(BuildContext context) {
    final pending = _resolvedPath;
    if (pending == null) {
      return _DeclaredContract(contract: widget.contract);
    }
    return FutureBuilder<String?>(
      key: ValueKey((widget.contract, widget.binding)),
      future: pending,
      builder: (context, snapshot) {
        final path = snapshot.data;
        if (path == null) {
          return _DeclaredContract(contract: widget.contract);
        }
        return _SourceLink(
          relativePath: path,
          workspacePath: widget.workspacePath,
        );
      },
    );
  }
}

class _DeclaredContract extends StatelessWidget {
  const _DeclaredContract({required this.contract});

  final String contract;

  @override
  Widget build(BuildContext context) {
    return SelectableText(
      contract,
      key: PipelineMonitorScreen.sourceDeclaredKey,
      style: AppTypeScale.identifier,
    );
  }
}

// REQ-UI-139 AC-003: the address of the file an agent node reads its prompt
// from, as declared. It names a pack file rather than a path under the
// workspace, so it opens in the script viewer, which asks the server for it.
class _PromptFileSource extends StatelessWidget {
  const _PromptFileSource({required this.address, this.workspacePath});

  final String address;
  final String? workspacePath;

  @override
  Widget build(BuildContext context) {
    final workspace = workspacePath;
    final canOpen = workspace != null &&
        workspace.isNotEmpty &&
        isScriptFileReference(address) &&
        maybeScriptApiService(context) != null;
    final open = canOpen
        ? () => ScriptViewerScreen.open(
              context,
              workspace: workspace,
              scriptRef: address,
              isPromptFile: true,
            )
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SourceText(
          text: address,
          onTap: open,
          tooltip: open == null ? null : AppTooltips.monitor.openPromptFile,
        ),
        if (open != null) ...[
          const SizedBox(height: 4),
          OutlinedButton.icon(
            key: PipelineMonitorScreen.sourceOpenScriptKey,
            icon: const Icon(Icons.code),
            label: const Text('Open prompt file'),
            onPressed: open,
          ),
        ],
      ],
    );
  }
}

class _SourceLink extends StatelessWidget {
  const _SourceLink({required this.relativePath, this.workspacePath});

  final String relativePath;
  final String? workspacePath;

  String get _absolutePath {
    // An absolute path, or a first-party pack address (`platform:<pack>/...`)
    // that names no file under the workspace.
    if (relativePath.startsWith('/') || relativePath.startsWith('platform:')) {
      return relativePath;
    }
    final root = workspacePath;
    if (root == null || root.isEmpty) {
      return relativePath;
    }
    final trimmed = root.endsWith('/') ? root.substring(0, root.length - 1) : root;
    return '$trimmed/$relativePath';
  }

  Future<void> _openInEditor() async {
    final abs = _absolutePath;
    if (!abs.startsWith('/')) {
      return;
    }
    final uri = Uri.parse('vscode://file$abs');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    } catch (_) {
      // Best-effort: platforms without a registered vscode:// handler fall
      // back to the copy-to-clipboard action.
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SourceText(
      text: _absolutePath,
      onTap: _openInEditor,
      tooltip: AppTooltips.monitor.openInEditor,
    );
  }
}

// A source's address with a copy button; a link when [onTap] opens it.
class _SourceText extends StatelessWidget {
  const _SourceText({required this.text, this.onTap, this.tooltip});

  final String text;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final isLink = onTap != null;
    final link = InkWell(
      key: PipelineMonitorScreen.sourceLinkKey,
      onTap: onTap,
      child: Text(
        text,
        style: AppTypeScale.identifier.copyWith(
          // accent: a link to the source file (permitted accent use).
          color: isLink ? context.tokens.colors.accentText : null,
          decoration: isLink ? TextDecoration.underline : null,
        ),
      ),
    );
    final message = tooltip;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: message == null ? link : Tooltip(message: message, child: link),
        ),
        IconButton(
          key: PipelineMonitorScreen.sourceCopyButtonKey,
          icon: const Icon(Icons.copy, size: 16),
          tooltip: AppTooltips.monitor.copyPath,
          visualDensity: VisualDensity.compact,
          onPressed: () => Clipboard.setData(ClipboardData(text: text)),
        ),
      ],
    );
  }
}

// REQ-UI-036 AC-003: a single resolved-input parameter. Small values render
// inline; large values collapse to a truncated preview with a click-to-expand
// affordance and a "view raw" action.
class MonitorResolvedInputTile extends StatefulWidget {
  const MonitorResolvedInputTile({
    super.key,
    required this.name,
    required this.value,
  });

  final String name;
  final String value;

  // Inline char budget above which the value collapses by default.
  static const _inlineBudget = 200;

  @override
  State<MonitorResolvedInputTile> createState() =>
      _MonitorResolvedInputTileState();
}

class _MonitorResolvedInputTileState extends State<MonitorResolvedInputTile> {
  bool _expanded = false;

  bool get _isLarge =>
      widget.value.length > MonitorResolvedInputTile._inlineBudget;

  void _viewRaw() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.name),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              widget.value,
              style: AppTypeScale.code.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
          ),
        ),
        actions: [
          Tooltip(
            message: AppTooltips.monitor.closeDialog,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final displayValue = (_isLarge && !_expanded)
        ? '${widget.value.substring(0, MonitorResolvedInputTile._inlineBudget)}…'
        : widget.value;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.name,
            style:
                theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.xs),
          MonitorOutputBox(
            child: SelectableText(
              displayValue,
              style: AppTypeScale.code.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
          ),
          if (_isLarge)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Tooltip(
                  message: AppTooltips.monitor.expandValue(_expanded),
                  child: TextButton(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    child: Text(_expanded ? 'Collapse' : 'Expand'),
                  ),
                ),
                Tooltip(
                  message: AppTooltips.monitor.viewRawValue,
                  child: TextButton(
                    onPressed: _viewRaw,
                    child: const Text('View raw'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
