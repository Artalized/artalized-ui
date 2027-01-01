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

import '../../models/node_interaction_turn.dart';
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../copy/copy_format.dart';
import '../../theme/app_tokens.dart';
import '../../theme/token_palette.dart';
import 'tokens/token_swatch.dart';
import 'tokens/token_view.dart';

// REQ-PIPELINE-090 AC-006: the inspector's "Interactions" tab for an agent
// node -- the per-turn timeline of one invocation, read from the server's
// `runs.interactions` message (turn kind, tool name and per-turn usage are
// captured and persisted server-side, never derived here). The node's model
// hue comes from the run's `runs.usage` ledger through the same [TokenView]
// the Tokens tab uses, so the two surfaces colour a model identically.
class InspectorInteractionsTab extends StatefulWidget {
  const InspectorInteractionsTab({
    super.key,
    required this.service,
    required this.runId,
    required this.nodeId,
  });

  final PipelineMonitorApiService? service;
  final String? runId;
  final String nodeId;

  static const unavailableKey = Key('interactions-unavailable');
  static const emptyKey = Key('interactions-empty');
  static const errorKey = Key('interactions-error');
  static const timelineKey = Key('interactions-timeline');
  static const detailTableKey = Key('interactions-detail-table');
  static const legendKey = Key('interactions-legend');

  static Key turnKey(int turnIndex) => Key('interactions-turn-$turnIndex');

  @override
  State<InspectorInteractionsTab> createState() =>
      _InspectorInteractionsTabState();
}

class _Loaded {
  const _Loaded(this.interactions, this.model, this.hue);

  final NodeInteractions interactions;
  final String? model;
  final ModelHue hue;
}

