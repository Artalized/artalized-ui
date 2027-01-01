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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-078 AC-003: parseWatchdogIncidentNote extracts the Agent Watchdog's
// diagnosis and attempted action from an incident's `suggested_fix`, while
// rejecting the degenerate note a disabled/unconfigured watchdog leaves
// behind (engine.py stamps a watchdog note on every terminal failure reached
// through a call site carrying a watchdog invocation context, regardless of
// whether the pipeline's `watchdog:` block is enabled).
void main() {
  group('parseWatchdogIncidentNote', () {
    // REQ-PIPELINE-063 AC-003 (bug-001 regression): engine.py now appends
    // "; attempts: <n>; budget_consumed: <label>" after "outcome: failed"
    // for every note -- this is the real wire format produced today, and
    // must parse the same as the pre-AC-003 format below.
    test('a genuine recovery attempt with the attempts/budget suffix is '
        'parsed into diagnosis and action', () {
      final note = parseWatchdogIncidentNote(
        'agent watchdog diagnosis: agent watchdog produced a candidate '
        'output but the confidence gate did not pass (score=0.42); action '
        'attempted: repair or synthesize output; outcome: failed; '
        'attempts: 2; budget_consumed: 1200',
      );
      expect(note, isNotNull);
      expect(
        note!.diagnosis,
        'agent watchdog produced a candidate output but the confidence '
        'gate did not pass (score=0.42)',
      );
      expect(note.action, 'repair or synthesize output');
    });

    test('a genuine recovery attempt with an unmeasured budget suffix is '
        'parsed into diagnosis and action', () {
      final note = parseWatchdogIncidentNote(
        'agent watchdog diagnosis: agent watchdog produced a candidate '
        'output but the confidence gate did not pass (score=0.42); action '
        'attempted: repair or synthesize output; outcome: failed; '
        'attempts: 1; budget_consumed: unmeasured',
      );
      expect(note, isNotNull);
      expect(note!.action, 'repair or synthesize output');
    });

    // Historical incidents recorded before REQ-PIPELINE-063 persisted the
    // note without a suffix -- must keep parsing correctly.
    test('a pre-AC-003 recovery attempt with no attempts/budget suffix is '
        'still parsed into diagnosis and action', () {
      final note = parseWatchdogIncidentNote(
        'agent watchdog diagnosis: agent watchdog produced a candidate '
        'output but the confidence gate did not pass (score=0.42); action '
        'attempted: repair or synthesize output; outcome: failed',
      );
      expect(note, isNotNull);
      expect(
        note!.diagnosis,
        'agent watchdog produced a candidate output but the confidence '
        'gate did not pass (score=0.42)',
      );
      expect(note.action, 'repair or synthesize output');
    });

    test('a recovery-invocation-raised diagnosis is parsed', () {
      final note = parseWatchdogIncidentNote(
        'agent watchdog diagnosis: agent watchdog recovery invocation '
        'raised: boom; action attempted: invoke recovery skill; '
        'outcome: failed; attempts: 1; budget_consumed: unmeasured',
      );
      expect(note, isNotNull);
      expect(note!.action, 'invoke recovery skill');
    });

    test('the degenerate "diagnosis: None" note left by a disabled/'
        'unconfigured watchdog is rejected, not surfaced as an attempt', () {
      final note = parseWatchdogIncidentNote(
        'agent watchdog diagnosis: None; action attempted: None; '
        'outcome: failed; attempts: 0; budget_consumed: unmeasured',
      );
      expect(note, isNull);
    });

    test('null suggested_fix (no watchdog context at all) is rejected', () {
      expect(parseWatchdogIncidentNote(null), isNull);
    });

    test('a plain, non-watchdog suggested_fix is rejected', () {
      expect(
        parseWatchdogIncidentNote('Check that the deploy target is reachable.'),
        isNull,
      );
    });
  });

  // REQ-UI-115: the incident model carries the recorded attempt count and the
  // server-derived not-attempted reason.
  group('Incident watchdog fields', () {
    const budgetNote =
        'agent watchdog diagnosis: agent watchdog run budget cap reached '
        '(5000/5000 tokens) before this attempt started; action attempted: '
        'skip recovery attempt (budget cap); outcome: failed; attempts: 0; '
        'budget_consumed: unmeasured';

    Map<String, dynamic> incidentJson({
      required String? suggestedFix,
      Object? attempts,
      Object? notAttempted,
    }) => {
      'id': 1,
      'run_id': 'run-1',
      'pipeline_id': 'pipe-1',
      'node_id': 'deploy',
      'failure_reason': 'boom',
      'severity': 'error',
      'resolved': false,
      'suggested_fix': suggestedFix,
      'attempts': attempts,
      'watchdog_not_attempted': notAttempted,
    };

    test(
      'AC-001: a zero-attempt budget-cap note is not an attempted recovery',
      () {
        final incident = Incident.fromJson(
          incidentJson(suggestedFix: budgetNote, attempts: 0),
        );

        expect(parseWatchdogIncidentNote(budgetNote), isNotNull);
        expect(incident.attempts, 0);
        expect(incident.attemptedRecoveryNote, isNull);
      },
    );

    test('a note with one or more attempts, or an unrecorded count, is an '
        'attempted recovery', () {
      final note =
          'agent watchdog diagnosis: gate did not pass; action attempted: '
          'repair; outcome: failed; attempts: 1; budget_consumed: unmeasured';

      expect(
        Incident.fromJson(
          incidentJson(suggestedFix: note, attempts: 1),
        ).attemptedRecoveryNote,
        isNotNull,
      );
      expect(
        Incident.fromJson(
          incidentJson(suggestedFix: note),
        ).attemptedRecoveryNote,
        isNotNull,
      );
    });

    test('the not-attempted reason round-trips and survives copyWith', () {
      final incident = Incident.fromJson(
        incidentJson(
          suggestedFix: null,
          attempts: 0,
          notAttempted: {
            'reason': 'environmental_class',
            'failure_class': 'git_remote_unavailable',
            'detail': 'refused',
            'summary': 'Agent Watchdog recovery not attempted: ...',
          },
        ),
      );
      final resolved = incident.copyWith(resolved: true);

      expect(
        resolved.watchdogNotAttempted?.reason,
        WatchdogNotAttempted.reasonEnvironmentalClass,
      );
      expect(
        resolved.watchdogNotAttempted?.failureClass,
        'git_remote_unavailable',
      );
      expect(resolved.watchdogNotAttempted?.label, 'Environmental');
      expect(resolved.attempts, 0);
    });

    test('an absent or malformed reason parses to null', () {
      expect(
        Incident.fromJson(
          incidentJson(suggestedFix: null),
        ).watchdogNotAttempted,
        isNull,
      );
      expect(
        Incident.fromJson(
          incidentJson(suggestedFix: null, notAttempted: {'reason': 7}),
        ).watchdogNotAttempted,
        isNull,
      );
    });
  });
}
