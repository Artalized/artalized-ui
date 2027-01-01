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
import 'package:flutter/services.dart';

import '../../theme/app_tokens.dart';
import 'audit_widgets.dart';

// REQ-UI-138 / REQ-PIPELINE-109: the cap and the approve button of a plan that
// spends tokens, shared by the deep audit plan and the patch plan.

/// The cap a person sets on a plan. It follows the plan's [estimate] until the
/// person types one, and it can only be lowered.
class SpendingCap {
  SpendingCap(this._estimate) : field = TextEditingController(text: '$_estimate');

  final TextEditingController field;
  int _estimate;
  bool _wasEdited = false;

  int? get tokens => int.tryParse(field.text);

  int get estimate => _estimate;

  /// A cap above what the kept entries may spend is brought down to it, so
  /// dropping an entry never leaves its tokens approved.
  set estimate(int estimate) {
    _estimate = estimate;
    if ((tokens ?? 0) > estimate) _wasEdited = false;
    if (!_wasEdited) field.text = '$estimate';
  }

  void markEdited() => _wasEdited = true;

  /// Why the typed cap cannot be approved; null when it can.
  String? get problem {
    final cap = tokens;
    final String? problem;
    if (cap == null || cap < 1) {
      problem = 'Enter a cap of at least 1 token.';
    } else if (cap > _estimate) {
      problem =
          'The cap can only be lowered: at most ${formatTokens(_estimate)}.';
    } else {
      problem = null;
    }
    return problem;
  }

  void dispose() => field.dispose();
}

/// The cap field and the approve button.
class SpendingApproval extends StatelessWidget {
  const SpendingApproval({
    super.key,
    required this.cap,
    required this.caption,
    required this.blockedReason,
    required this.isBusy,
    required this.onCapChanged,
    required this.onApprove,
    required this.capFieldKey,
    required this.approveKey,
    required this.blockedKey,
  });

  final SpendingCap cap;

  /// What the cap covers and when it can be exceeded.
  final String caption;

  /// Why the plan cannot be approved as it stands; null when it can.
  final String? blockedReason;
  final bool isBusy;
  final VoidCallback onCapChanged;
  final VoidCallback onApprove;
  final Key capFieldKey;
  final Key approveKey;
  final Key blockedKey;

  @override
  Widget build(BuildContext context) {
    final tokens = cap.tokens;
    final reason = blockedReason;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: AppSpacing.sidebarWidth,
          child: TextField(
            key: capFieldKey,
            controller: cap.field,
            enabled: !isBusy,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Spending cap in tokens',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              cap.markEdited();
              onCapChanged();
            },
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        AuditCaption(caption),
        const SizedBox(height: AppSpacing.md),
        FilledButton(
          key: approveKey,
          onPressed: isBusy || reason != null ? null : onApprove,
          child: Text(
            tokens == null || reason != null
                ? 'Approve and start'
                : 'Approve with a cap of ${formatTokens(tokens)}',
          ),
        ),
        if (reason != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              reason,
              key: blockedKey,
              style: TextStyle(color: context.tokens.status.failedText),
            ),
          ),
      ],
    );
  }
}
