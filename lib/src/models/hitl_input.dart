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

// Input descriptors returned by `pipeline.scan_inputs` (REQ-SERVER-019) and
// consumed by the Pipeline Launcher screen (REQ-UI-034).

enum InputType {
  text,
  choice,
  number,
  boolean,
  // A branch name. Rendered as a type-to-filter picker populated from the
  // workspace's local branches (`branches.list`); falls back to free text.
  branch,
  unknown;

  static InputType fromWire(String? value) => switch (value) {
        'text' => InputType.text,
        'choice' => InputType.choice,
        'number' => InputType.number,
        'boolean' => InputType.boolean,
        'branch' => InputType.branch,
        _ => InputType.unknown,
      };
}

@immutable
class InputDescriptor {
  const InputDescriptor({
    required this.inputId,
    required this.label,
    required this.type,
    this.isDynamic = false,
    this.isRequired = false,
    this.choices = const [],
    this.defaultValue,
    this.min,
    this.max,
  });

  final String inputId;
  final String label;
  final InputType type;

  // true → informational row only; no input control rendered (AC-003).
  final bool isDynamic;
  final bool isRequired;
  final List<String> choices;

  // Declared default value, present only when the input declares a `default`
  // (the server omits the wire key otherwise). The launcher preselects it so a
  // choice whose default is one of its values does not show a redundant skip
  // entry alongside an identical explicit pick (bug-003).
  final String? defaultValue;

  // Optional range bounds for number inputs (AC-009).
  final double? min;
  final double? max;

  // True when this input declares a default the launcher should preselect.
  bool get hasDefault => defaultValue != null;

  factory InputDescriptor.fromJson(Map<String, dynamic> json) {
    final rawChoices = json['choices'] as List<dynamic>?;
    final rawDefault = json['default'];
    return InputDescriptor(
      inputId: json['input_id'] as String,
      label: json['label'] as String,
      type: InputType.fromWire(json['type'] as String?),
      isDynamic: json['dynamic'] as bool? ?? false,
      isRequired: json['required'] as bool? ?? false,
      choices: rawChoices == null
          ? const []
          : rawChoices.map((c) => c as String).toList(growable: false),
      defaultValue: rawDefault?.toString(),
      min: (json['min'] as num?)?.toDouble(),
      max: (json['max'] as num?)?.toDouble(),
    );
  }
}
