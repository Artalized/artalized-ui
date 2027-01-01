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

import 'package:flutter/material.dart';

import '../copy/status_labels.dart';
import '../models/dag_snapshot.dart';
import '../theme/app_tokens.dart';

/// REQ-UI-097 AC-008: a round status marker that never conveys state by
/// colour alone -- the state's own icon sits inside the status-coloured
/// circle, and the state word is its tooltip and semantic label.
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.state, this.size = 16});

  final DagNodeState state;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final label = nodeStateLabel(state);
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        excludeSemantics: true,
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tokens.status.forState(state),
            shape: BoxShape.circle,
            border: Border.all(color: tokens.colors.chrome, width: 1.5),
          ),
          child: Icon(
            tokens.status.iconForState(state),
            size: size * 0.625,
            color: tokens.colors.chrome,
          ),
        ),
      ),
    );
  }
}
