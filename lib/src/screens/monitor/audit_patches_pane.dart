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

import '../../models/audit_patch.dart';
import '../../monitor/pipeline_audit/audit_patch_card.dart';
import '../../monitor/pipeline_audit/deep_audit_screen.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../theme/app_tokens.dart';

// REQ-PIPELINE-109: the run monitor's "Audit patches" pane: the patches of deep
// audit findings that rest on an execution of the selected run, newest first.
class AuditPatchesPane extends StatelessWidget {
  const AuditPatchesPane({
    super.key,
    required this.controller,
    required this.service,
    required this.pipelineName,
    this.onOpenRun,
  });

  final PipelineMonitorController controller;
  final Object service;
  final String pipelineName;
  final ValueChanged<String>? onOpenRun;

  static const paneId = 'audit-patches';
  static const listKey = Key('audit-patches-list');
  static Key openDeepAuditKey(String deepAuditId) =>
      Key('audit-patches-open-deep-audit-$deepAuditId');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final patches = controller.runAuditPatches.reversed;
      final deepAuditIds = {for (final patch in patches) patch.deepAuditId};
      return ListView(
        key: listKey,
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          for (final deepAuditId in deepAuditIds) ...[
            for (final patch in patches)
              if (patch.deepAuditId == deepAuditId) _buildPatch(patch),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: openDeepAuditKey(deepAuditId),
                onPressed: () => unawaited(
                  openDeepAudit(
                    context,
                    service,
                    deepAuditId,
                    pipelineName: pipelineName,
                  ),
                ),
                child: const Text('Open the deep audit'),
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget _buildPatch(AuditPatch patch) => AuditPatchCard(
    key: AuditPatchCard.cardKey(patch.id),
    patch: patch,
    source: service,
    onOpenRun: onOpenRun,
  );
}
