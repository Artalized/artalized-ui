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

import 'package:flutter/widgets.dart';

/// Widget keys shared by `PipelinesTable` and the `ProjectOverviewTab` that
/// hosts it. Kept in a neutral module so the table never imports the tab
/// that imports it; `ProjectOverviewTab` re-exposes them under its own name.
abstract final class PipelineOverviewKeys {
  static const sortToggle = Key('pipeline-overview-sort-toggle');
  static const availableList = Key('pipeline-overview-available-list');
  static const availableTile = Key('pipeline-overview-available-tile');
  static const runPipeline = Key('pipeline-overview-run-pipeline');
  static const emptyAvailable = Key('pipeline-overview-available-empty');
  static const filterField = Key('pipeline-overview-filter');
  static Key lastRunCell(String pipelineId) =>
      Key('pipeline-overview-last-run-$pipelineId');
}
