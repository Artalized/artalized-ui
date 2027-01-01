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

import '../../models/node_run_detail.dart';
import 'monitor_detail_sections.dart';
import '../../theme/app_tokens.dart';

// REQ-UI-083 AC-002: the inspector's Inputs tab -- the existing REQ-UI-036
// Resolved Inputs sub-section (unchanged key, unchanged gating: it renders
// only once the node has started and has resolved inputs) moved here from
// the former single-pane detail view.
class InspectorInputsTab extends StatelessWidget {
  const InspectorInputsTab({super.key, required this.detail});

  final NodeRunDetail? detail;

  @override
  Widget build(BuildContext context) {
    final resolvedInputs = detail?.resolvedInputs ?? const {};
    if (resolvedInputs.isEmpty) {
      return const Center(
        child: Text('not resolved (node did not run)'),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: MonitorDetailSections.buildResolvedInputsSection(
        context,
        detail!,
      ),
    );
  }
}
