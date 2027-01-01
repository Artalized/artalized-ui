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

import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart';

import 'workbench_run_fakes.dart';

/// One pipeline with 22 finished runs, served as two pages of 20 and 2.
class PagedOverviewApi extends FakeOverviewApi {
  PagedOverviewApi() : super(pipelines: [fixturePipeline('alpha')]);

  final requestedPages = <int>[];

  @override
  Future<TerminalRunsPage> listTerminalRuns(
    Pipeline pipeline, {
    int page = 0,
  }) async {
    requestedPages.add(page);
    return TerminalRunsPage([
      for (
        var number = 22 - page * 20;
        number > 0 && number > 2 - page * 20;
        number--
      )
        RunningRunSummary(
          pipelineId: pipeline.id,
          run: fixtureRun(
            'run-$number',
            number,
            'completed',
            '2026-01-01T00:${'$number'.padLeft(2, '0')}:00Z',
          ),
        ),
    ], hasMore: page == 0);
  }
}
