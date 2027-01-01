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

import '../models/dag_snapshot.dart';

// REQ-BUG-041: the offline demo's lifecycle run -- a completed run whose graph
// holds every kind of edge: data edges, steps that run only under a condition,
// and the retry loop from the review outcome back to implement, which the run
// took once. Mirrors a lifecycle pipeline's nodes and edges.
const demoLifecyclePipelineId = 'demo-lifecycle';
const demoLifecycleRunId = 'demo-run-lifecycle01';

const demoLifecycleDag = DagSnapshot(
  runId: demoLifecycleRunId,
  nodes: [
    DagNode(
      id: 'begin',
      label: 'begin',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'sync_integration',
      label: 'Sync Integration Branches',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'call_breakdown',
      label: 'call_breakdown',
      kind: DagNodeKind.pipeline,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'list_open_questions',
      label: 'List Open Questions',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'answer_open_questions',
      label: 'Answer Open Questions By Policy',
      kind: DagNodeKind.agent,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'ask_open_questions',
      label: 'Ask Open Questions',
      kind: DagNodeKind.agent,
      state: DagNodeState.skipped,
    ),
    DagNode(
      id: 'resolve_open_questions',
      label: 'Check And Commit The Answers',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'park_unanswered_question',
      label: 'Park On An Unanswered Question',
      kind: DagNodeKind.script,
      state: DagNodeState.skipped,
    ),
    DagNode(
      id: 'call_implement',
      label: 'call_implement',
      kind: DagNodeKind.pipeline,
      state: DagNodeState.completed,
      attempt: 2,
    ),
    DagNode(
      id: 'classify_implement_ending',
      label: 'Classify The Implement Ending',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      attempt: 2,
    ),
    DagNode(
      id: 'park_implement_question',
      label: 'Park On Implement\'s Open Question',
      kind: DagNodeKind.script,
      state: DagNodeState.skipped,
    ),
    DagNode(
      id: 'implement_gate',
      label: 'Implement Gate',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      attempt: 2,
    ),
    DagNode(
      id: 'provision_review_worktree',
      label: 'Provision Review Worktree',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      attempt: 2,
    ),
    DagNode(
      id: 'call_review',
      label: 'call_review',
      kind: DagNodeKind.pipeline,
      state: DagNodeState.completed,
      attempt: 2,
    ),
    DagNode(
      id: 'carry_findings',
      label: 'Carry Review Findings',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      attempt: 2,
    ),
    DagNode(
      id: 'build_feedback_input',
      label: 'Build Feedback Input',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      attempt: 2,
    ),
    DagNode(
      id: 'call_feedback',
      label: 'call_feedback',
      kind: DagNodeKind.pipeline,
      state: DagNodeState.completed,
      attempt: 2,
    ),
    DagNode(
      id: 'review_outcome',
      label: 'Review Outcome',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      attempt: 2,
      maxRetries: 2,
    ),
    DagNode(
      id: 'teardown_review_worktree',
      label: 'Teardown Review Worktree',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'lifecycle_retry_exhausted',
      label: 'Implement Outcome',
      kind: DagNodeKind.script,
      state: DagNodeState.skipped,
    ),
    DagNode(
      id: 'call_test',
      label: 'call_test',
      kind: DagNodeKind.pipeline,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'finalize_gate',
      label: 'Finalize Gate',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'call_finalize',
      label: 'call_finalize',
      kind: DagNodeKind.pipeline,
      state: DagNodeState.completed,
    ),
  ],
  edges: [
    DagEdge(source: 'begin', target: 'sync_integration'),
    DagEdge(source: 'sync_integration', target: 'call_breakdown'),
    DagEdge(source: 'call_breakdown', target: 'list_open_questions'),
    DagEdge(
      source: 'list_open_questions',
      target: 'answer_open_questions',
      kind: DagEdgeKind.conditional,
      when: 'nodes.list_open_questions.autonomous == true',
    ),
    DagEdge(source: 'call_breakdown', target: 'answer_open_questions'),
    DagEdge(
      source: 'list_open_questions',
      target: 'ask_open_questions',
      kind: DagEdgeKind.conditional,
      when: 'nodes.list_open_questions.interactive == true',
    ),
    DagEdge(source: 'call_breakdown', target: 'ask_open_questions'),
    DagEdge(source: 'list_open_questions', target: 'resolve_open_questions'),
    DagEdge(source: 'answer_open_questions', target: 'resolve_open_questions'),
    DagEdge(source: 'ask_open_questions', target: 'resolve_open_questions'),
    DagEdge(source: 'call_breakdown', target: 'resolve_open_questions'),
    DagEdge(
      source: 'resolve_open_questions',
      target: 'park_unanswered_question',
      kind: DagEdgeKind.conditional,
      when: 'nodes.resolve_open_questions.blocked == true',
    ),
    DagEdge(source: 'call_breakdown', target: 'park_unanswered_question'),
    DagEdge(
      source: 'resolve_open_questions',
      target: 'call_implement',
      kind: DagEdgeKind.conditional,
      when: 'nodes.resolve_open_questions.proceed == true',
    ),
    DagEdge(source: 'call_breakdown', target: 'call_implement'),
    DagEdge(source: 'call_implement', target: 'classify_implement_ending'),
    DagEdge(source: 'call_breakdown', target: 'classify_implement_ending'),
    DagEdge(
      source: 'classify_implement_ending',
      target: 'park_implement_question',
      kind: DagEdgeKind.conditional,
      when: 'nodes.classify_implement_ending.parked == true',
    ),
    DagEdge(
      source: 'classify_implement_ending',
      target: 'implement_gate',
      kind: DagEdgeKind.conditional,
      when: 'nodes.classify_implement_ending.proceed == true',
    ),
    DagEdge(source: 'call_implement', target: 'implement_gate'),
    DagEdge(
      source: 'implement_gate',
      target: 'provision_review_worktree',
      kind: DagEdgeKind.conditional,
      when: 'nodes.implement_gate.proceed == true',
    ),
    DagEdge(source: 'provision_review_worktree', target: 'call_review'),
    DagEdge(source: 'call_review', target: 'carry_findings'),
    DagEdge(source: 'provision_review_worktree', target: 'carry_findings'),
    DagEdge(
      source: 'call_review',
      target: 'build_feedback_input',
      kind: DagEdgeKind.conditional,
      when: 'nodes.call_review.findings_open != 0',
    ),
    DagEdge(
      source: 'provision_review_worktree',
      target: 'build_feedback_input',
    ),
    DagEdge(
      source: 'build_feedback_input',
      target: 'call_feedback',
      kind: DagEdgeKind.conditional,
      when: 'nodes.build_feedback_input.hand_off == true',
    ),
    DagEdge(source: 'call_review', target: 'review_outcome'),
    DagEdge(source: 'carry_findings', target: 'review_outcome'),
    DagEdge(source: 'call_feedback', target: 'review_outcome'),
    DagEdge(source: 'implement_gate', target: 'review_outcome'),
    DagEdge(source: 'review_outcome', target: 'teardown_review_worktree'),
    DagEdge(source: 'implement_gate', target: 'teardown_review_worktree'),
    DagEdge(
      source: 'provision_review_worktree',
      target: 'teardown_review_worktree',
    ),
    DagEdge(
      source: 'review_outcome',
      target: 'lifecycle_retry_exhausted',
      kind: DagEdgeKind.conditional,
      when: 'nodes.review_outcome.proceed == false',
    ),
    DagEdge(
      source: 'teardown_review_worktree',
      target: 'lifecycle_retry_exhausted',
    ),
    DagEdge(source: 'implement_gate', target: 'lifecycle_retry_exhausted'),
    DagEdge(
      source: 'review_outcome',
      target: 'call_test',
      kind: DagEdgeKind.conditional,
      when: 'nodes.review_outcome.proceed == true',
    ),
    DagEdge(source: 'call_breakdown', target: 'call_test'),
    DagEdge(source: 'call_test', target: 'finalize_gate'),
    DagEdge(
      source: 'finalize_gate',
      target: 'call_finalize',
      kind: DagEdgeKind.conditional,
      when: 'nodes.finalize_gate.proceed == true',
    ),
    DagEdge(source: 'call_breakdown', target: 'call_finalize'),
    DagEdge(
      source: 'review_outcome',
      target: 'call_implement',
      kind: DagEdgeKind.retry,
      maxAttempts: 2,
    ),
  ],
);