class _InspectorInteractionsTabState extends State<InspectorInteractionsTab> {
  _Loaded? _loaded;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(InspectorInteractionsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nodeId != widget.nodeId || oldWidget.runId != widget.runId) {
      _loaded = null;
      _error = null;
      _load();
    }
  }

  Future<void> _load() async {
    final service = widget.service;
    final runId = widget.runId;
    if (service is! MonitorTokenEconomicsSource || runId == null) {
      return;
    }
    final source = service as MonitorTokenEconomicsSource;
    final requestedNode = widget.nodeId;
    try {
      // Sequential, not parallel: the service answers one request of each
      // type at a time.
      final interactions = await source.getNodeInteractions(
        runId,
        requestedNode,
      );
      final ledger = await source.getRunUsageLedger(runId);
      if (!mounted || requestedNode != widget.nodeId) {
        return;
      }
      final view = TokenView(ledger);
      final invocation = ledger.invocations
          .where(
            (i) =>
                i.nodeId == requestedNode &&
                (interactions.attempt == null ||
                    i.attempt == interactions.attempt),
          )
          .lastOrNull;
      setState(() {
        _loaded = _Loaded(
          interactions,
          invocation?.servedModel,
          view.hueFor(invocation?.servedModel ?? ''),
        );
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.service is! MonitorTokenEconomicsSource ||
        widget.runId == null) {
      return const Center(
        key: InspectorInteractionsTab.unavailableKey,
        child: Text('Interactions are not available from this server.'),
      );
    }
    final loaded = _loaded;
    if (loaded == null) {
      if (_error != null) {
        return Center(
          key: InspectorInteractionsTab.errorKey,
          child: Text('Interactions could not be loaded: $_error'),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    final turns = loaded.interactions.turns;
    if (turns.isEmpty) {
      return const Center(
        key: InspectorInteractionsTab.emptyKey,
        child: Text('No per-turn interactions were recorded for this node.'),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, loaded),
          const SizedBox(height: AppSpacing.md),
          _Timeline(turns: turns, hue: loaded.hue),
          const SizedBox(height: AppSpacing.md),
          _Legend(model: loaded.model ?? 'model', hue: loaded.hue),
          const SizedBox(height: AppSpacing.lg),
          _DetailTable(turns: turns, hue: loaded.hue),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, _Loaded loaded) {
    final colors = context.tokens.colors;
    final attempt = loaded.interactions.attempt;
    return Text(
      [
        widget.nodeId,
        if (attempt != null) 'attempt $attempt',
        if (loaded.model != null) loaded.model!,
        '${loaded.interactions.turns.length} turns',
      ].join(' · '),
      style: AppTypeScale.identifier.copyWith(color: colors.textMuted),
    );
  }
}

String _turnLabel(NodeInteractionTurn turn) {
  if (turn.kind == TurnKind.toolRoundTrip) {
    return turn.toolLabel;
  }
  return turn.promptSource == 'hitl_reply' ? 'Human reply' : 'Node prompt';
}

IconData _turnIcon(NodeInteractionTurn turn) =>
    turn.kind == TurnKind.toolRoundTrip ? Icons.build_outlined : Icons.person;

// One row per turn, in order: a marker (human prompt vs tool round trip), the
// label, and a bar of that turn's cache-read, cache-write and output tokens in
// the node model's hue, sized by flex against the largest turn.
class _Timeline extends StatelessWidget {
  const _Timeline({required this.turns, required this.hue});

  final List<NodeInteractionTurn> turns;
  final ModelHue hue;

  static const labelFlex = 3;
  static const barFlex = 7;

  int _barTotal(NodeInteractionTurn t) =>
      t.cacheReadTokens + t.cacheWriteTokens + t.outputTokens;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final largest = turns.map(_barTotal).fold(0, (a, b) => a > b ? a : b);
    return Column(
      key: InspectorInteractionsTab.timelineKey,
      children: [
        for (final turn in turns)
          Padding(
            key: InspectorInteractionsTab.turnKey(turn.turnIndex),
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Row(
              children: [
                Expanded(
                  flex: labelFlex,
                  child: Row(
                    children: [
                      Icon(
                        _turnIcon(turn),
                        size: AppSpacing.lg,
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Flexible(
                        child: Text(
                          _turnLabel(turn),
                          style: AppTypeScale.identifier.copyWith(
                            color: colors.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(flex: barFlex, child: _bar(turn, largest)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _bar(NodeInteractionTurn turn, int largest) {
    final total = _barTotal(turn);
    final remainder = largest - total;
    final segments = <(TokenKind, int)>[
      (TokenKind.cacheRead, turn.cacheReadTokens),
      (TokenKind.cacheWrite, turn.cacheWriteTokens),
      (TokenKind.output, turn.outputTokens),
    ];
    return SizedBox(
      height: AppSpacing.lg,
      child: Row(
        children: [
          Expanded(
            flex: total == 0 ? 1 : total,
            child: Container(
              decoration: BoxDecoration(borderRadius: AppRadius.badgeRadius),
              clipBehavior: Clip.antiAlias,
              child: Row(
                children: [
                  for (final (kind, tokens) in segments)
                    if (tokens > 0)
                      Expanded(
                        flex: tokens,
                        child: ColoredBox(
                          color: hue.shade(kind),
                          child: const SizedBox.expand(),
                        ),
                      ),
                ],
              ),
            ),
          ),
          if (remainder > 0) Spacer(flex: remainder),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.model, required this.hue});

  final String model;
  final ModelHue hue;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final muted = AppTypeScale.caption.copyWith(color: colors.textMuted);
    return Column(
      key: InspectorInteractionsTab.legendKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ModelShadeLegendRow(model: model, hue: hue),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.lg,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.person,
                  size: AppSpacing.lg,
                  color: colors.textMuted,
                ),
                const SizedBox(width: AppSpacing.xs),
                Text('human prompt', style: muted),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.build_outlined,
                  size: AppSpacing.lg,
                  color: colors.textMuted,
                ),
                const SizedBox(width: AppSpacing.xs),
                Text('tool round trip', style: muted),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _DetailTable extends StatelessWidget {
  const _DetailTable({required this.turns, required this.hue});

  final List<NodeInteractionTurn> turns;
  final ModelHue hue;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final header = AppTypeScale.sectionLabel.copyWith(color: colors.textMuted);
    Widget pad(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: child,
    );
    Widget headerCell(String text) =>
        pad(Text(columnHeaderLabel(text), style: header));
    Widget figure(TokenKind kind, int tokens) =>
        pad(SwatchedFigure(color: hue.shade(kind), tokens: tokens));
    return Table(
      key: InspectorInteractionsTab.detailTableKey,
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      defaultColumnWidth: const FlexColumnWidth(),
      columnWidths: const {0: FlexColumnWidth(0.5), 1: FlexColumnWidth(2)},
      children: [
        TableRow(
          children: [
            headerCell('#'),
            headerCell('Turn'),
            headerCell('Input'),
            headerCell('Output'),
            headerCell('Cache write'),
            headerCell('Cache read'),
          ],
        ),
        for (final turn in turns)
          TableRow(
            children: [
              pad(Text('${turn.turnIndex}', style: AppTypeScale.identifier)),
              pad(
                Text(
                  _turnLabel(turn),
                  style: AppTypeScale.identifier.copyWith(color: colors.text),
                ),
              ),
              figure(TokenKind.input, turn.inputTokens),
              figure(TokenKind.output, turn.outputTokens),
              figure(TokenKind.cacheWrite, turn.cacheWriteTokens),
              figure(TokenKind.cacheRead, turn.cacheReadTokens),
            ],
          ),
      ],
    );
  }
}
