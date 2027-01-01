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

import '../models/run_audit.dart';
import '../theme/app_tokens.dart';

// REQ-PIPELINE-107 AC-006: the verdict badge a DAG node (and a findings row)
// carries. Colour comes from the status palette (failure red, attention amber,
// success green, skipped grey) and from the muted text token for an info
// finding, so the accent stays reserved for selection (house style). Every
// level also has its own glyph, so the badge never relies on colour alone.
class AuditVerdictBadge extends StatelessWidget {
  const AuditVerdictBadge({
    super.key,
    required this.level,
    this.size = 16,
    this.tooltip,
  });

  final AuditBadgeLevel level;
  final double size;
  final String? tooltip;

  static Color colorFor(AppTokens tokens, AuditBadgeLevel level) =>
      switch (level) {
        AuditBadgeLevel.fail => tokens.status.failed,
        AuditBadgeLevel.warn => tokens.status.waitingForHuman,
        AuditBadgeLevel.info => tokens.colors.textMuted,
        AuditBadgeLevel.unauditable => tokens.status.skipped,
        AuditBadgeLevel.clean => tokens.status.succeeded,
      };

  static IconData iconFor(AuditBadgeLevel level) => switch (level) {
    AuditBadgeLevel.fail => Icons.error_outline,
    AuditBadgeLevel.warn => Icons.warning_amber_outlined,
    AuditBadgeLevel.info => Icons.info_outline,
    AuditBadgeLevel.unauditable => Icons.help_outline,
    AuditBadgeLevel.clean => Icons.check_circle,
  };

  static String labelFor(AuditBadgeLevel level) => switch (level) {
    AuditBadgeLevel.fail => 'Audit finding: fail',
    AuditBadgeLevel.warn => 'Audit finding: warn',
    AuditBadgeLevel.info => 'Audit finding: info',
    AuditBadgeLevel.unauditable => 'Audit: unauditable',
    AuditBadgeLevel.clean => 'Audit: clean',
  };

  // The badge level a verdict row shows.
  static AuditBadgeLevel levelOf(AuditVerdict verdict) => verdict.mark.level;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: tooltip ?? labelFor(level),
      child: Icon(iconFor(level), color: colorFor(tokens, level), size: size),
    );
  }
}
