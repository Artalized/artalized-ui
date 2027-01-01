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

import 'package:flutter/foundation.dart';

// REQ-UI-134: the documents of the platform's failed-run helper
// (`artalized:pipelines/run-fix-helper.yaml`, started by `runs.fix`). The
// client only reads them; every remedy is proposed and applied by that
// pipeline.

/// The pipeline the server starts for `runs.fix`. A project whose pipeline list
/// holds it has the helper available.
const String runFixHelperPipelineConfig =
    'artalized:pipelines/run-fix-helper.yaml';

/// The one remedy a proposal carries.
@immutable
sealed class RunFixRemedy {
  const RunFixRemedy({required this.summary});

  final String summary;

  /// Whether everything approving this remedy would do can be shown. An
  /// incomplete remedy is never offered for approval.
  bool get isComplete;

  static RunFixRemedy fromJson(
    Map<String, dynamic> json, {
    required String proposedContent,
  }) {
    final summary = _text(json['summary']);
    final inputs = json['inputs'];
    return switch (json['kind']) {
      'diff' => RunFixDiffRemedy(
        summary: summary,
        file: _text(json['file']),
        diff: _text(json['diff']),
        proposedContent: proposedContent,
      ),
      'inputs' => RunFixInputsRemedy(
        summary: summary,
        inputs: inputs is Map<String, dynamic> ? inputs : const {},
      ),
      'grant' => RunFixGrantRemedy(
        summary: summary,
        capability: _text(json['capability']),
        pack: _text(json['pack']),
        command: _text(json['command']),
      ),
      final kind => RunFixUnknownRemedy(summary: summary, kind: '$kind'),
    };
  }
}

/// A change to one workspace file.
class RunFixDiffRemedy extends RunFixRemedy {
  const RunFixDiffRemedy({
    required super.summary,
    required this.file,
    required this.diff,
    required this.proposedContent,
  });

  final String file;
  final String diff;

  /// The file's whole text after the change: what approving writes, and what
  /// the person edits. Empty on a run result, which no longer carries it.
  final String proposedContent;

  @override
  bool get isComplete => file.isNotEmpty && diff.trim().isNotEmpty;
}

/// Input values that would have worked, for a new run.
class RunFixInputsRemedy extends RunFixRemedy {
  const RunFixInputsRemedy({required super.summary, required this.inputs});

  final Map<String, dynamic> inputs;

  @override
  bool get isComplete => inputs.isNotEmpty;
}

/// A capability the owner grants to a pack with [command].
class RunFixGrantRemedy extends RunFixRemedy {
  const RunFixGrantRemedy({
    required super.summary,
    required this.capability,
    required this.pack,
    required this.command,
  });

  final String capability;
  final String pack;
  final String command;

  @override
  bool get isComplete =>
      capability.isNotEmpty && pack.isNotEmpty && command.isNotEmpty;
}

/// A remedy kind this client does not know, from a newer server.
class RunFixUnknownRemedy extends RunFixRemedy {
  const RunFixUnknownRemedy({required super.summary, required this.kind});

  final String kind;

  @override
  bool get isComplete => false;
}

/// What the server offers once the remedy is applied.
@immutable
sealed class RunFixFollowup {
  const RunFixFollowup();

  static RunFixFollowup? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final inputs = json['inputs'];
    return switch (json['kind']) {
      'continue' => RunFixContinue(
        expectedDifference: _text(json['expected_difference']),
      ),
      'new_trigger' => RunFixNewTrigger(
        pipelineConfig: _text(json['pipeline']),
        inputs: inputs is Map<String, dynamic> ? inputs : const {},
      ),
      _ => null,
    };
  }
}

/// The failed run can continue, reusing its completed nodes.
class RunFixContinue extends RunFixFollowup {
  const RunFixContinue({required this.expectedDifference});

  /// The file the applied fix changed since the run ended.
  final String expectedDifference;
}

/// A continuation would inherit what was wrong, so a new run is needed.
class RunFixNewTrigger extends RunFixFollowup {
  const RunFixNewTrigger({required this.pipelineConfig, required this.inputs});

  final String pipelineConfig;
  final Map<String, dynamic> inputs;
}

/// The helper's proposal, or its result once the gate was approved.
@immutable
class RunFixDocument {
  const RunFixDocument({
    required this.isFixProposed,
    required this.cause,
    this.remedy,
    this.followup,
    this.applied = false,
    this.file = '',
    this.edited = false,
  });

  /// True for the `fix_proposed` label; false for `explanation_only`.
  final bool isFixProposed;

  /// The plain-language cause.
  final String cause;
  final RunFixRemedy? remedy;
  final RunFixFollowup? followup;

  /// Result only: whether a file was written, and which.
  final bool applied;
  final String file;

  /// Whether the proposal carries the person's own edit.
  final bool edited;

  /// Approve is offered only when the cause and the whole remedy are on screen.
  bool get canApprove =>
      isFixProposed && cause.trim().isNotEmpty && (remedy?.isComplete ?? false);

  /// The proposal a review gate shows, from its `in_band_output`; null when it
  /// cannot be read.
  static RunFixDocument? parseProposal(Object? inBandOutput) =>
      _parse(inBandOutput, 'proposal');

  /// The result of a completed helper run, from the run's `result`; null when
  /// it cannot be read.
  static RunFixDocument? parseResult(Object? runResult) =>
      _parse(runResult, 'result');

  // A gate and a run result carry the producing node's outputs object, so the
  // document is JSON text one level down: `{"<output>": "<document>"}`.
  static RunFixDocument? _parse(Object? source, String output) {
    final outputs = _jsonObject(source);
    if (outputs == null) return null;
    final document = outputs.containsKey(output)
        ? _jsonObject(outputs[output])
        : outputs;
    if (document == null) return null;
    final label = document['label'];
    if (label != 'fix_proposed' && label != 'explanation_only') return null;
    final remedy = document['remedy'];
    return RunFixDocument(
      isFixProposed: label == 'fix_proposed',
      cause: _text(document['cause']),
      remedy: remedy is Map<String, dynamic>
          ? RunFixRemedy.fromJson(
              remedy,
              proposedContent: _text(document['proposed_content']),
            )
          : null,
      followup: RunFixFollowup.fromJson(document['followup']),
      applied: document['applied'] == true,
      file: _text(document['file']),
      edited: document['edited'] == true,
    );
  }
}

/// An input value as the launcher would show it: text as it is, anything else
/// as JSON.
String runFixInputText(Object? value) =>
    value is String ? value : jsonEncode(value);

String _text(Object? value) => value is String ? value : '';

Map<String, dynamic>? _jsonObject(Object? source) {
  Object? decoded = source;
  if (source is String) {
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      decoded = null;
    }
  }
  return decoded is Map<String, dynamic> ? decoded : null;
}
