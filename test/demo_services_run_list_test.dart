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

import 'package:artalized_ui/src/connection/live_connection.dart';
import 'package:artalized_ui/src/demo/demo_connection_simulator.dart';
import 'package:artalized_ui/src/demo/demo_services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Demo Sandbox serves its run history in two pages', () async {
    final api = DemoPipelineOverviewApiService();
    addTearDown(api.dispose);
    await api.initialize('demo-project-sandbox');
    final pipeline = (await api.listPipelines()).firstWhere(
      (p) => p.id == 'demo-sandbox-hello',
    );

    final first = await api.listTerminalRuns(pipeline);
    final second = await api.listTerminalRuns(pipeline, page: 1);

    expect((first.runs.length, first.hasMore), (20, true));
    expect((second.runs.length, second.hasMore), (2, false));
  });

  test('simulating a connection failure drops the run lists too', () async {
    final api = DemoPipelineOverviewApiService();
    addTearDown(api.dispose);
    final states = <LiveConnectionState>[];
    final subscription = api.connectionStates.listen(states.add);
    addTearDown(subscription.cancel);
    final simulator = DemoConnectionSimulator(DemoHttpClient());

    simulator.toggle();
    simulator.toggle();
    await pumpEventQueue();

    expect(states, [
      LiveConnectionState.disconnected,
      LiveConnectionState.connected,
    ]);
  });
}
