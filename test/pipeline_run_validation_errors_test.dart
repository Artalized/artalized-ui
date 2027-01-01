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

import 'package:flutter_test/flutter_test.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';

Map<String, dynamic> _runJson(
  Object? validationErrors, {
  bool include = true,
}) => {
  'id': 'run-1',
  'run_number': 1,
  'branch_name': 'main',
  'status': 'failed',
  'start_timestamp': '2026-11-20T10:00:00Z',
  'failure_kind': 'configuration_error',
  if (include) 'validation_errors': validationErrors,
};

void main() {
  test('reads each reason and remedy off the wire', () {
    final run = PipelineRun.fromJson(
      _runJson([
        {'reason': 'model x is unknown', 'remedy': 'use haiku'},
        {'reason': 'build out of range', 'remedy': 'redeploy'},
      ]),
    );

    expect(run.validationErrors, const [
      StartupValidationError(reason: 'model x is unknown', remedy: 'use haiku'),
      StartupValidationError(reason: 'build out of range', remedy: 'redeploy'),
    ]);
  });

  test('a run without the field, or with null, has no validation errors', () {
    expect(
      PipelineRun.fromJson(_runJson(null, include: false)).validationErrors,
      isEmpty,
    );
    expect(PipelineRun.fromJson(_runJson(null)).validationErrors, isEmpty);
  });

  test('a malformed entry is skipped without failing the run', () {
    final run = PipelineRun.fromJson(
      _runJson([
        'not an object',
        {'reason': 'only a reason'},
        {'reason': 'kept', 'remedy': 'fix it'},
      ]),
    );

    expect(run.validationErrors, const [
      StartupValidationError(reason: 'kept', remedy: 'fix it'),
    ]);
  });
}
