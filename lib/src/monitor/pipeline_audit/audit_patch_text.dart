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

import '../../copy/copy_format.dart';
import '../pipeline_monitor_api_service.dart';
import 'audit_widgets.dart';

// REQ-PIPELINE-109: what the server says about patches, in plain words. A text
// that is not recognised is shown as the server wrote it.

/// What to say when the server refused or failed a patch request.
String auditPatchErrorText(Object error) {
  final code = error is PipelineMonitorApiException ? error.code : null;
  final message = error is PipelineMonitorApiException ? error.message : '';
  final String text;
  if (code == 'upgrade_in_progress') {
    text =
        'The server is being upgraded, so nothing was started or spent. '
        'Approve the plan again when the upgrade has ended.';
  } else if (message.contains('already has patch')) {
    text = message.endsWith('which is proven')
        ? 'A chosen finding already has a proven patch, so it is not patched '
              'again. Choose other findings.'
        : 'A patch for a chosen finding is still being made. Wait for it to '
              'end, or choose other findings.';
  } else if (message.contains('not proposed')) {
    text = 'This plan was approved before, so nothing new was started.';
  } else if (message.contains('can only lower the cap')) {
    text = 'The cap is above the estimate of this plan. Enter a lower one.';
  } else {
    text = auditErrorText(error, feature: 'patches for audit findings');
  }
  return text;
}

final RegExp _capReached = RegExp(
  r'^spend cap reached: (\d+) tokens are spent and the next (\w+) step is '
  r'estimated at (\d+), which exceeds the approved cap of (\d+)$',
);

/// The server's reason beside a patch or its merge.
String auditPatchReasonText(String reason) {
  final cap = _capReached.firstMatch(reason);
  final String text;
  if (cap != null) {
    String tokens(int group) => formatTokens(int.parse(cap.group(group)!));
    final step = switch (cap.group(2)) {
      'author' => 'writing the patch',
      'replay' => 'the next replay',
      _ => 'judging the result',
    };
    text =
        'The spending cap was reached. ${tokens(1)} were spent, and $step was '
        'estimated at ${tokens(3)}, more than the cap of ${tokens(4)} allows.';
  } else if (reason.startsWith('watchdog_integration is off')) {
    text =
        'Automatic patch integration is switched off on the server (setting '
        'watchdog_integration).';
  } else {
    text = reason;
  }
  return capitalized(text);
}
