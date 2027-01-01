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

import 'package:flutter/foundation.dart';

/// Summary of a test case returned by `pipeline.test.list`.
@immutable
class TestCaseSummary {
  const TestCaseSummary({
    required this.filename,
    required this.name,
    required this.description,
  });

  final String filename;
  final String name;
  final String description;

  factory TestCaseSummary.fromJson(Map<String, dynamic> json) {
    return TestCaseSummary(
      filename: json['filename'] as String,
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
    );
  }
}

/// Full test case definition returned by `pipeline.test.read`.
@immutable
class TestCase {
  const TestCase({
    required this.name,
    required this.description,
    required this.agent,
    required this.steps,
  });

  final String name;
  final String description;

  /// Either `mock` (default) or `real`.
  final String agent;

  final List<TestStep> steps;

  factory TestCase.fromJson(Map<String, dynamic> json) {
    final rawSteps = json['steps'] as List<dynamic>? ?? [];
    return TestCase(
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      agent: json['agent'] as String? ?? 'mock',
      steps: rawSteps
          .whereType<Map<String, dynamic>>()
          .map(TestStep.fromJson)
          .toList(),
    );
  }
}

/// A single step in a test case.
sealed class TestStep {
  const TestStep();

  factory TestStep.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('trigger')) {
      final triggerData = json['trigger'];
      final inputs = triggerData is Map<String, dynamic>
          ? (triggerData['inputs'] as Map<String, dynamic>? ?? {})
              .map((k, v) => MapEntry(k, v.toString()))
          : <String, String>{};
      return TriggerStep(inputs: inputs);
    }
    if (json.containsKey('wait_state')) {
      final d = json['wait_state'] as Map<String, dynamic>;
      return WaitStateStep(
        node: d['node'] as String,
        state: d['state'] as String,
        timeoutSeconds: d['timeout_s'] as int? ?? 30,
      );
    }
    if (json.containsKey('hitl_send')) {
      final d = json['hitl_send'] as Map<String, dynamic>;
      return HitlSendStep(
        node: d['node'] as String,
        message: d['message'] as String,
      );
    }
    if (json.containsKey('hitl_accept')) {
      final d = json['hitl_accept'] as Map<String, dynamic>;
      return HitlAcceptStep(node: d['node'] as String);
    }
    if (json.containsKey('hitl_choice')) {
      final d = json['hitl_choice'] as Map<String, dynamic>;
      return HitlChoiceStep(
        node: d['node'] as String,
        choice: d['choice'] as String,
      );
    }
    if (json.containsKey('assert_output')) {
      final d = json['assert_output'] as Map<String, dynamic>;
      final rawContains = d['contains'];
      final List<String> containsList;
      if (rawContains is String) {
        containsList = [rawContains];
      } else if (rawContains is List) {
        containsList = rawContains.map((e) => e.toString()).toList();
      } else {
        containsList = [];
      }
      return AssertOutputStep(
        node: d['node'] as String,
        contains: containsList,
      );
    }
    if (json.containsKey('assert_state')) {
      final d = json['assert_state'] as Map<String, dynamic>;
      return AssertStateStep(
        node: d['node'] as String,
        state: d['state'] as String,
      );
    }
    if (json.containsKey('assert_variable')) {
      final d = json['assert_variable'] as Map<String, dynamic>;
      return AssertVariableStep(
        node: d['node'] as String,
        key: d['key'] as String,
        value: d['value'] as String,
      );
    }
    if (json.containsKey('wait_run_state')) {
      final d = json['wait_run_state'] as Map<String, dynamic>;
      return WaitRunStateStep(
        state: d['state'] as String,
        timeoutSeconds: d['timeout_s'] as int? ?? 60,
      );
    }
    return UnknownStep(raw: json);
  }

  /// Human-readable label for display in the results panel.
  String get label;
}

@immutable
class TriggerStep extends TestStep {
  const TriggerStep({this.inputs = const {}});
  final Map<String, String> inputs;

  @override
  String get label => 'trigger';
}

@immutable
class WaitStateStep extends TestStep {
  const WaitStateStep({
    required this.node,
    required this.state,
    required this.timeoutSeconds,
  });
  final String node;
  final String state;
  final int timeoutSeconds;

  @override
  String get label => 'wait_state: $node → $state';
}

@immutable
class HitlSendStep extends TestStep {
  const HitlSendStep({required this.node, required this.message});
  final String node;
  final String message;

  @override
  String get label => 'hitl_send: $node';
}

@immutable
class HitlAcceptStep extends TestStep {
  const HitlAcceptStep({required this.node});
  final String node;

  @override
  String get label => 'hitl_accept: $node';
}

@immutable
class HitlChoiceStep extends TestStep {
  const HitlChoiceStep({required this.node, required this.choice});
  final String node;
  final String choice;

  @override
  String get label => 'hitl_choice: $node → $choice';
}

@immutable
class AssertOutputStep extends TestStep {
  const AssertOutputStep({required this.node, required this.contains});
  final String node;
  final List<String> contains;

  @override
  String get label => 'assert_output: $node';
}

@immutable
class AssertStateStep extends TestStep {
  const AssertStateStep({required this.node, required this.state});
  final String node;
  final String state;

  @override
  String get label => 'assert_state: $node → $state';
}

@immutable
class AssertVariableStep extends TestStep {
  const AssertVariableStep({
    required this.node,
    required this.key,
    required this.value,
  });
  final String node;
  final String key;
  final String value;

  @override
  String get label => 'assert_variable: $node.$key';
}

@immutable
class WaitRunStateStep extends TestStep {
  const WaitRunStateStep({required this.state, this.timeoutSeconds = 60});
  final String state;
  final int timeoutSeconds;

  @override
  String get label => 'wait_run_state: $state';
}

@immutable
class UnknownStep extends TestStep {
  const UnknownStep({required this.raw});
  final Map<String, dynamic> raw;

  @override
  String get label => 'unknown: ${raw.keys.join(",")}';
}

/// Status of a single step in the live results panel (AC-004).
enum TestStepStatus { pending, running, pass, fail, skipped }

/// Live result for a single test step.
@immutable
class TestStepResult {
  const TestStepResult({
    required this.step,
    required this.status,
    this.failureReason,
  });

  final TestStep step;
  final TestStepStatus status;
  final String? failureReason;

  TestStepResult copyWith({
    TestStepStatus? status,
    String? failureReason,
  }) {
    return TestStepResult(
      step: step,
      status: status ?? this.status,
      failureReason: failureReason ?? this.failureReason,
    );
  }
}
