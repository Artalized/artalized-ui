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

// Reads the canonical demo scenario YAMLs directly from disk and parses them
// with `package:yaml` into the shipped `TestCase`/`TestStep` model. This is the
// single source of truth shared with the REQ-PIPELINE-044 server-API runner
// (`demo/run_tests.py`), which reads the same files: adding or changing a
// scenario requires no UI-only copy.

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:yaml/yaml.dart';
import '../../test/support/platform_corpus.dart';

/// A parsed scenario plus its on-disk path (for failure messages).
class LoadedScenario {
  const LoadedScenario({required this.path, required this.testCase});

  final String path;
  final TestCase testCase;
}

/// Directory holding the canonical development-pipeline scenarios in the
/// platform corpus (test/support/platform_corpus.dart). The same files drive
/// the platform's `demo/run_tests.py`.
String get developmentScenarioDir =>
    platformCorpusPath('demo/pipelines/development/tests');

/// Resolves the absolute path of a development scenario by filename stem.
String developmentScenarioPath(String stem) =>
    '$developmentScenarioDir/$stem.yaml';

/// Loads and parses a single scenario YAML into a [TestCase].
///
/// Throws [FileSystemException] when the file is missing — a missing canonical
/// scenario is a hard error, never a silent skip, so the single-source contract
/// (AC-003) cannot drift unnoticed.
LoadedScenario loadScenario(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw FileSystemException(
      'Scenario YAML not found — the canonical demo scenario is required',
      path,
    );
  }
  final raw = file.readAsStringSync();
  final doc = loadYaml(raw);
  if (doc is! YamlMap) {
    throw FormatException('Scenario root is not a YAML map', path);
  }
  // Convert the YamlMap tree to plain Dart maps/lists so the shipped
  // TestCase.fromJson (which expects Map<String, dynamic>) parses it without a
  // bespoke YAML adapter.
  final json = _toPlainJson(doc) as Map<String, dynamic>;
  return LoadedScenario(path: path, testCase: TestCase.fromJson(json));
}

/// Loads the three canonical development scenarios by stem, in order.
List<LoadedScenario> loadDevelopmentScenarios() => const [
      'happy_path',
      'review_reject',
      'validation_fail',
    ].map((stem) => loadScenario(developmentScenarioPath(stem))).toList();

Object? _toPlainJson(Object? node) {
  if (node is YamlMap) {
    return node.map(
      (key, value) => MapEntry(key.toString(), _toPlainJson(value)),
    );
  }
  if (node is YamlList) {
    return node.map(_toPlainJson).toList();
  }
  return node;
}
