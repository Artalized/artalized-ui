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
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:artalized_ui/src/models/incident.dart';

// REQ-CLI-035: the supervision fields the real server sends, captured verbatim
// from its own handlers by
// `server/tests/test_api.py::test_supervision_wire_fixture_matches_real_wire`
// (which fails if the fixture drifts from the wire; regenerate with
// `REGENERATE_UI_FIXTURES=1`). The client model reads the incident field, and
// the fixture carries every field the public API documents, so a fake that
// drops one fails here.
Map<String, dynamic> _fixture() {
  final file = File('integration_test/fixtures/supervision_wire.json');
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  test('the incident model reads budget_consumed from the real wire', () {
    final incidents =
        (_fixture()['incidents_list'] as Map<String, dynamic>)['incidents']
            as List<dynamic>;
    final incident = Incident.fromJson(incidents.first as Map<String, dynamic>);

    expect(incident.budgetConsumed, 1234);
    expect(incident.attempts, 2);
  });

  test('an incident whose budget was never measured reads null', () {
    final incidents =
        (_fixture()['incidents_list'] as Map<String, dynamic>)['incidents']
            as List<dynamic>;
    final unmeasured = <String, dynamic>{
      ...(incidents.first as Map<String, dynamic>),
      'budget_consumed': null,
    };

    expect(Incident.fromJson(unmeasured).budgetConsumed, isNull);
  });

  test('the fixture carries every documented supervision field', () {
    final fixture = _fixture();
    final run =
        (fixture['runs_get'] as Map<String, dynamic>)['run']
            as Map<String, dynamic>;
    final chunk = fixture['hitl_get_chunk'] as Map<String, dynamic>;
    final turns =
        (fixture['hitl_history'] as Map<String, dynamic>)['turns']
            as List<dynamic>;

    expect(
      (run['watchdog'] as Map<String, dynamic>).keys,
      containsAll(['enabled', 'active', 'inactive_reason']),
    );
    for (final nodeRun in run['node_runs'] as List<dynamic>) {
      expect(
        (nodeRun as Map<String, dynamic>).containsKey('last_output_at'),
        isTrue,
      );
    }
    expect(chunk.keys, containsAll(['created_at', 'reprompt']));
    for (final turn in turns) {
      expect(
        (turn as Map<String, dynamic>).keys,
        containsAll(['created_at', 'reprompt']),
      );
    }
  });
}
