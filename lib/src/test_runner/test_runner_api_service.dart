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

import 'test_case_model.dart';

/// Service interface for the pipeline test runner (REQ-PLATFORM-018 AC-006).
///
/// Retrieves test case metadata from the server using the
/// `pipeline.test.list` and `pipeline.test.read` WebSocket commands.
abstract class TestRunnerApiService {
  /// Returns a summary list of all test cases for [pipelineId].
  Future<List<TestCaseSummary>> listTestCases(String pipelineId);

  /// Returns the full test case definition for [caseName] under [pipelineId].
  Future<TestCase> readTestCase(String pipelineId, String caseName);
}

class TestRunnerApiException implements Exception {
  TestRunnerApiException(this.message);

  final String message;

  @override
  String toString() => 'TestRunnerApiException: $message';
}
