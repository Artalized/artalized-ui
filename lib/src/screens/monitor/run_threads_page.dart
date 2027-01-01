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

import '../../chat/chat_indicator_controller.dart';
import '../../models/project.dart';
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import 'monitor_bottom_panel_panes.dart';

// REQ-UI-129 AC-002: the run's thread list as a full-screen page. At compact
// width the shell renders no bottom panel, so the run header's chat icon and
// the toggle-threads shortcut push this page instead -- the same
// `RunThreadsPane` the All threads pane hosts, the way the compact inspector
// is pushed as a page (REQ-UI-100). The page follows the monitor's selected
// run, DAG scope and thread list while it is open.
class RunThreadsPage extends StatelessWidget {
  const RunThreadsPage({
    super.key,
    required this.controller,
    required this.indicatorController,
    required this.project,
    required this.monitorService,
    required this.currentUserId,
  });

  final PipelineMonitorController controller;
  final ChatIndicatorController indicatorController;
  final Project project;
  final PipelineMonitorApiService monitorService;
  final String? currentUserId;

  static const pageKey = Key('run-threads-page');
  static const backKey = Key('run-threads-page-back');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: pageKey,
      appBar: AppBar(
        leading: BackButton(
          key: backKey,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('All threads'),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([controller, indicatorController]),
        builder: (context, _) {
          final run = controller.selectedRun;
          if (run == null) {
            return const SizedBox.shrink();
          }
          return RunThreadsPane(
            run: run,
            project: project,
            monitorService: monitorService,
            indicatorController: indicatorController,
            currentUserId: currentUserId,
            dag: controller.dag,
            onAnswer: controller.requestAnswer,
            variableScope:
                controller.isInSubPipeline ? controller.activeScope : null,
          );
        },
      ),
    );
  }
}
