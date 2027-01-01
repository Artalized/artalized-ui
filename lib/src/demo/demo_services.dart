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

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yaml/yaml.dart';

import '../connection/live_connection.dart';
import '../auth/auth_client.dart';
import '../editor/pipeline_editor_api_service.dart';
import '../models/add_project_result.dart';
import '../models/chat_message.dart';
import '../models/chat_thread.dart';
import '../models/dag_snapshot.dart';
import 'demo_fan_out_run.dart';
import 'demo_nested_run.dart';
import 'demo_project_overlay.dart';
import 'demo_watchdog_repair_run.dart';
import 'demo_audit_patches.dart';
import 'demo_pipeline_audit.dart';
import 'demo_run_audit.dart';
import 'demo_run_fix.dart';
import 'demo_skill_to_pipeline_run.dart';
import 'demo_node_analytics.dart';
import 'demo_node_replay.dart';
import '../incidents/incidents_api_service.dart';
import '../models/hitl.dart';
import '../models/hitl_draft.dart';
import '../models/incident.dart';
import '../models/invocation_context.dart';
import '../models/node_analytics.dart';
import '../models/node_history.dart';
import '../models/node_replay.dart';
import '../models/node_interaction_turn.dart';
import '../models/node_integration.dart';
import '../models/node_output.dart';
import '../models/node_overlay.dart';
import '../models/node_run_detail.dart';
import '../models/node_usage.dart';
import '../models/pack.dart';
import '../models/pipeline.dart';
import '../models/review_report.dart';
import '../models/stub_run_report.dart';
import '../models/pipeline_run.dart';
import '../models/audit_patch.dart';
import '../models/deep_audit.dart';
import '../models/pipeline_audit.dart';
import '../models/run_audit.dart';
import '../models/project.dart';
import '../models/run_usage_ledger.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import 'demo_editor_errors.dart';
import 'demo_token_economics.dart';
import '../packs/packs_api_service.dart';
import '../pipelines/pipeline_api_service.dart';
import '../pipelines/pipeline_overview_api_service.dart';
import '../projects/project_api_service.dart';
import '../running/running_pipelines_api_service.dart';
import '../shell/last_active_project_preferences.dart';
import '../test_runner/test_case_model.dart';
import '../test_runner/test_runner_api_service.dart';
import '../worktrees/editor_launch_service.dart';
import '../worktrees/worktree.dart';
import 'demo_endpoints.dart';
import 'demo_grouped_run.dart';
import 'demo_launch_relay.dart';
import 'demo_lifecycle_run.dart';

export 'demo_http_client.dart';
export 'demo_pipeline_launcher_api_service.dart';

// REQ-UI-062: the workspace path is a linked worktree, not the git main
// worktree, so [DemoEditorLaunchService.listWorktrees]'s `main` row (`/home/
// demo/artalized`) and this project's `current` row land on different
// entries -- the divergence AC-002's picker is meant to surface.
final _demoProject = Project(
  id: 'demo-project',
  name: 'Demo Project',
  workspacePath: '/home/demo/artalized/.worktrees/feature',
  createdAt: _demoAgo(const Duration(days: 12)),
  updatedAt: _demoAgo(const Duration(days: 12)),
  status: 'idle',
  ownerId: 'demo-owner',
  ignoreMode: 'tracked',
);

// REQ-UI-082 AC-008: a second project so the shell's sidebar project
// switcher has something to switch to out of the box. REQ-BUG-013 SHELL-10:
// no longer otherwise-empty -- it carries its own small pipeline/run/incident
// set (`_demoSandboxPipelines`), disjoint from Demo Project's.
final _demoSecondProject = Project(
  id: 'demo-project-sandbox',
  name: 'Demo Sandbox',
  workspacePath: '/tmp/demo-project-sandbox',
  createdAt: _demoAgo(const Duration(days: 12)),
  updatedAt: _demoAgo(const Duration(days: 12)),
  status: 'idle',
  ownerId: 'demo-owner',
  ignoreMode: 'local-exclude',
);

// REQ-SERVER-040: the home project -- the server's fixed registration for
// pipelines that belong to no project. It is marked `home`, so the workbench
// project menus offer it neither rename nor remove.
final _demoHomeProject = Project(
  id: 'demo-project-home',
  name: 'home',
  workspacePath: '/home/demo/.artalized/home/workspace',
  createdAt: _demoAgo(const Duration(days: 12)),
  updatedAt: _demoAgo(const Duration(days: 12)),
  status: 'idle',
  ownerId: 'demo-owner',
  ignoreMode: 'tracked',
  home: true,
);
/// The seeded demo projects (two projects plus the home project) served by the laptop demo endpoint.
List<Project> demoSeedProjects() => <Project>[
      _demoProject,
      _demoSecondProject,
      _demoHomeProject,
    ];

// REQ-BUG-013 SHELL-10: the two seeded demo projects each get their OWN
// fixture pipeline catalog -- Demo Project keeps the full catalog below,
// Demo Sandbox gets a small, disjoint set of its own (`_demoSandboxPipelines`)
// -- so switching to Demo Sandbox shows genuinely different content instead
// of an identical workbench. A project the user adds through the real
// "Add project" flow is NOT one of these two ids, so it starts with zero
// registered pipelines -- the genuine empty state REQ-UI-089 AC-001's
// designed empty-state widgets need a reachable trigger for.
final _seededDemoProjectIds = _demoPipelinesByProject.keys.toSet();

// REQ-BUG-013 COPY-02: every seeded timestamp below is computed relative to
// this one session anchor rather than a hard-coded ISO literal, so a demo
// session started months after this file was written still renders "12m
// ago" instead of a multi-year-old absolute date. Dart top-level `final`s
// are lazily initialised on first use, which is what makes a runtime
// `DateTime.now()` safe here despite looking like a const-style declaration.
final DateTime _demoNow = DateTime.now().toUtc();

String _demoAgo(Duration ago) => _demoNow.subtract(ago).toIso8601String();

const demoMainPipelineConfig = '.artalized/pipelines/development.yaml';

const _demoPipeline = Pipeline(
  id: 'demo-pipeline',
  pipelineConfig: demoMainPipelineConfig,
  status: 'registered',
  pack: 'artalized/demo',
);

const _demoSubPipeline = Pipeline(
  id: 'demo-sub-validate',
  pipelineConfig: '.artalized/pipelines/sub-validate.yaml',
  status: 'registered',
  userInvocable: false,
  pack: 'artalized/demo',
);

// REQ-PIPELINE-012 — static fan-out. The demo's fan-out surface is the
// reference pack's single-construct example, installed by `demo/setup.sh`
// (`install-packs reference`) and registered as a consequence of that install, so the
// offline "Available pipelines" list mirrors the live demo workspace — down to
// the config path, which is what the tile label is derived from.
const _demoFanoutPipeline = Pipeline(
  id: 'demo-example-fan-out-static',
  pipelineConfig: 'reference:pipelines/example-fan-out-static.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-017 — dynamic fan-out (this requirement's "living reference"
// entry), likewise served from the reference pack.
const _demoFanoutDynamicPipeline = Pipeline(
  id: 'demo-example-fan-out-dynamic',
  pipelineConfig: 'reference:pipelines/example-fan-out-dynamic.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-UI-055 — the agent prompt_file reference example, served from the
// reference pack alongside the fan-out constructs above so the offline demo
// editor can exercise the Additional Context field / Model selector pairing.
const _demoAgentPromptFilePipeline = Pipeline(
  id: 'demo-example-agent-prompt-file',
  pipelineConfig: 'reference:pipelines/example-agent-prompt-file.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-062 — fan-out interior `pipeline` node scenario: per-branch
// scoped-review sub-pipeline invocation, aggregated back through the
// fan-out's `outputs:` block. Mirrors what `demo/register.sh` registers.
const _demoScopedReviewFanoutPipeline = Pipeline(
  id: 'demo-scoped-review-fanout',
  pipelineConfig: '.artalized/pipelines/scoped-review-fanout.yaml',
  status: 'registered',
  pack: 'artalized/demo',
);

// The subpipeline scoped-review-fanout invokes once per branch -- listed
// alongside it the same way _demoSubPipeline mirrors sub-validate.yaml.
const _demoScopedReviewSubPipeline = Pipeline(
  id: 'demo-scoped-review',
  pipelineConfig: '.artalized/pipelines/scoped-review.yaml',
  status: 'registered',
  userInvocable: false,
  pack: 'artalized/demo',
);

// REQ-PIPELINE-048 — interactive AGENT dialogue demo (the agent-side
// counterpart to hitl-dialogue). Listed so the demo "Available pipelines" view
// mirrors what the demo workspace registers; its `concierge` node pauses on
// `human_input` and resumes via the monitor's existing hitl_needed affordance.
// REQ-UI-064: declares `binding_profile: mock` (mirroring
// demo/pipelines/agent-dialogue.yaml), so the offline launcher's
// binding-profile selector preselects "Mock (scripted)" for this pipeline
// exactly as the live demo workspace does.
const _demoAgentDialoguePipeline = Pipeline(
  id: 'demo-agent-dialogue',
  pipelineConfig: '.artalized/pipelines/agent-dialogue.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-060 — the Agent Watchdog reference example. Served from the
// reference pack so the offline "Available pipelines" list mirrors what the
// live demo workspace registers, alongside the fan-out and dialogue
// constructs above. Distinct from the unrelated `watch:`-node condition
// monitor demonstrated by example-conditional-watchdog (also this pack) --
// this one is the run-level recovery mechanism.
// REQ-UI-138 -- the deep-audit-target demo scenario (demo/pipelines/
// deep-audit-target.yaml) and the pipeline-generator pipeline a fit finding's
// hand-off resolves through `listPipelines` (pack `artalized/artalized`).
const _demoAuditedRunPipeline = Pipeline(
  id: demoAuditedPipelineId,
  pipelineConfig: demoAuditedPipelineConfig,
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-BUG-021 -- the fan-out demo scenario (demo/pipelines/fan-out-item-runs.yaml)
// whose seeded run shows per-item executions of the nodes inside the fan-out.
const _demoFanOutItemRunsPipeline = Pipeline(
  id: demoFanOutPipelineId,
  pipelineConfig: demoFanOutPipelineConfig,
  status: 'registered',
  pack: 'artalized/demo',
);

const _demoPipelineGeneratorPipeline = Pipeline(
  id: demoPipelineGeneratorPipelineId,
  pipelineConfig: demoPipelineGeneratorPipelineConfig,
  status: 'registered',
  pack: 'artalized/artalized',
);

const _demoAgentWatchdogPipeline = Pipeline(
  id: 'demo-example-agent-watchdog',
  pipelineConfig: 'reference:pipelines/example-agent-watchdog.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-EXTENSION-084 — the Agent Watchdog bound to a repair PIPELINE instead of
// a skill. Served from the reference pack like the watchdog example above:
// a failing deploy script is repaired by the bound pipeline's patched copy and
// the engine re-runs the node from it.
const _demoWatchdogRepairPipeline = Pipeline(
  id: 'demo-example-watchdog-repair',
  pipelineConfig: 'reference:pipelines/example-watchdog-repair.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-123 — a watchdog block that names an `integration:` pipeline. A
// proven repair finding starts that pipeline as a run of its own (when the
// operator setting `watchdog_integration` is on), and the recovered node's run
// detail links to it.
const _demoWatchdogIntegrationPipeline = Pipeline(
  id: 'demo-example-watchdog-integration',
  pipelineConfig: 'reference:pipelines/example-watchdog-integration.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-123 — the integration pipeline the run above links to. A
// helper the server starts, never launched by hand.
const _demoWatchdogIntegratePipeline = Pipeline(
  id: 'demo-example-watchdog-integrate',
  pipelineConfig: 'reference:pipelines/example-watchdog-integrate.yaml',
  status: 'registered',
  userInvocable: false,
  pack: 'artalized/reference',
);

// REQ-PIPELINE-099 — the same repair-pipeline binding when the broken file is a
// helper script the failed node's wrapper runs through the pack root. The
// engine patches the helper, re-runs the node with the patched helper in force
// and leaves the wrapper and the installed helper unchanged.
const _demoWatchdogHelperRepairPipeline = Pipeline(
  id: 'demo-example-watchdog-helper-repair',
  pipelineConfig: 'reference:pipelines/example-watchdog-helper-repair.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-CLI-020 — the git-ops pack's commit pipeline, registered by
// `demo/register.sh` from the copy `demo/setup.sh` installed from the pack's
// signed release (REQ-PACK-024). Listed here so the offline demo shows a second pack
// alongside `reference`: the name-resolution tiers are only demonstrable when
// the workspace holds pipelines from more than one source. Its terminal
// reference is `git-ops:commit`, shortened by the demo config's `c`
// alias, and typable bare because no other installed pack ships that name.
const _demoGitCommitPipeline = Pipeline(
  id: 'demo-git-ops-commit',
  pipelineConfig: 'git-ops:pipelines/commit.yaml',
  status: 'registered',
  pack: 'artalized/git-ops',
);

// REQ-PACK-023 — the github-ops pack's open-pull-request pipeline,
// registered by `demo/register.sh` (`DEMO_PACKS`) from the copy installed from
// the pack's signed release (REQ-PACK-024). Script-only: it opens a
// pull request for an already-pushed branch through `gh`, or returns the one
// already open. Callable from any pipeline as
// `github-ops:open-pull-request`; its offline walkthrough is
// `demo/scripts/github_ops_demo.py` (see doc/demo.md "github-ops Pack").
const _demoGitHubOpenPullRequestPipeline = Pipeline(
  id: 'demo-github-ops-open-pull-request',
  pipelineConfig: 'github-ops:pipelines/open-pull-request.yaml',
  status: 'registered',
  pack: 'artalized/github-ops',
);

// REQ-PIPELINE-078 — named base session demo scenario: `apply` names `plan`
// directly via `base_session`, skipping `note`'s aside. Listed so the demo
// "Available pipelines" view mirrors what `demo/register.sh` registers.
const _demoSharedContextBasePipeline = Pipeline(
  id: 'demo-shared-context-base',
  pipelineConfig: '.artalized/pipelines/shared-context-base.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-083 — the demo scenario mirroring demo/pipelines/forked-review.yaml:
// three review branches and a verdict fork one prepared session.
const _demoForkedReviewPipeline = Pipeline(
  id: 'demo-forked-review',
  pipelineConfig: '.artalized/pipelines/forked-review.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-129 — a review gate that shows its producer's decision form:
// mirrors demo/pipelines/decision-form.yaml (begin -> check_recipe -> gate ->
// publish).
const _demoDecisionFormPipeline = Pipeline(
  id: _demoDecisionFormPipelineId,
  pipelineConfig: '.artalized/pipelines/decision-form.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-078 — the reference pack's single-construct isolation of the
// same `base_session:` field, alongside the fan-out/watchdog constructs above.
const _demoBaseSessionPipeline = Pipeline(
  id: 'demo-example-base-session',
  pipelineConfig: 'reference:pipelines/example-base-session.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-083 — engine-controlled agent sessions: fan-out branches and a
// summary fork one prepared base session, in an isolated agent environment,
// each node with its own declared tool set.
const _demoForkSessionPipeline = Pipeline(
  id: 'demo-example-fork-session',
  pipelineConfig: 'reference:pipelines/example-fork-session.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-085 — selectable context for an isolated agent environment:
// pipeline-level `mcp_servers` / `instruction_files` that one node inherits
// and another replaces.
const _demoIsolatedContextPipeline = Pipeline(
  id: 'demo-example-isolated-context',
  pipelineConfig: 'reference:pipelines/example-isolated-context.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-124 — named project-context presets (`context_sources`) on an
// isolated pipeline: one node inherits the pipeline's presets, one replaces
// them and one declares none.
const _demoContextPresetsPipeline = Pipeline(
  id: 'demo-example-context-presets',
  pipelineConfig: 'reference:pipelines/example-context-presets.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-120 — a project overlays `mcp_servers` / `tools` onto this pack
// pipeline from `.artalized/overlays/reference/example-project-overlay.yaml`
// without owning a copy of it; the pipeline file itself declares none.
const _demoProjectOverlayPipeline = Pipeline(
  id: 'demo-example-project-overlay',
  pipelineConfig: 'reference:pipelines/example-project-overlay.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-079 — cross-boundary base session: a `pipeline` node hands its
// own `base_session` down across the nested-run boundary. The reference
// pack's single-construct isolation of the field; its callee lives at the
// workspace level (see _demoPipelineBaseSessionCalleePipeline below) because
// a `pipeline:` node reference only resolves against `.artalized/pipelines/`,
// never a sibling pack's own pipelines/ directory.
const _demoPipelineBaseSessionPipeline = Pipeline(
  id: 'demo-example-pipeline-base-session',
  pipelineConfig: 'reference:pipelines/example-pipeline-base-session.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// The subpipeline example-pipeline-base-session invokes -- listed alongside
// it the same way _demoSubPipeline mirrors sub-validate.yaml.
const _demoPipelineBaseSessionCalleePipeline = Pipeline(
  id: 'demo-example-pipeline-base-session-callee',
  pipelineConfig: '.artalized/pipelines/example-pipeline-base-session-callee.yaml',
  status: 'registered',
  userInvocable: false,
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-079 — end-to-end demo scenario: [sub]'s base_session: plan
// hands [plan]'s session down across the nested-run boundary to the callee.
const _demoHandedDownSessionPipeline = Pipeline(
  id: 'demo-handed-down-session',
  pipelineConfig: '.artalized/pipelines/handed-down-session.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// The subpipeline handed-down-session invokes -- listed alongside it the
// same way _demoSubPipeline mirrors sub-validate.yaml.
const _demoHandedDownSessionCalleePipeline = Pipeline(
  id: 'demo-handed-down-session-callee',
  pipelineConfig: '.artalized/pipelines/handed-down-session-callee.yaml',
  status: 'registered',
  userInvocable: false,
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-PLATFORM-052 -- the Pipeline Improver's own demo target: a tiny
// script-only pipeline with one deliberate rulebook violation (`target_node`
// has no `label`). Never launched directly; `demo/scripts/pipeline_improver_demo.py`
// is the intended entry point.
const _demoImproverTargetPipeline = Pipeline(
  id: 'demo-improver-target-example',
  pipelineConfig: '.artalized/pipelines/improver-target-example.yaml',
  status: 'registered',
  userInvocable: false,
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-PLATFORM-052 -- the Pipeline Improver itself, shipped by the
// `artalized` pack and installed for every demo workspace (`DEMO_PACKS` in
// demo/register.sh). Its own `binding_profile` is left unset in the shipped
// YAML (it measures and proposes changes to another pipeline for real), so
// this entry declares no `declaredBindingProfile` either -- unlike every
// other pack-pipeline entry above, which mirrors a pipeline that pins one.
const _demoPipelineImproverPipeline = Pipeline(
  id: 'demo-pipeline-improver',
  pipelineConfig: 'artalized:pipelines/pipeline-improver.yaml',
  status: 'registered',
  pack: 'artalized/artalized',
);

// REQ-PLATFORM-053 -- skill-to-pipeline: the demo wrapper, whose seeded run
// waits at the nested improver's review gate, and the pack pipeline it calls.
const _demoSkillToPipelineExamplePipeline = Pipeline(
  id: demoSkillToPipelineId,
  pipelineConfig: '.artalized/pipelines/skill-to-pipeline-example.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

const _demoSkillToPipelinePipeline = Pipeline(
  id: 'demo-skill-to-pipeline',
  pipelineConfig: 'artalized:pipelines/skill-to-pipeline.yaml',
  status: 'registered',
  pack: 'artalized/artalized',
);

// REQ-EXTENSION-003 -- the incident escalation consumer demo scenario.
// Listed so the demo "Available pipelines" view mirrors what
// `demo/register.sh` registers for the `incident-escalation` pipeline.
const _demoIncidentEscalationPipeline = Pipeline(
  id: 'incident-escalation',
  pipelineConfig: '.artalized/pipelines/incident-escalation.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-UI-104 -- the Editor Fix Helper itself, shipped by the `artalized` pack
// (`DEMO_PACKS` in demo/register.sh). `user_invocable: false` in the shipped
// YAML: it is started from an editor error banner, never from the launcher,
// and the client finds it through this list.
const _demoEditorFixHelperPipeline = Pipeline(
  id: demoFixHelperPipelineId,
  pipelineConfig: demoFixHelperPipelineConfig,
  status: 'registered',
  userInvocable: false,
  pack: 'artalized/artalized',
);

// REQ-UI-104 -- the three deliberately broken editor-error targets. Against a
// launched server these are copied into the workspace but never registered
// (the server refuses a schema-invalid or unknown-node pipeline); the offline
// build lists them (as launchable here, unlike their `user_invocable: false`
// YAML, so the pipelines table shows them) only so the demo editor can open
// each one and raise its error class.
const _demoFixHelperTargetPipelines = <Pipeline>[
  Pipeline(
    id: 'demo-fix-helper-schema-example',
    pipelineConfig: demoSchemaExamplePath,
    status: 'registered',
    userInvocable: true,
    pack: 'artalized/demo',
    declaredBindingProfile: 'mock',
  ),
  Pipeline(
    id: 'demo-fix-helper-edge-example',
    pipelineConfig: demoEdgeExamplePath,
    status: 'registered',
    userInvocable: true,
    pack: 'artalized/demo',
    declaredBindingProfile: 'mock',
  ),
  Pipeline(
    id: 'demo-fix-helper-nonclearing-example',
    pipelineConfig: demoNonClearingExamplePath,
    status: 'registered',
    userInvocable: true,
    pack: 'artalized/demo',
    declaredBindingProfile: 'mock',
  ),
];

// A pipeline from the operator's personal pack source: it is listed in every
// project with no install step, and its `provenance` is `personal`.
const _demoPersonalHelloPipeline = Pipeline(
  id: 'demo-personal-hello',
  pipelineConfig: 'demo-personal:pipelines/personal-hello.yaml',
  status: 'registered',
  provenance: Pipeline.personalProvenance,
);

// REQ-UI-117 -- a generated pipeline whose agent node's contract
// (`<workflow>.<node>`) is a name in its binding, not a file. Opening the node's
// skill from the editor or the run monitor resolves it through that binding to
// the first-party pack's nested node, read-only. The declared `mock` profile
// mirrors what generated pipelines ship.
const _demoAcmeBreakdownPipeline = Pipeline(
  id: 'demo-acme-breakdown',
  pipelineConfig: 'acme:pipelines/acme-breakdown.yaml',
  status: 'registered',
  pack: 'artalized/acme',
  declaredBindingProfile: 'mock',
);

const _demoPipelines = <Pipeline>[
  _demoPipeline,
  _demoAcmeBreakdownPipeline,
  _demoPersonalHelloPipeline,
  _demoSubPipeline,
  _demoFanoutPipeline,
  _demoFanoutDynamicPipeline,
  _demoAgentPromptFilePipeline,
  _demoScopedReviewFanoutPipeline,
  _demoScopedReviewSubPipeline,
  _demoAgentDialoguePipeline,
  _demoAgentWatchdogPipeline,
  _demoWatchdogRepairPipeline,
  _demoWatchdogIntegrationPipeline,
  _demoWatchdogIntegratePipeline,
  _demoWatchdogHelperRepairPipeline,
  _demoGitCommitPipeline,
  _demoGitHubOpenPullRequestPipeline,
  _demoSharedContextBasePipeline,
  _demoForkedReviewPipeline,
  _demoDecisionFormPipeline,
  _demoBaseSessionPipeline,
  _demoForkSessionPipeline,
  _demoIsolatedContextPipeline,
  _demoContextPresetsPipeline,
  _demoProjectOverlayPipeline,
  _demoPipelineBaseSessionPipeline,
  _demoPipelineBaseSessionCalleePipeline,
  _demoHandedDownSessionPipeline,
  _demoHandedDownSessionCalleePipeline,
  _demoNestedCrossPackPipeline,
  _demoSharedSessionPipeline,
  _demoBootstrapPipeline,
  _demoFeedbackPipeline,
  _demoRequirementsBrainstormPipeline,
  _demoIntegrationPipeline,
  _demoLifecyclePipeline,
  demoGroupedPipeline,
  _demoAutomatonDrainPipeline,
  _demoSchedulePipeline,
  _demoBoundedRetryPipeline,
  _demoDeliveryVerdictPipeline,
  _demoFlatOrchestrationPipeline,
  _demoFanOutEmptyPipeline,
  _demoScriptRoutingTypedPipeline,
  _demoNonInteractiveGatePipeline,
  _demoEndsRunPipeline,
  _demoEndsRunWhenPipeline,
  _demoCaptureEndingPipeline,
  _demoWorkingDirectoryPipeline,
  _demoScriptReferencePipeline,
  _demoScriptReferenceDemoPipeline,
  _demoConditionalEdgePipeline,
  _demoOutputRetryBudgetPipeline,
  _demoImproverTargetPipeline,
  _demoPipelineImproverPipeline,
  _demoSkillToPipelineExamplePipeline,
  _demoSkillToPipelinePipeline,
  _demoIncidentEscalationPipeline,
  _demoEditorFixHelperPipeline,
  demoFailingScriptPipeline,
  demoRunFixHelperPipeline,
  _demoAuditedRunPipeline,
  _demoFanOutItemRunsPipeline,
  _demoPipelineGeneratorPipeline,
  ..._demoFixHelperTargetPipelines,
];

// bug-006: pipelines minted at runtime by `DemoPipelineEditorApiService
// .writePipeline` when the write targets a new plain workspace path no demo
// pipeline already names -- e.g. the editor's copy-into-workspace action.
// Mutable (unlike `_demoPipelines`) so it can grow while the demo runs, and
// module-level so both `DemoPipelineApiService` and
// `DemoPipelineOverviewApiService` see the same copies regardless of which
// one is asked first.
final _demoCopiedPipelines = <Pipeline>[];

// REQ-BUG-013 SHELL-10: Demo Sandbox's own, much smaller pipeline catalog --
// disjoint from `_demoPipelines` above (id, config path and pack all differ),
// so a switch to Demo Sandbox is visibly a different project rather than a
// mirror of Demo Project.
const _demoSandboxHelloPipeline = Pipeline(
  id: 'demo-sandbox-hello',
  pipelineConfig: '.artalized/pipelines/sandbox-hello.yaml',
  status: 'registered',
  pack: 'artalized/demo',
);

const _demoSandboxPipelines = <Pipeline>[_demoSandboxHelloPipeline];

// REQ-SERVER-040: the home project's single pipeline, so a run can be
// triggered from the home project in the demo without opening a repository.
const _demoHomeHelloPipeline = Pipeline(
  id: 'demo-home-hello',
  pipelineConfig: '.artalized/pipelines/home-hello.yaml',
  status: 'registered',
  pack: 'artalized/demo',
);

const _demoHomePipelines = <Pipeline>[_demoHomeHelloPipeline];

// The per-project pipeline catalog every project-aware demo service now
// routes through, so an added (non-seeded) project still gets zero
// pipelines (REQ-UI-089 AC-001 empty state) while the two seeded projects
// each get their own, disjoint set.
const _demoPipelinesByProject = <String, List<Pipeline>>{
  'demo-project': _demoPipelines,
  'demo-project-sandbox': _demoSandboxPipelines,
  'demo-project-home': _demoHomePipelines,
};

// REQ-UI-123: the packs of Demo Project whose pipelines are currently not
// registered. `DemoPacksApiService` keeps it in step with its own list -- it
// is seeded with `noop`, removing a bundled pack adds the pack, installing it
// takes it out -- so a pack's pipelines leave and rejoin Demo Project's
// pipeline list exactly when the real server retires and restores them.
final Set<String> _demoUnregisteredPackNames = {'noop'};

// The bare pack name of a pipeline's `artalized/<pack>` provenance, or null
// for a pipeline that declares none.
String? _demoPackOfPipeline(Pipeline pipeline) => pipeline.pack?.split('/').last;

List<Pipeline> _demoPipelinesForProject(String projectId) {
  final seeded = _demoPipelinesByProject[projectId];
  if (seeded == null) return const <Pipeline>[];
  // bug-006: a copy-into-workspace write always lands in Demo Project's own
  // workspace, so only Demo Project's list picks up `_demoCopiedPipelines`.
  final withCopies = projectId == 'demo-project' && _demoCopiedPipelines.isNotEmpty
      ? [...seeded, ..._demoCopiedPipelines]
      : seeded;
  if (projectId != 'demo-project' || _demoUnregisteredPackNames.isEmpty) {
    return withCopies;
  }
  return [
    for (final pipeline in withCopies)
      if (!_demoUnregisteredPackNames.contains(_demoPackOfPipeline(pipeline)))
        pipeline,
  ];
}

// The project id that owns [pipelineId], or null when it names no pipeline
// in either seeded project's catalog. Used to route a launched run's
// broadcasts (which carry only a pipelineId) to the right project.
String? _demoProjectIdForPipeline(String pipelineId) {
  for (final entry in _demoPipelinesByProject.entries) {
    if (entry.value.any((pipeline) => pipeline.id == pipelineId)) {
      return entry.key;
    }
  }
  return null;
}

// REQ-UI-102 AC-5: shared registry for runs the offline launcher starts, so
// the run id `DemoPipelineLauncherApiService.triggerPipeline` returns
// actually resolves against the monitor fake instead of the
// launch-to-monitor handoff opening a tab that silently falls back to a
// different (seeded) run -- see `PipelineMonitorController.initialize`'s
// `orElse: () => runs.first`. The running-pipelines fake learns about the
// same launch through the `demoLaunchedRuns` relay (REQ-BUG-013 AC-007); the
// launcher feeds both from the one id it mints, so the two can never
// disagree about which runs exist. A module-level singleton rather than a
// field on any one fake, because the launcher, monitor, and
// running-pipelines fakes are constructed independently (`demo_app.dart`)
// and share no other state.
class DemoLaunchedRunRegistry {
  DemoLaunchedRunRegistry._();

  static final DemoLaunchedRunRegistry instance = DemoLaunchedRunRegistry._();

  final Map<String, PipelineRun> _runs = {};
  final Map<String, String> _pipelineIdByRunId = {};
  int _counter = 0;

  /// Registers [launched] as a new running run.
  void register(LaunchedDemoRun launched) {
    _counter++;
    _runs[launched.runId] = PipelineRun(
      id: launched.runId,
      runNumber: _counter,
      branch: 'main',
      status: 'running',
      startedAt: DateTime.now().toUtc().toIso8601String(),
      bindingProfile: 'mock',
    );
    _pipelineIdByRunId[launched.runId] = launched.pipelineId;
  }

  /// Moves a registered run to [status] -- called by the running-pipelines
  /// fake when it drives the launched run to `completed`, so the monitor's
  /// run list agrees with the Runs list and the toast.
  void updateStatus(String runId, String status) {
    final run = _runs[runId];
    if (run == null) return;
    _runs[runId] = PipelineRun(
      id: run.id,
      runNumber: run.runNumber,
      branch: run.branch,
      status: status,
      startedAt: run.startedAt,
      endedAt: status == 'running' ? null : DateTime.now().toUtc().toIso8601String(),
      bindingProfile: run.bindingProfile,
      replayOf: run.replayOf,
      replayComparisonId: run.replayComparisonId,
    );
  }

  /// REQ-PIPELINE-108: registers the run a demo replay launch produced. The
  /// demo has no replay worker, so the run is already `completed`, carrying
  /// the `replay_of` link and the comparison it produced.
  void registerReplay(DemoReplayLaunch replay) {
    _counter++;
    final now = DateTime.now().toUtc().toIso8601String();
    _runs[replay.launch.replayRunId] = PipelineRun(
      id: replay.launch.replayRunId,
      runNumber: _counter,
      branch: 'replay',
      status: 'completed',
      startedAt: now,
      endedAt: now,
      bindingProfile: 'mock',
      replayOf: replay.replayOf,
      replayComparisonId: replay.launch.comparisonId,
    );
    _pipelineIdByRunId[replay.launch.replayRunId] = replay.pipelineId;
  }

  PipelineRun? runFor(String runId) => _runs[runId];

  String? pipelineIdFor(String runId) => _pipelineIdByRunId[runId];

  /// The launched runs of [pipelineId], oldest first.
  List<PipelineRun> runsFor(String? pipelineId) => [
    for (final entry in _runs.entries)
      if (_pipelineIdByRunId[entry.key] == pipelineId) entry.value,
  ];
}

// REQ-BUG-013 AC-007 / REQ-UI-102 AC-5: the DAG a launched demo run
// reports, shared by the running-pipelines fake (the run card's progress)
// and the monitor fake (the canvas) so both render the same graph.
DagSnapshot _demoLaunchedRunDag(LaunchedDemoRun launched) {
  // REQ-UI-138: a run of the audit target shows its own graph, so the deep
  // audit's verdict badges land on nodes that exist.
  if (launched.pipelineId == demoAuditedPipelineId) {
    final status =
        DemoLaunchedRunRegistry.instance.runFor(launched.runId)?.status;
    return demoAuditedDag(launched.runId, finished: status != 'running');
  }
  // Reuse the launched pipeline's own DAG fixture when one is known, so
  // the card's node-progress count is truthful; otherwise a minimal
  // 2-node stand-in.
  final templateDag = switch (launched.pipelineId) {
    'demo-pipeline' => DemoPipelineMonitorApiService._demoMonitorDagSnapshot,
    'demo-sandbox-hello' => _demoSandboxDagSnapshot,
    demoProjectOverlayPipelineId => demoProjectOverlayDag(launched.runId),
    _ => const DagSnapshot(
        runId: '',
        nodes: [
          DagNode(
            id: 'start',
            label: 'Start',
            kind: DagNodeKind.start,
            state: DagNodeState.completed,
          ),
          DagNode(
            id: 'run',
            label: 'Run',
            kind: DagNodeKind.script,
            state: DagNodeState.running,
          ),
        ],
        edges: [DagEdge(source: 'start', target: 'run')],
      ),
  };
  return DagSnapshot(
    runId: launched.runId,
    nodes: templateDag.nodes,
    edges: templateDag.edges,
  );
}

// bug-009: single shared id for the offline demo's one seeded run. The
// overview's running-run row, the monitor's run list, and every monitor
// fixture (DAG, outputs, incidents, streaming) key off this same id so any
// entry path into the monitor lands on a renderable run.
const _demoRunId = 'demo-run-12345678';

// REQ-UI-064 AC-003/AC-005: bindingProfile models the field the run monitor's
// badge renders, so the offline demo exercises it without a live server.
final _demoRunningRun = PipelineRun(
  id: _demoRunId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: _demoAgo(const Duration(minutes: 12)),
  bindingProfile: 'mock',
);

// REQ-PIPELINE-056: a second seeded run that reached a terminal failure,
// carrying the engine's captured reason AND its machine-readable
// classification. Selecting it in the run selector demonstrates the monitor's
// failure banner and its "Node failure" label offline, without changing which
// run the monitor selects by default (run 1, still running).
const _demoFailedRunId = 'demo-run-87654321';
const demoFailedRunId = _demoFailedRunId;

final _demoFailedRun = PipelineRun(
  id: _demoFailedRunId,
  runNumber: 2,
  branch: 'main',
  status: 'failed',
  startedAt: _demoAgo(const Duration(hours: 2, minutes: 2, seconds: 11)),
  endedAt: _demoAgo(const Duration(hours: 2)),
  failureReason:
      "node 'deploy': deploy target unreachable: connection refused on port 8443",
  failureKind: 'node_failure',
  bindingProfile: 'default',
);

// REQ-UI-094 AC-5: a second terminal run so the Runs page's finished history
// shows more than a single row out of the box -- a lone entry would not
// visibly demonstrate it is a *list*. (REQ-UI-099: the entry surface -- since
// REQ-UI-111 the project overview page -- lists no runs; the Runs page is the
// one full list.)
const _demoCompletedRunId = 'demo-run-13579bdf';

final _demoCompletedRun = PipelineRun(
  id: _demoCompletedRunId,
  runNumber: 3,
  branch: 'main',
  status: 'completed',
  startedAt: _demoAgo(const Duration(hours: 3, minutes: 2, seconds: 45)),
  endedAt: _demoAgo(const Duration(hours: 3)),
  bindingProfile: 'mock',
);

// REQ-UI-091 AC 7: a third, statically-seeded terminal run so the Runs/
// Threads page bodies and the Runs page demonstrate all
// three terminal statuses out of the box, without depending on the run
// selector's own Stop-triggered cancellation (a separate, dynamic
// demonstration of the same status -- see `_monitoredRunningRun.cancelRun`
// below) ever having been exercised.
const _demoCancelledRunId = 'demo-run-2468ace0';

final _demoCancelledRun = PipelineRun(
  id: _demoCancelledRunId,
  runNumber: 4,
  branch: 'main',
  status: 'cancelled',
  startedAt: _demoAgo(const Duration(hours: 4, minutes: 1, seconds: 10)),
  endedAt: _demoAgo(const Duration(hours: 4)),
  bindingProfile: 'mock',
);

// REQ-PIPELINE-112: a fifth seeded run that ended `incomplete` -- every node
// ran without an error, but the pipeline's declared deciding node (the
// definition-of-done gate) reported that the work did not meet its bar. It
// carries the run's `failure_reason` ("<node>: <reason>") and its
// `verdict_failed` classification, so the run monitor's amber "did not
// deliver" banner and the Incomplete label render offline, distinct from the
// red failure banner of `_demoFailedRun`.
const _demoIncompleteRunId = 'demo-run-incompl01';

final _demoIncompleteRun = PipelineRun(
  id: _demoIncompleteRunId,
  runNumber: 5,
  branch: 'main',
  status: 'incomplete',
  startedAt: _demoAgo(const Duration(hours: 5, minutes: 1, seconds: 30)),
  endedAt: _demoAgo(const Duration(hours: 5)),
  failureReason:
      'phase_7_definition_of_done: open-feedback: 2 open findings remain',
  failureKind: 'verdict_failed',
  bindingProfile: 'mock',
);

// REQ-PLATFORM-075 AC 5: a run refused by startup validation. The engine
// stamped it `failed` / `configuration_error` before any node ran, so it has
// no node runs, yet it stays listed in the Runs page like any finished run.
// The one place this fixture lives: the run monitor's refused-run view reads
// the same run.
const demoRefusedRunId = 'demo-run-refused01';

final demoRefusedRun = PipelineRun(
  id: demoRefusedRunId,
  runNumber: 6,
  branch: 'main',
  status: 'failed',
  startedAt: _demoAgo(const Duration(hours: 6, seconds: 2)),
  endedAt: _demoAgo(const Duration(hours: 6)),
  failureReason:
      "node 'classify_intent': model 'haiku' is not among the platform "
      'default tiers or the project overrides (field=model)',
  failureKind: 'configuration_error',
  validationErrors: [
    StartupValidationError(
      reason:
          "node 'classify_intent': model 'haiku' is not among the platform "
          'default tiers or the project overrides (field=model)',
      remedy:
          'Use one of the platform tiers (haiku, sonnet, opus) or add the '
          'alias to .artalized/llm_model_mapping.json.',
    ),
  ],
  bindingProfile: 'default',
);

// REQ-PLATFORM-075 AC 4: the refused run's DAG, as the server serves it for a
// run that started no node -- every node idle, none started.
const _demoRefusedRunDagSnapshot = DagSnapshot(
  runId: demoRefusedRunId,
  nodes: [
    DagNode(
      id: 'classify_intent',
      label: 'Classify the intent',
      kind: DagNodeKind.agent,
      state: DagNodeState.idle,
    ),
    DagNode(
      id: 'build',
      label: 'Build',
      kind: DagNodeKind.script,
      state: DagNodeState.idle,
    ),
  ],
  edges: [DagEdge(source: 'classify_intent', target: 'build')],
);

// REQ-UI-099 AC-001/AC-004: a second pipeline's runs -- one still running and
// one completed -- so the Runs page's pipeline filter and the sidebar's
// "Jump to run" search have more than one pipeline to narrow across. Both
// belong to the fan-out reference pipeline; run numbers are per pipeline.
const _demoFanoutPipelineId = 'demo-example-fan-out-static';
const _demoFanoutCompletedRunId = 'demo-run-fanout01';
const _demoFanoutRunningRunId = 'demo-run-fanout02';

final _demoFanoutCompletedRun = PipelineRun(
  id: _demoFanoutCompletedRunId,
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: _demoAgo(const Duration(hours: 1, minutes: 3, seconds: 20)),
  endedAt: _demoAgo(const Duration(hours: 1)),
  bindingProfile: 'mock',
);

final _demoFanoutRunningRun = PipelineRun(
  id: _demoFanoutRunningRunId,
  runNumber: 2,
  branch: 'main',
  status: 'running',
  startedAt: _demoAgo(const Duration(minutes: 3)),
  bindingProfile: 'mock',
);

// REQ-UI-113: the nested run the monitor can step into (see
// demo_nested_run.dart). Reachable through its pipeline's run list and the
// monitor; kept out of the overview's running/terminal aggregates so the
// other demo surfaces' counts are unchanged.
final _demoNestedRun = PipelineRun(
  id: demoNestedRunId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: _demoAgo(const Duration(minutes: 2)),
  bindingProfile: 'mock',
);

// REQ-PLATFORM-053: the skill-to-pipeline run waiting at its review gate (see
// demo_skill_to_pipeline_run.dart); like the nested run above, reachable only
// through its own pipeline.
final _demoSkillToPipelineRun = PipelineRun(
  id: demoSkillToPipelineRunId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: _demoAgo(const Duration(minutes: 2)),
  bindingProfile: 'mock',
);

// REQ-BUG-021: the completed fan-out run (see demo_fan_out_run.dart), reachable
// through its pipeline's monitor and kept out of the overview's running/terminal
// aggregates so the other demo surfaces' counts are unchanged.
final _demoFanOutItemRunsRun = PipelineRun(
  id: demoFanOutRunId,
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: _demoAgo(const Duration(minutes: 6)),
  endedAt: _demoAgo(const Duration(minutes: 5)),
  bindingProfile: 'default',
);

// REQ-BUG-041: the completed lifecycle run (see demo_lifecycle_run.dart),
// reachable through its pipeline's monitor and kept out of the overview's
// running/terminal aggregates so the other demo surfaces' counts are unchanged.
final _demoLifecycleRun = PipelineRun(
  id: demoLifecycleRunId,
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: _demoAgo(const Duration(hours: 2, minutes: 40)),
  endedAt: _demoAgo(const Duration(hours: 1, minutes: 50)),
  bindingProfile: 'default',
);

// REQ-UI-131: the grouped run in progress (see demo_grouped_run.dart), reachable
// through its pipeline's monitor and kept out of the overview's running/terminal
// aggregates so the other demo surfaces' counts are unchanged.
final _demoGroupedRun = PipelineRun(
  id: demoGroupedRunId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: _demoAgo(const Duration(minutes: 3)),
  bindingProfile: 'mock',
);

// REQ-PIPELINE-107: a completed run of the audit target whose per-run audit
// was recorded before the server removed that audit, so the monitor's audit
// header, findings pane and node history show recorded verdicts. Reachable
// only through that pipeline's monitor; kept out of the overview's
// running/terminal aggregates so the other demo surfaces' counts are unchanged.
final _demoSeededAuditedRun = PipelineRun(
  id: demoSeededAuditedRunId,
  runNumber: 8,
  branch: 'main',
  status: 'completed',
  startedAt: _demoAgo(const Duration(minutes: 9)),
  endedAt: _demoAgo(const Duration(minutes: 8)),
  bindingProfile: 'mock',
);

// REQ-UI-138: the runs before it, spread over days so the pipeline audit has a
// history to judge and a time window has something to leave out.
final _demoAuditTargetHistory = [
  for (var number = _demoSeededAuditedRun.runNumber - 1; number > 0; number--)
    PipelineRun(
      id: 'demo-run-audit-history-$number',
      runNumber: number,
      branch: 'main',
      status: 'completed',
      startedAt: _demoAgo(
        Duration(hours: 20 * (_demoSeededAuditedRun.runNumber - number)),
      ),
      endedAt: _demoAgo(
        Duration(hours: 20 * (_demoSeededAuditedRun.runNumber - number) - 1),
      ),
      bindingProfile: 'mock',
    ),
];

// REQ-BUG-013 SHELL-10: Demo Sandbox's own seeded run, distinct from every
// Demo Project run id above.
const _demoSandboxRunId = 'demo-run-sbx00001';

final _demoSandboxRun = PipelineRun(
  id: _demoSandboxRunId,
  runNumber: _demoSandboxHistoryCount + 1,
  branch: 'main',
  status: 'running',
  startedAt: _demoAgo(const Duration(minutes: 5)),
  bindingProfile: 'mock',
);

// REQ-BUG-039: more finished runs than one history page holds, so the Runs page
// shows the "N+" count and loads the rest. Newest first.
const _demoSandboxHistoryCount = 22;

final _demoSandboxHistory = [
  for (var number = _demoSandboxHistoryCount; number > 0; number--)
    PipelineRun(
      id: 'demo-run-sbxh${'$number'.padLeft(3, '0')}',
      runNumber: number,
      branch: 'main',
      status: 'completed',
      startedAt: _demoAgo(
        Duration(hours: _demoSandboxHistoryCount + 1 - number),
      ),
      endedAt: _demoAgo(
        Duration(hours: _demoSandboxHistoryCount + 1 - number, minutes: -2),
      ),
      bindingProfile: 'mock',
    ),
];

// The finished form of [_demoSandboxDagSnapshot], for a run of the history.
DagSnapshot _demoSandboxFinishedDag(String runId) => DagSnapshot(
  runId: runId,
  nodes: [
    for (final node in _demoSandboxDagSnapshot.nodes)
      DagNode(
        id: node.id,
        label: node.label,
        kind: node.kind,
        state: DagNodeState.completed,
        resource: node.resource,
      ),
  ],
  edges: _demoSandboxDagSnapshot.edges,
);

// A small, named DAG for the Sandbox run, mirroring `_demoSandboxHelloYaml`'s
// two real nodes, so the monitor and the compact run card both show a
// truthful node count for the Sandbox project instead of an empty snapshot.
const _demoSandboxDagSnapshot = DagSnapshot(
  runId: _demoSandboxRunId,
  nodes: [
    DagNode(
      id: 'greet',
      label: 'Greet',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      resource: 'greet.py',
    ),
    DagNode(
      id: 'review',
      label: 'Review',
      kind: DagNodeKind.hitl,
      state: DagNodeState.running,
      resource: 'reviewer',
    ),
  ],
  edges: [DagEdge(source: 'greet', target: 'review')],
);

// REQ-PIPELINE-129: the Decision Form demo run, paused at its review gate.
// Reachable from the pipeline's own monitor only (it is deliberately not a
// seeded running run, so the shell's active-run and waiting aggregates keep
// their values); the gate's decision form is served by
// [DemoPipelineMonitorApiService].
const _demoDecisionFormPipelineId = 'demo-decision-form';
const _demoDecisionFormRunId = 'demo-run-dform001';
const _demoDecisionFormGateNodeId = 'gate';
const _demoDecisionFormGateNodeRunId = 'nr-demo-decision-gate';

final _demoDecisionFormRun = PipelineRun(
  id: _demoDecisionFormRunId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: _demoAgo(const Duration(minutes: 3)),
  bindingProfile: 'mock',
);

const _demoDecisionFormDagSnapshot = DagSnapshot(
  runId: _demoDecisionFormRunId,
  nodes: [
    DagNode(
      id: 'begin',
      label: 'Begin',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'check_recipe',
      label: 'Check the recipe',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: _demoDecisionFormGateNodeId,
      label: 'Review the recipe',
      kind: DagNodeKind.review,
      state: DagNodeState.hitlNeeded,
    ),
    DagNode(
      id: 'publish',
      label: 'Publish the recipe',
      kind: DagNodeKind.script,
      state: DagNodeState.idle,
    ),
  ],
  edges: [
    DagEdge(source: 'begin', target: 'check_recipe'),
    DagEdge(source: 'check_recipe', target: _demoDecisionFormGateNodeId),
    DagEdge(source: _demoDecisionFormGateNodeId, target: 'publish'),
  ],
);

// The gate's `review` content block, the same shape the engine stores and the
// server serves (`ui/integration_test/fixtures/decision_form_review_wire.json`
// is the captured real row), so the offline demo exercises the real parser.
final _demoDecisionFormReviewBlocks = <dynamic>[
  {
    'type': 'review',
    'producer_node_id': 'check_recipe',
    'in_band_output': jsonEncode({
      'rows': [
        {
          'item': 'flour',
          'note': '500 g',
          'decision': 'keep',
          'comment': '',
        },
        {
          'item': 'butter',
          'note': '250 g',
          'decision': 'keep',
          'comment': '',
        },
        {
          'item': 'sugar',
          'note': '100 g',
          'decision': 'drop',
          'comment': 'too sweet',
        },
      ],
    }),
    'out_of_band_paths': <String>[],
    'in_band': true,
    'output_schema': {
      'rows': {'type': 'list', 'required': true},
    },
    'decision_form': {
      'rows': 'rows',
      'label': 'item',
      'context': 'note',
      'choice': {
        'key': 'decision',
        'choices': ['keep', 'swap', 'drop'],
      },
      'text_fields': ['comment'],
    },
  },
];

const _demoDecisionFormPromptText =
    "Review requested for the output of node 'check_recipe'";

// One rejected proposal of the Editor Fix Helper (a rejected gate is a
// `runs.cancel`, so the run ends `cancelled` and `apply` never runs). Seeded
// so the helper's monitor is reachable offline (its overview row's last-run
// cell) and shows that a pipeline that is not user-invocable offers no
// Run/Restart, only a hint naming the editor's error banner.
const _demoFixHelperRunId = 'demo-run-fix00001';

final _demoFixHelperRun = PipelineRun(
  id: _demoFixHelperRunId,
  runNumber: 1,
  branch: 'main',
  status: 'cancelled',
  startedAt: _demoAgo(const Duration(minutes: 20, seconds: 40)),
  endedAt: _demoAgo(const Duration(minutes: 20)),
  bindingProfile: 'mock',
);

// The helper's six nodes as that rejected run left them.
const _demoFixHelperDagSnapshot = DagSnapshot(
  runId: _demoFixHelperRunId,
  nodes: [
    DagNode(
      id: 'begin',
      label: 'Begin',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'stage',
      label: 'Validate the request and read the target',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      resource: 'fix_helper_pipeline.py',
    ),
    DagNode(
      id: 'propose',
      label: 'Propose a fix',
      kind: DagNodeKind.agent,
      state: DagNodeState.completed,
      resource: 'fix-helper-propose',
    ),
    DagNode(
      id: 'render',
      label: 'Build the proposed content and diff',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      resource: 'fix_helper_pipeline.py',
    ),
    DagNode(
      id: 'gate',
      label: 'Review the proposed fix',
      kind: DagNodeKind.review,
      state: DagNodeState.cancelled,
    ),
    DagNode(
      id: 'apply',
      label: 'Write the approved fix',
      kind: DagNodeKind.script,
      state: DagNodeState.skipped,
      resource: 'fix_helper_pipeline.py',
    ),
  ],
  edges: [
    DagEdge(source: 'begin', target: 'stage'),
    DagEdge(source: 'stage', target: 'propose'),
    DagEdge(source: 'propose', target: 'render'),
    DagEdge(source: 'render', target: 'gate'),
    DagEdge(source: 'gate', target: 'apply'),
  ],
);

// REQ-UI-134: the failed run the AI helper has a fix for (demo_run_fix.dart).
final _demoFailingScriptRun = demoFailingScriptRun(
  startedAt: _demoAgo(const Duration(minutes: 15, seconds: 2)),
  endedAt: _demoAgo(const Duration(minutes: 15)),
);

// REQ-UI-114: a run of the Agent Watchdog reference example caught while the
// watchdog recovers its failed `deploy` node -- the recovering card with its
// "attempt 1 of 2" marker, the original failure in the detail panel and the
// run header's "Agent Watchdog recovery in progress" line. The example's
// `watchdog:` block declares `max_attempts: 2` with a skill binding.
const _demoWatchdogRecoveringRunId = 'demo-run-wdrec001';

final _demoWatchdogRecoveringRun = PipelineRun(
  id: _demoWatchdogRecoveringRunId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: _demoAgo(const Duration(minutes: 1, seconds: 10)),
  bindingProfile: 'mock',
);

const _demoWatchdogRecoveringDagSnapshot = DagSnapshot(
  runId: _demoWatchdogRecoveringRunId,
  nodes: [
    DagNode(
      id: 'main',
      label: 'Main',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'deploy',
      label: 'Deploy',
      kind: DagNodeKind.script,
      state: DagNodeState.recovering,
      resource: 'deploy.sh',
      failureReason: 'deploy: target host refused the release (exit 1)',
      elapsedSeconds: 4.2,
      recovery: NodeRecovery(attempt: 1, maxAttempts: 2, binding: 'skill'),
    ),
    DagNode(
      id: 'announce',
      label: 'Announce',
      kind: DagNodeKind.script,
      state: DagNodeState.idle,
      resource: 'announce.sh',
    ),
  ],
  edges: [
    DagEdge(source: 'main', target: 'deploy'),
    DagEdge(source: 'deploy', target: 'announce'),
  ],
);

// REQ-UI-116: the failed run of the `example-watchdog-repair` reference
// pipeline whose `deploy` node carries an Agent Watchdog repair run the monitor
// can open (see demo_watchdog_repair_run.dart). Reachable through its
// pipeline's run list and the monitor only, so the overview's aggregates are
// unchanged.
final _demoWatchdogRepairRun = PipelineRun(
  id: demoWatchdogRepairRunId,
  runNumber: 1,
  branch: 'main',
  status: 'failed',
  startedAt: _demoAgo(const Duration(minutes: 9)),
  endedAt: _demoAgo(const Duration(minutes: 8)),
  bindingProfile: 'mock',
);

// REQ-PIPELINE-123: a completed run of `example-watchdog-integration` whose
// `deploy` node the watchdog recovered with a proven repair, and the run of
// `example-watchdog-integrate` the server started for that repair's finding.
// The recovered node's detail card links to the second run, so the link
// resolves offline.
const _demoWatchdogIntegrationRunId = 'demo-run-wdint001';
const _demoWatchdogIntegrateRunId = 'demo-run-wdint002';

final _demoWatchdogIntegrationRun = PipelineRun(
  id: _demoWatchdogIntegrationRunId,
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: _demoAgo(const Duration(minutes: 9, seconds: 40)),
  endedAt: _demoAgo(const Duration(minutes: 9, seconds: 10)),
  bindingProfile: 'mock',
);

final _demoWatchdogIntegrateRun = PipelineRun(
  id: _demoWatchdogIntegrateRunId,
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: _demoAgo(const Duration(minutes: 9)),
  endedAt: _demoAgo(const Duration(minutes: 8, seconds: 55)),
  bindingProfile: 'mock',
);

const _demoWatchdogIntegrationDagSnapshot = DagSnapshot(
  runId: _demoWatchdogIntegrationRunId,
  nodes: [
    DagNode(
      id: 'main',
      label: 'Main',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'deploy',
      label: 'Deploy',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      resource: 'flaky-deploy.sh',
      elapsedSeconds: 6.4,
    ),
    DagNode(
      id: 'announce',
      label: 'Announce',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      resource: 'announce.sh',
      elapsedSeconds: 0.2,
    ),
  ],
  edges: [
    DagEdge(source: 'main', target: 'deploy'),
    DagEdge(source: 'deploy', target: 'announce'),
  ],
);

const _demoWatchdogIntegrateDagSnapshot = DagSnapshot(
  runId: _demoWatchdogIntegrateRunId,
  nodes: [
    DagNode(
      id: 'begin',
      label: 'Begin',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'integrate',
      label: 'Read the repair finding',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      elapsedSeconds: 0.3,
    ),
  ],
  edges: [DagEdge(source: 'begin', target: 'integrate')],
);

// The recovered `deploy` node run's output as `runs.get` serves it: the
// recovered marker, plus the `integration` object the server recorded after
// the run ended.
final _demoWatchdogIntegrationNodeOutputs = <String, NodeOutput>{
  'deploy': ScriptNodeOutput(
    stdout: 'deployed release 1.4.2 from the patched copy',
    stderr: '',
    recoveredByWatchdog: true,
    watchdogConfidence: 0.91,
    integration: const NodeIntegration(
      status: NodeIntegration.started,
      pipeline: 'reference:example-watchdog-integrate',
      integrationRunId: _demoWatchdogIntegrateRunId,
      findingPath: '.artalized/findings/deploy.json',
    ),
  ),
};

// REQ-BUG-013 AC-001: every run id the offline demo serves, exposed for
// `demo_services_run_ids_test.dart` to assert uniqueness over -- test-only,
// not a production surface. `_demoTickerRunId` is included even though it is
// declared further down this file (Dart top-level identifiers resolve
// file-wide regardless of declaration order).
@visibleForTesting
List<String> get demoRunIdsForTesting => [
  _demoRunId,
  _demoDecisionFormRunId,
  _demoFailedRunId,
  _demoCompletedRunId,
  _demoCancelledRunId,
  _demoIncompleteRunId,
  demoRefusedRunId,
  _demoFanoutCompletedRunId,
  _demoFanoutRunningRunId,
  demoNestedRunId,
  demoSkillToPipelineRunId,
  demoFanOutRunId,
  demoLifecycleRunId,
  demoGroupedRunId,
  _demoTickerRunId,
  _demoSandboxRunId,
  for (final run in _demoSandboxHistory) run.id,
  _demoFixHelperRunId,
  demoFailingScriptRunId,
  _demoWatchdogRecoveringRunId,
  demoWatchdogRepairRunId,
  _demoWatchdogIntegrationRunId,
  _demoWatchdogIntegrateRunId,
];

// REQ-UI-070: the shared incident backlog fixture -- one list read by both
// [DemoPipelineMonitorApiService] (the single-run Failure Detail block,
// filtered by runId) and [DemoIncidentsApiService] (the cross-run backlog
// view, unfiltered), so the two surfaces can never drift apart. Deliberately
// spans more than one run of `demo-pipeline` (the running _demoRunId and the
// terminal _demoFailedRunId, both already wired to the same DAG fixture) and
// more than one pipeline, demonstrating the "multi-run backlog" AC-005 asks
// for. The cross-pipeline rows carry `nodeId: null` -- a legitimate run-level
// incident per the Incident model's own doc comment -- rather than a nodeId
// belonging to a DAG the offline demo does not otherwise model, so every row
// still navigates to a real, DAG-matching run when tapped. Mutable so
// `resolveIncident` can flip an entry in place, mirroring the server's
// persisted store.
final List<Incident> _demoIncidentsBacklog = [
  Incident(
    id: 1,
    runId: _demoRunId,
    pipelineId: 'demo-pipeline',
    nodeId: 'deploy',
    nodeType: 'script',
    failureReason: 'Deploy failed: exited non-zero',
    outputDetail:
        '{"kind": "script", "stdout": "deploying...", '
        '"stderr": "connection refused on port 8080"}',
    severity: 'error',
    resolved: false,
    suggestedFix: 'Check that the deploy target is reachable.',
    occurrenceCount: 3,
    createdAt: _demoAgo(const Duration(hours: 30)),
    lastOccurredAt: _demoAgo(const Duration(hours: 6)),
  ),
  Incident(
    id: 2,
    runId: _demoRunId,
    pipelineId: 'demo-pipeline',
    nodeId: 'deploy',
    nodeType: 'script',
    failureReason: 'Deploy failed: missing credentials',
    outputDetail: null,
    severity: 'warning',
    resolved: true,
    suggestedFix: null,
    occurrenceCount: 1,
    createdAt: _demoAgo(const Duration(days: 3)),
    lastOccurredAt: _demoAgo(const Duration(days: 3)),
  ),
  // A second run of the same pipeline -- demonstrates cross-run listing
  // within one pipeline (AC-001/AC-005). Same failed node ('deploy') as the
  // running demo run above; the demo's monitor DAG fixture is static and
  // renders 'deploy' as failed regardless of which run is selected.
  Incident(
    id: 3,
    runId: _demoFailedRunId,
    pipelineId: 'demo-pipeline',
    nodeId: 'deploy',
    nodeType: 'script',
    failureReason: 'Deploy failed: deploy target unreachable',
    outputDetail:
        '{"kind": "script", "stdout": "deploying...", '
        '"stderr": "connection refused on port 8443"}',
    severity: 'error',
    resolved: false,
    suggestedFix: 'Check that the deploy target is reachable.',
    occurrenceCount: 5,
    createdAt: _demoAgo(const Duration(hours: 2, minutes: 3)),
    lastOccurredAt: _demoAgo(const Duration(hours: 2)),
  ),
  // Cross-pipeline, run-level (no single failing node) incidents -- exercise
  // the pipeline filter and the "more than one pipeline" half of AC-001/
  // AC-005 without inventing a DAG fixture for these other demo pipelines.
  Incident(
    id: 4,
    runId: _demoRunId,
    pipelineId: 'demo-example-fan-out-static',
    nodeId: null,
    nodeType: null,
    failureReason: 'Fan-out branch "beta" failed: worker exited early',
    outputDetail: null,
    severity: 'warning',
    resolved: false,
    suggestedFix: null,
    occurrenceCount: 1,
    createdAt: _demoAgo(const Duration(hours: 18)),
    lastOccurredAt: _demoAgo(const Duration(hours: 18)),
  ),
  Incident(
    id: 5,
    runId: _demoFailedRunId,
    pipelineId: 'demo-git-ops-commit',
    nodeId: null,
    nodeType: null,
    failureReason: 'commit failed: nothing to commit',
    outputDetail: null,
    severity: 'info',
    resolved: true,
    suggestedFix: null,
    occurrenceCount: 2,
    createdAt: _demoAgo(const Duration(days: 5)),
    lastOccurredAt: _demoAgo(const Duration(days: 5)),
  ),
  // REQ-BUG-013 SHELL-10: Demo Sandbox's own incident, on its own run and
  // pipeline -- keeps the Sandbox project's incidents disjoint from Demo
  // Project's so `IncidentsController`'s per-project scoping is exercised
  // with a genuinely different set rather than an empty one.
  Incident(
    id: 6,
    runId: _demoSandboxRunId,
    pipelineId: 'demo-sandbox-hello',
    nodeId: 'review',
    nodeType: 'hitl',
    failureReason: 'Review flagged: greeting missing localization',
    outputDetail: null,
    severity: 'warning',
    resolved: false,
    suggestedFix: 'Add a localized greeting variant before shipping.',
    occurrenceCount: 1,
    createdAt: _demoAgo(const Duration(minutes: 30)),
    lastOccurredAt: _demoAgo(const Duration(minutes: 30)),
  ),
  // Mirrors the incident escalation demo: the consumer handed this incident
  // to the feedback workflow and then closed it out through the contract's
  // optional `incidents.resolve`, so the row is resolved and does not move
  // the open-incident badge. Run-level (nodeId null) to avoid a DAG fixture.
  Incident(
    id: 7,
    runId: _demoFailedRunId,
    pipelineId: 'incident-escalation',
    nodeId: null,
    nodeType: null,
    failureReason: 'Escalation demo: worker exited non-zero',
    outputDetail: null,
    severity: 'error',
    resolved: true,
    suggestedFix: null,
    occurrenceCount: 1,
    createdAt: _demoAgo(const Duration(hours: 1)),
    lastOccurredAt: _demoAgo(const Duration(hours: 1)),
  ),
  // REQ-UI-115: the Agent Watchdog considered these two failures and
  // deliberately did not attempt recovery. Mirrors the engine's own notes and
  // the server's `watchdog_not_attempted` wire object: an environmental class
  // (the `agent-watchdog-environmental` demo pipeline's `push_release`) and a
  // run budget cap reached before the first attempt.
  Incident(
    id: 8,
    runId: _demoRunId,
    pipelineId: 'demo-pipeline',
    nodeId: 'push_release',
    nodeType: 'script',
    failureReason: 'git push failed: fatal: Authentication failed',
    outputDetail: null,
    severity: 'error',
    resolved: false,
    suggestedFix:
        'configuration finding: failure class git_remote_unavailable: a git '
        'remote is unreachable or rejected the node\'s authentication -- fix '
        'the remote or its credentials; no code edit can repair it; not '
        'attempted by Agent Watchdog recovery',
    attempts: 0,
    watchdogNotAttempted: const WatchdogNotAttempted(
      reason: WatchdogNotAttempted.reasonEnvironmentalClass,
      failureClass: 'git_remote_unavailable',
      detail:
          'a git remote is unreachable or rejected the node\'s authentication '
          '-- fix the remote or its credentials; no code edit can repair it',
      summary:
          'Agent Watchdog recovery not attempted: environmental failure class '
          'git_remote_unavailable: a git remote is unreachable or rejected the '
          'node\'s authentication -- fix the remote or its credentials; no code '
          'edit can repair it',
    ),
    occurrenceCount: 1,
    createdAt: _demoAgo(const Duration(minutes: 50)),
    lastOccurredAt: _demoAgo(const Duration(minutes: 50)),
  ),
  Incident(
    id: 9,
    runId: _demoRunId,
    pipelineId: 'demo-pipeline',
    nodeId: 'publish_docs',
    nodeType: 'script',
    failureReason: 'Publish docs failed: exited non-zero',
    outputDetail: null,
    severity: 'error',
    resolved: false,
    suggestedFix:
        'agent watchdog diagnosis: agent watchdog run budget cap reached '
        '(5000/5000 tokens) before this attempt started; action attempted: '
        'skip recovery attempt (budget cap); outcome: failed; attempts: 0; '
        'budget_consumed: unmeasured',
    attempts: 0,
    watchdogNotAttempted: const WatchdogNotAttempted(
      reason: WatchdogNotAttempted.reasonBudgetCap,
      detail: '5000/5000 tokens',
      summary:
          'Agent Watchdog recovery not attempted: run budget cap reached '
          'before the first attempt (5000/5000 tokens).',
    ),
    occurrenceCount: 1,
    createdAt: _demoAgo(const Duration(minutes: 45)),
    lastOccurredAt: _demoAgo(const Duration(minutes: 45)),
  ),
];

// REQ-CLI-018 — the ambient invocation context a terminal-triggered run
// (`ai terminal-context`) carries: the caller's worktree, branch, and owning
// repository root, plus the server-resolved execution directory (execCwd).
// Fabricated here so the offline demo can surface a terminal-triggered run's
// context the way the live server persists it in the run row's
// `invocation_context` column. Field names mirror the shared
// InvocationContext contract (the UI-side source of truth for REQ-UI-063).
const _demoInvocationContext = InvocationContext(
  cwd: '/home/dev/project/.worktrees/feature-login',
  branch: 'feature/login',
  worktree: '/home/dev/project/.worktrees/feature-login',
  repoRoot: '/home/dev/project',
  execCwd: '/home/dev/project/.worktrees/feature-login',
);

// REQ-PLATFORM-026 AC-002 — adding a project installs its declared packs, and a
// pipeline that fails validation is skipped while the rest of its pack still
// registers. The offline demo seeds one such failure so the add-project flow's
// warning path is exercised without a server.
const _demoPackPipelineError = PackPipelineError(
  pack: 'git-ops',
  pipeline: 'broken.yaml',
  reason: "hitl node 'review' declares no prompt",
);

// bug-001/bug-002: the offline demo's project service needs real in-memory
// state -- a fixed [_demoProject] singleton can neither retain an added
// project across the post-add reload nor detect a rename collision against a
// second project, so AC-003's inline collision error was unreachable offline.
class DemoProjectApiService implements ProjectApiService {
  DemoProjectApiService({this.activeEndpoint});

  /// REQ-UI-108: when set, each saved demo endpoint serves its own project
  /// list so a server switch visibly swaps the data.
  final DemoActiveEndpoint? activeEndpoint;

  final Map<String, List<Project>> _projectsByEndpoint = {};

  List<Project> get _projects {
    final endpointId = activeEndpoint?.id ?? DemoActiveEndpoint.laptopId;
    return _projectsByEndpoint.putIfAbsent(
      endpointId,
      () => demoProjectsForEndpoint(endpointId),
    );
  }

  // REQ-UI-089 AC-003: a real server round-trip is never this fast; without
  // some latency here `ProjectListController.isLoading` flips true->false
  // within the same microtask, so the no-project workbench's loading state -- a
  // correctly-wired but otherwise unobservable frame -- never has a chance
  // to reach the screen.
  @override
  Future<List<Project>> loadProjects() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return List.of(_projects);
  }

  // REQ-FEATURE-003: workspace paths ending in this suffix simulate a
  // corrupt/outdated `.artalized/` on the first `add_project` attempt, so the
  // demo can exercise the repair prompt without a real broken workspace on
  // disk. Recorded once `repairProjectConfig` "runs" for the path, mirroring
  // the real server's repair-then-retry contract (AC-002) -- membership is
  // permanent (never removed), so the auto-retry `addProject` that follows a
  // repair succeeds instead of re-throwing and re-opening the repair prompt.
  static const _demoRepairableSuffix = '/needs-repair';
  final Set<String> _repairedWorkspaces = {};

  // A workspace path ending in this suffix simulates a repository whose
  // `.artalized/` is already tracked, so the offline demo shows the server's
  // tracked-files warning.
  static const _demoAlreadyTrackedSuffix = '/already-tracked';

  @override
  Future<AddProjectResult> addProject(
    String name,
    String workspacePath, {
    String ignoreMode = 'tracked',
    String? configRoot,
  }) async {
    if (workspacePath.endsWith(_demoRepairableSuffix) &&
        !_repairedWorkspaces.contains(workspacePath)) {
      throw ProjectApiException(
        'Workspace has an invalid Artalized configuration (corrupt): '
        'VERSION file missing',
        code: 'invalid_config',
        kind: 'corrupt',
        details: 'VERSION file missing',
        workspacePath: workspacePath,
      );
    }
    // Mirrors the server's config_root validation so the offline demo rejects
    // the same inputs with the same structured codes.
    if (configRoot != null) {
      if (!configRoot.startsWith('/') && !configRoot.startsWith('~')) {
        throw ProjectApiException(
          'config_root must be an absolute path',
          code: 'config_root_not_absolute',
          field: 'config_root',
        );
      }
      if (_projects.any((project) => project.configRoot == configRoot)) {
        throw ProjectApiException(
          "config_root overlaps another registration's root",
          code: 'config_root_in_use',
          field: 'config_root',
        );
      }
    }
    final now = DateTime.now().toUtc().toIso8601String();
    var newProjectNumber = _projects.length;
    while (_projects.any((p) => p.id == 'demo-project-$newProjectNumber')) {
      newProjectNumber++;
    }
    final newProjectId = 'demo-project-$newProjectNumber';
    _projects.add(
      Project(
        id: newProjectId,
        name: name,
        workspacePath: workspacePath,
        createdAt: now,
        updatedAt: now,
        status: 'idle',
        ownerId: _demoProject.ownerId,
        ignoreMode: ignoreMode,
        configRoot: configRoot,
      ),
    );
    final warnings = <String>[
      if (ignoreMode == 'local-exclude' &&
          workspacePath.endsWith(_demoAlreadyTrackedSuffix))
        '.artalized/ already contains tracked files; excluding it does not '
            'untrack them. Run `git rm -r --cached .artalized` to untrack.',
    ];
    return AddProjectResult(
      projectId: newProjectId,
      packsInstalled: const ['reference', 'git-ops'],
      pipelinesRegistered: 2,
      pipelineErrors: const [_demoPackPipelineError],
      ignoreMode: ignoreMode,
      warnings: warnings,
      configRoot: configRoot,
    );
  }

  // REQ-UI-075: only `name` (and `updatedAt`) change on the renamed project;
  // `id`, `workspacePath`, `createdAt` and `ownerId` are carried through
  // unchanged, mirroring the live server's contract offline. A name already
  // held by another in-memory project is rejected the same way the real
  // server's `projects.name NOT NULL UNIQUE` constraint is (bug-001):
  // `ProjectCollisionError` in server/artalized_server/state.py formats
  // `"Project {field} already exists: {value!r}"` with `field == 'name'`,
  // reproduced verbatim here so the offline demo throws the exact
  // [ProjectApiException] shape the rename dialog's inline error path
  // expects.
  @override
  Future<Project> renameProject(String projectId, String newName) async {
    final index = _projects.indexWhere((p) => p.id == projectId);
    if (index == -1) {
      throw ProjectApiException(
        'No project with id ${_quote(projectId)}',
        field: 'project_id',
      );
    }
    if (_projects[index].home) {
      throw ProjectApiException(
        'The home project cannot be renamed',
        field: 'project_id',
        code: 'home_project_immutable',
      );
    }
    final collision = _projects.any(
      (p) => p.id != projectId && p.name == newName,
    );
    if (collision) {
      throw ProjectApiException(
        'Project name already exists: ${_quote(newName)}',
        field: 'name',
      );
    }
    final renamed = _projects[index].copyWith(
      name: newName,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    _projects[index] = renamed;
    return renamed;
  }

  // REQ-UI-076: deregistration only. The offline demo has no workspace on disk
  // to preserve, so what it mirrors is the wire contract: the project leaves
  // the in-memory list and the call reports what it cleared, matching the live
  // server's `project_removed` payload (`pipelines_removed` /
  // `allowlist_entries_removed`). The demo project's seeded pipelines stand in
  // for the registrations the real removal deletes.
  @override
  Future<RemoveProjectResult> removeProject(String projectId) async {
    final index = _projects.indexWhere((p) => p.id == projectId);
    if (index == -1) {
      throw ProjectApiException(
        'No project with id ${_quote(projectId)}',
        field: 'project_id',
      );
    }
    if (_projects[index].home) {
      throw ProjectApiException(
        'The home project cannot be removed',
        field: 'project_id',
        code: 'home_project_immutable',
      );
    }
    final removed = _projects.removeAt(index);
    return RemoveProjectResult(
      projectId: removed.id,
      name: removed.name,
      pipelinesRemoved: _demoPipelinesForProject(removed.id).length,
      allowlistEntriesRemoved: 0,
    );
  }

  @override
  Future<void> repairProjectConfig(String workspacePath) async {
    _repairedWorkspaces.add(workspacePath);
  }
}

// Mirrors Python's `!r` repr for a plain string, matching the exact wording
// `ProjectCollisionError.__init__` produces server-side.
String _quote(String value) => "'$value'";

// REQ-FEATURE-001 — the packs the demo project can use, mirroring the packs
// its seeded pipelines carry provenance for (`_demoFanoutPipeline` /
// `_demoFanoutDynamicPipeline` from `reference`, `_demoGitCommitPipeline`
// from `git-ops`): dropping either offline would otherwise leave a demo
// pipeline pointing at a pack the packs screen claims is gone. `github-ops`
// is listed for the same reason: `_demoGitHubOpenPullRequestPipeline` carries
// its provenance.
//
// REQ-PLATFORM-031: `reference` is first-party. It resolves from the platform
// rather than being installed, which is why the list also carries it without
// any install having happened — the live server reports exactly the same thing
// for a workspace with an empty `.artalized/packs/` (authored) and
// `.artalized/packs-fetched/` (fetched).
//
// REQ-PACK-024: `git-ops` and `github-ops` are not. Each is released from its own
// repository (Artalized/git-ops, Artalized/github-ops) as a signed artifact,
// and `demo/setup.sh` declares the release's block and installs it into
// `.artalized/packs-fetched/` after verifying its signature against the trusted
// Artalized publisher key -- so both carry the "Verified" badge, signed by
// Artalized, and stay removable like any installed pack.
//
// REQ-PLATFORM-037 AC-004: `branch-ops` also carries `vendored: true` -- the
// demo project took ownership of it (a local fix that would otherwise be
// lost on the next install), so the Packs screen renders its "Modified"
// badge with no server attached. See "Vendor a fetched pack" in
// doc/demo.md for the CLI walkthrough that produces this state for real.
//
// REQ-BUG-008: `noop` is seeded present but `PackRegistrationState.unregistered`
// (it ships one pipeline, none of it registered) -- the exact
// resolvable-but-unregistered first-party scenario the bug report describes,
// so the Packs screen's distinct-state badge and the bundled picker's
// "offer an unregistered pack" path are both reachable in `--target demo`
// with no server attached. `installBundledPack` below flips it to fully
// registered, exactly as re-installing it through the real
// `install_packs` verb would.
// The signature verdict `install-packs` records for a pack released under the
// Artalized publisher key (`demo/trusted-publishers.json`).
const _artalizedPublisherSignature = PackSignature(
  status: PackSignatureStatus.verified,
  publisherId: 'artalized',
  publisherName: 'Artalized',
);

const _demoInstalledPacks = <PackSummary>[
  PackSummary(
    name: 'reference',
    description:
        'One minimal pipeline per node construct, plus example lines of work and a generator, run on scripted mock workflows.',
    version: '0.1.0',
    supportedArtalizedVersion: '>=0.1.0, <1.0.0',
    pipelinesShipped: 2,
    pipelinesRegistered: 2,
    // First-party packs resolve from the platform install -- never a
    // signature claim (REQ-SECURITY-005 AC-004).
    signature: PackSignature(status: PackSignatureStatus.firstParty),
  ),
  PackSummary(
    name: 'git-ops',
    description:
        'Commit, rebase and branch pipelines for a git repository.',
    version: '0.1.0',
    supportedArtalizedVersion: '>=0.1.0, <0.2.0',
    pipelinesShipped: 1,
    pipelinesRegistered: 1,
    signature: _artalizedPublisherSignature,
  ),
  PackSummary(
    name: 'github-ops',
    description:
        'Open and update GitHub pull requests from a pipeline.',
    version: '0.1.0',
    supportedArtalizedVersion: '>=0.1.0, <0.2.0',
    pipelinesShipped: 1,
    pipelinesRegistered: 1,
    signature: _artalizedPublisherSignature,
  ),
  // REQ-SECURITY-005 AC-004: a fetched, publisher-signed third-party pack
  // that verified at install -- the "Verified" badge case.
  PackSummary(
    name: 'acme-tools',
    description:
        'Assorted Acme Labs build and release helpers.',
    version: '2.1.0',
    supportedArtalizedVersion: '>=0.1.0, <1.0.0',
    signature: PackSignature(
      status: PackSignatureStatus.verified,
      publisherId: 'acme-labs',
      publisherName: 'Acme Labs',
    ),
  ),
  PackSummary(
    name: 'branch-ops',
    description:
        'Branch hygiene pipelines: prune merged branches and report stale ones.',
    version: '1.0.0',
    supportedArtalizedVersion: '>=0.1.0, <1.0.0',
    vendored: true,
    // A vendored pack's bytes were modified, so it cannot inherit its
    // origin's signature -- "Unsigned" is the correct badge here.
    signature: PackSignature(status: PackSignatureStatus.unsigned),
  ),
  PackSummary(
    name: 'noop',
    description:
        'The smallest end-to-end pipeline the platform ships, for checking that a pack install works.',
    version: '0.1.0',
    supportedArtalizedVersion: '>=0.1.0, <1.0.0',
    pipelinesShipped: 1,
    pipelinesRegistered: 0,
    state: PackRegistrationState.unregistered,
    signature: PackSignature(status: PackSignatureStatus.firstParty),
  ),
  // REQ-PLATFORM-077: a pack the `reference` extension generates for the
  // workspace, so the Packs screen shows its "Generated by reference" badge
  // with no server attached.
  PackSummary(
    name: 'reference-generated',
    description:
        'The pack the reference extension generates for this workspace.',
    version: '0.1.0',
    supportedArtalizedVersion: '>=0.1.0, <1.0.0',
    pipelinesShipped: 1,
    pipelinesRegistered: 1,
    signature: PackSignature(status: PackSignatureStatus.unsigned),
    provenance: 'generated',
    generatedBy: 'reference',
    generationKey: '2c4bd8f520af0785bca909071af60d7f',
  ),
];

// REQ-PLATFORM-075 AC 3: the per-pipeline startup readiness the real server
// reports for these packs, so the offline Packs screen shows a refused
// pipeline with its reason and fix action next to ready ones. `github-ops`'s
// pipeline is the refused one: it names a model alias the demo project's
// mapping does not define -- the refusal a fresh project used to hit. The
// text mirrors the shape the server puts on the wire.
const _demoPipelineReadiness = <PipelineReadiness>[
  PipelineReadiness(
    pack: 'reference',
    pipeline: 'example-conditional-watchdog',
    ready: true,
  ),
  PipelineReadiness(pack: 'reference', pipeline: 'example-context', ready: true),
  PipelineReadiness(pack: 'git-ops', pipeline: 'commit', ready: true),
  PipelineReadiness(
    pack: 'github-ops',
    pipeline: 'open-pull-request',
    ready: false,
    issues: [
      ReadinessIssue(
        reason: "pipeline 'open-pull-request': model 'no-such-tier' is "
            'not among the platform default tiers or the project overrides in '
            '.artalized/llm_model_mapping.json; available: [haiku, opus, '
            'sonnet] (field=model)',
        remedy: 'use one of haiku, sonnet, opus or add the alias to '
            '.artalized/llm_model_mapping.json',
      ),
    ],
  ),
];

// The bundled packs the platform ships. `reference` already resolves fully
// registered in the demo project, so the "install a bundled pack" picker does
// not re-offer it -- a first-party pack needs no install. `git-ops` and
// `github-ops` are not bundled (REQ-PACK-024): they install from their signed
// releases, so the bundled picker never lists them.
// `noop` is offered because it is present but unregistered (REQ-BUG-008
// AC-002): this is the case that was empty before the fix, since presence
// alone used to exclude it. `branch-ops` is the third-party pack the demo
// project installed, and is deliberately absent here.
const _demoAvailablePacks = <PackSummary>[
  PackSummary(
    name: 'reference',
    description:
        'One minimal pipeline per node construct, plus example lines of work and a generator, run on scripted mock workflows.',
    version: '0.1.0',
    supportedArtalizedVersion: '>=0.1.0, <1.0.0',
    pipelinesShipped: 2,
  ),
  PackSummary(
    name: 'noop',
    description:
        'The smallest end-to-end pipeline the platform ships, for checking that a pack install works.',
    version: '0.1.0',
    supportedArtalizedVersion: '>=0.1.0, <1.0.0',
    pipelinesShipped: 1,
  ),
];

// The names `_demoAvailablePacks` carries, as the removal path needs them:
// what the platform ships is exactly what cannot be removed from a project.
const _firstPartyPacks = <String>{
  'reference',
  'noop',
  'acme',
};

// The pack a `<pack>:<relative>` address names, or null when *address* is not
// pack-shaped (a workspace-relative path such as `.artalized/pipelines/x.yaml`,
// which belongs to no pack). Mirrors the server's `split_pack_address`.
final _packAddressPattern = RegExp(r'^([A-Za-z0-9_.-]+):(.+)$');

String? _packNameOfAddress(String address) {
  final match = _packAddressPattern.firstMatch(address);
  if (match == null || match.group(2)!.trim().isEmpty) {
    return null;
  }
  return match.group(1);
}

/// Demo packs service -- installs and removals mutate an in-memory list so the
/// Packs screen is fully exercisable offline: the Installed and Available
/// sections (REQ-UI-123), a row install of a bundled pack (registering its
/// pipelines, which then appear in Demo Project's pipeline list), a
/// third-party install (rejecting an implausible digest/ref, the same shape a
/// live fetch failure takes), and removal -- a bundled pack goes back to
/// Available, a third-party pack leaves the project, and either way its
/// pipelines leave the list, as the server's `remove_pack` retires them.
///
/// [additionalAvailablePacks] seeds more bundled packs the project can
/// install, so a test can exercise the screen against thousands of them.
class DemoPacksApiService implements PacksApiService {
  DemoPacksApiService({List<PackSummary> additionalAvailablePacks = const []})
    : _additionalAvailable = List.of(additionalAvailablePacks) {
    _demoUnregisteredPackNames
      ..clear()
      ..addAll({
        for (final pack in _demoInstalledPacks)
          if (pack.state == PackRegistrationState.unregistered) pack.name,
      });
  }

  final List<PackSummary> _additionalAvailable;
  final List<PackSummary> _installed = List.of(_demoInstalledPacks);
  final List<PipelineReadiness> _readiness = List.of(_demoPipelineReadiness);
  ClaudeLoginGrants _claudeLogin = const ClaudeLoginGrants();

  @override
  Future<List<PackSummary>> listInstalledPacks(String workspacePath) async =>
      List.of(_installed);

  @override
  Future<List<PackSummary>> listAvailablePacks() async => [
    ..._demoAvailablePacks,
    ..._additionalAvailable,
  ];

  // The pack with every field kept and its pipelines registered or not.
  PackSummary _withRegistration(PackSummary pack, {required bool registered}) {
    return PackSummary(
      name: pack.name,
      version: pack.version,
      supportedArtalizedVersion: pack.supportedArtalizedVersion,
      vendored: pack.vendored,
      pipelinesShipped: pack.pipelinesShipped,
      pipelinesRegistered: registered ? pack.pipelinesShipped : 0,
      state: registered || pack.pipelinesShipped == 0
          ? PackRegistrationState.installed
          : PackRegistrationState.unregistered,
      signature: pack.signature,
      provenance: pack.provenance,
      generatedBy: pack.generatedBy,
      generationKey: pack.generationKey,
      generationError: pack.generationError,
      description: pack.description,
    );
  }

  @override
  Future<PackInstallResult> installBundledPack(
    String projectId,
    String packName,
  ) async {
    final existingIndex = _installed.indexWhere(
      (pack) => pack.name == packName,
    );
    // Registering a pack that is already present -- `noop`, seeded
    // unregistered, or a bundled pack removed earlier -- flips its existing
    // entry to fully registered, not a duplicate. Mirrors the real
    // `install_packs` + reconcile round trip.
    var template = existingIndex >= 0
        ? _installed[existingIndex]
        : [..._demoAvailablePacks, ..._additionalAvailable].firstWhere(
            (pack) => pack.name == packName,
            orElse: () => PackSummary(name: packName),
          );
    if (existingIndex < 0 && _firstPartyPacks.contains(packName)) {
      // A bundled pack resolves from the platform install -- never a
      // signature claim (REQ-SECURITY-005 AC-004).
      template = PackSummary(
        name: template.name,
        version: template.version,
        supportedArtalizedVersion: template.supportedArtalizedVersion,
        pipelinesShipped: template.pipelinesShipped,
        description: template.description,
        signature: const PackSignature(status: PackSignatureStatus.firstParty),
      );
    }
    final registered = _withRegistration(template, registered: true);
    if (existingIndex >= 0) {
      _installed[existingIndex] = registered;
    } else {
      _installed.add(registered);
    }
    _demoUnregisteredPackNames.remove(packName);
    // Registering `noop` brings its one pipeline in, and it is ready.
    final installedReadiness = [
      if (registered.pipelinesShipped > 0)
        PipelineReadiness(pack: packName, pipeline: 'test', ready: true),
    ];
    _readiness.removeWhere((entry) => entry.pack == packName);
    _readiness.addAll(installedReadiness);
    return PackInstallResult(
      packsInstalled: [packName],
      pipelineReadiness: installedReadiness,
    );
  }

  @override
  Future<List<PipelineReadiness>> getReadiness(String projectId) async =>
      List.of(_readiness);

  @override
  Future<PackInstallResult> installArtifactPack(
    String projectId, {
    required String name,
    required String origin,
    required String sha256,
    String? publisherId,
    String? signature,
  }) async {
    if (sha256.length != 64) {
      throw PackApiException(
        "Pack '$name' from $origin failed digest verification: 'sha256' "
        'must be a 64-character hexadecimal digest (offline demo check).',
        field: 'sha256',
      );
    }
    _installed.add(PackSummary(name: name));
    return PackInstallResult(packsInstalled: [name]);
  }

  @override
  Future<PackInstallResult> installGitPack(
    String projectId, {
    required String name,
    required String git,
    required String ref,
    String? publisherId,
    String? signature,
  }) async {
    if (ref.length != 40) {
      throw PackApiException(
        "Pack '$name' from $git could not be fetched: 'ref' must be a full "
        '40-character commit SHA (offline demo check).',
        field: 'ref',
      );
    }
    _installed.add(PackSummary(name: name));
    return PackInstallResult(packsInstalled: [name]);
  }

  @override
  Future<void> removePack(String projectId, String packName) async {
    final index = _installed.indexWhere((pack) => pack.name == packName);
    final isFirstParty = _firstPartyPacks.contains(packName);
    if (index < 0 && !isFirstParty) {
      throw PackApiException(
        "Pack '$packName' is not installed in this project.",
        field: 'pack',
      );
    }
    _readiness.removeWhere((entry) => entry.pack == packName);
    if (!isFirstParty) {
      // A third-party pack is deleted from the project and its pipelines
      // retired with it; it appears in neither section afterwards.
      _installed.removeAt(index);
      return;
    }
    // REQ-UI-123: a first-party pack resolves from the platform, so removing
    // it only retires its pipelines. It stays resolvable and installable --
    // the listing now reports it unregistered, which is Available.
    if (index >= 0) {
      _installed[index] = _withRegistration(
        _installed[index],
        registered: false,
      );
      if (_installed[index].pipelinesShipped > 0) {
        _demoUnregisteredPackNames.add(packName);
      }
    }
  }

  @override
  Future<ClaudeLoginGrants> getClaudeLoginGrants() async => _claudeLogin;

  @override
  Future<void> allowPermission(String packName, String capability) =>
      allowClaudeLogin(packName);

  @override
  Future<void> withdrawPermission(String packName, String capability) =>
      withdrawClaudeLogin(packName);

  @override
  Future<void> allowClaudeLogin(String? packName) async {
    _claudeLogin = packName == null
        ? ClaudeLoginGrants(packs: _claudeLogin.packs, everyPack: true)
        : _claudeLogin.withPack(packName, allowed: true);
  }

  @override
  Future<void> withdrawClaudeLogin(String? packName) async {
    _claudeLogin = packName == null
        ? ClaudeLoginGrants(packs: _claudeLogin.packs)
        : _claudeLogin.withPack(packName, allowed: false);
  }
}

class DemoPipelineApiService implements PipelineApiService {
  @override
  Future<List<Pipeline>> listPipelines(String projectId) async {
    return _demoPipelinesForProject(projectId);
  }
}

/// Demo overview service — serves canonical fixtures for the Pipelines
/// overview page: one user-invocable demo pipeline with one in-flight run,
/// plus one non-user-invocable subpipeline (filtered by default). A project
/// the user adds through the real "Add project" flow is not one of the two
/// seeded ids [_seededDemoProjectIds] tracks, so it gets none of these
/// fixtures -- the genuine no-pipelines-registered empty state (REQ-UI-089
/// AC-001).
/// REQ-BUG-039: the demo's run-list connection, dropped and restored by the
/// "simulate connection failure" command ([DemoConnectionSimulator]).
final demoRunListConnection =
    StreamController<LiveConnectionState>.broadcast();

class DemoPipelineOverviewApiService
    with LiveConnectionSource
    implements PipelineOverviewApiService {
  @override
  Stream<LiveConnectionState> get connectionStates =>
      demoRunListConnection.stream;

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController = StreamController<NodeRunStateChange>.broadcast();

  // REQ-BUG-013 SHELL-10: which project this instance was initialized for --
  // replaces a plain seeded/not-seeded bool so `listPipelines`/`listRunningRuns`/
  // `listTerminalRuns` can each serve that project's OWN fixtures
  // instead of the same catalog for every seeded project.
  String? _projectId;

  @override
  Future<void> initialize(String projectId) async {
    _projectId = _seededDemoProjectIds.contains(projectId) ? projectId : null;
    if (_projectId != 'demo-project') return;
    // Emit a node-state broadcast a beat after init so the running row shows
    // a current node name without requiring a real server. Demo Project only
    // -- Demo Sandbox's run has no such node-state fixture of its own.
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (_nodeStateController.isClosed) return;
      _nodeStateController.add(
        const NodeRunStateChange(
          runId: 'demo-run-12345678',
          nodeRunId: 'demo-nr-build',
          nodeId: 'build',
          nodeName: 'Build the demo',
          status: 'running',
        ),
      );
    });
  }

  @override
  Future<List<Pipeline>> listPipelines() async =>
      _demoPipelinesForProject(_projectId ?? '');

  @override
  Future<List<RunningRunSummary>> listRunningRuns(List<Pipeline> _) async {
    if (_projectId == 'demo-project') {
      return [
        RunningRunSummary(pipelineId: 'demo-pipeline', run: _demoRunningRun),
        RunningRunSummary(
          pipelineId: _demoFanoutPipelineId,
          run: _demoFanoutRunningRun,
        ),
        // REQ-UI-114: the Agent Watchdog example mid-recovery.
        RunningRunSummary(
          pipelineId: _demoAgentWatchdogPipeline.id,
          run: _demoWatchdogRecoveringRun,
        ),
      ];
    }
    if (_projectId == 'demo-project-sandbox') {
      return [
        RunningRunSummary(
          pipelineId: 'demo-sandbox-hello',
          run: _demoSandboxRun,
        ),
      ];
    }
    return const [];
  }

  // REQ-UI-071: surfaces the already-seeded failed run (run 2, wired end to
  // end with a DAG, incidents, and node output via
  // DemoPipelineMonitorApiService) through the Runs page's finished history
  // entry point — a path distinct from `listRunningRuns`, demonstrating that
  // a terminal run stays reachable without a corresponding Running tile.
  // Demo Sandbox's history is longer than one page (REQ-BUG-039).
  @override
  Future<TerminalRunsPage> listTerminalRuns(
    Pipeline pipeline, {
    int page = 0,
  }) async {
    const pageSize = 20;
    final runs = [
      for (final summary in _terminalRuns)
        if (summary.pipelineId == pipeline.id) summary,
    ];
    return TerminalRunsPage(
      runs.skip(page * pageSize).take(pageSize).toList(),
      hasMore: runs.length > (page + 1) * pageSize,
    );
  }

  List<RunningRunSummary> get _terminalRuns => _projectId == 'demo-project'
      ? [
          RunningRunSummary(pipelineId: 'demo-pipeline', run: _demoFailedRun),
          RunningRunSummary(
            pipelineId: 'demo-pipeline',
            run: _demoCompletedRun,
          ),
          RunningRunSummary(
            pipelineId: 'demo-pipeline',
            run: _demoCancelledRun,
          ),
          RunningRunSummary(
            pipelineId: 'demo-pipeline',
            run: _demoIncompleteRun,
          ),
          RunningRunSummary(pipelineId: 'demo-pipeline', run: demoRefusedRun),
          RunningRunSummary(
            pipelineId: _demoFanoutPipelineId,
            run: _demoFanoutCompletedRun,
          ),
          RunningRunSummary(
            pipelineId: demoFixHelperPipelineId,
            run: _demoFixHelperRun,
          ),
          RunningRunSummary(
            pipelineId: demoFailingScriptPipelineId,
            run: _demoFailingScriptRun,
          ),
          for (final pipelineId in const [
            demoFailingScriptPipelineId,
            demoRunFixHelperPipelineId,
          ])
            for (final run in DemoRunFixWorld.instance.runsOf(pipelineId))
              if (run.endedAt != null)
                RunningRunSummary(pipelineId: pipelineId, run: run),
          // REQ-PIPELINE-123: the recovered-node run and the integration run
          // it links to, so both are reachable from the overview's Last run
          // cell and the link resolves offline.
          RunningRunSummary(
            pipelineId: _demoWatchdogIntegrationPipeline.id,
            run: _demoWatchdogIntegrationRun,
          ),
          RunningRunSummary(
            pipelineId: _demoWatchdogIntegratePipeline.id,
            run: _demoWatchdogIntegrateRun,
          ),
        ]
      : [
          if (_projectId == 'demo-project-sandbox')
            for (final run in _demoSandboxHistory)
              RunningRunSummary(pipelineId: 'demo-sandbox-hello', run: run),
        ];

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeStateController.stream;

  @override
  void dispose() {
    _runStateController.close();
    _nodeStateController.close();
  }
}

const _demoModels = <String, String>{
  'haiku': 'claude-haiku-4-5-20251001',
  'sonnet': 'claude-sonnet-4-6',
};

// REQ-UI-042: gateable config keys surfaced by the demo workspace's
// `.artalized/config.json`, one per scalar kind so the conditional-execution
// section can be exercised end-to-end (boolean polarity, number comparison,
// string comparison). Mirrors the real demo/config.json scalar keys.
const _demoConfigKeys = <String, String>{
  'enable_optional_stage': 'boolean',
  'min_score': 'number',
  'environment': 'string',
};

// REQ-UI-068: contracts the demo workspace's offline `.artalized/contracts/`
// namespace would deploy. Covers the demo pipeline's own `build`/`deploy`
// contract names (so opening those nodes shows no unknown-contract warning)
// plus one extra entry so the dropdown's filtering has something to narrow.
const _demoContracts = <ContractInfo>[
  ContractInfo(
    name: 'build',
    description: 'Builds a draft response from the upstream input.',
  ),
  ContractInfo(
    name: 'deploy',
    description: 'Publishes the built draft as the final result.',
  ),
  ContractInfo(
    name: 'review',
    description: 'Reviews a draft and returns approve/reject feedback.',
  ),
];

const _demoPipelineYaml = '''
pipeline:
  id: demo-pipeline

  # Mirrors development.yaml: `environment` exists here so the `subcheck` call
  # site below can bind it. sub-validate declares it with no default, so a call
  # site that omits it is rejected at registration -- the offline fake shows a
  # call site the engine would actually accept.
  variables:
    environment: "production"

  nodes:
    start:
      type: start
      run_lane: main
    build:
      type: agent
      contract: build
      model: sonnet
      input: start.output
    validate:
      type: script
      script: validate.py
      input: start.output
    subcheck:
      type: pipeline
      pipeline: sub-validate
      input: validate.output
      inputs:
        analysis: "\${nodes.build.output}"
        environment: "\${pipeline.environment}"
        strictness:
          default: "normal"
    deploy:
      type: agent
      contract: deploy
      model: haiku
      when: config.enable_optional_stage
      input: build.output
    summarise:
      type: agent
      prompt: "Summarise the deploy result in one sentence: \${nodes.deploy.output}"
      input: deploy.output
''';

// REQ-UI-117: the first node of the generated `acme-breakdown` pipeline,
// kept to the one agent node the Open skill walkthrough in doc/demo.md uses.
const _demoAcmeBreakdownYaml = '''
pipeline:
  id: acme-breakdown
  pack: artalized/acme
  user_invocable: true
  binding_profile: mock

  nodes:
    start:
      type: start
      run_lane: main
    check_ready:
      type: agent
      contract: acme-breakdown.check_ready
      model: sonnet
      input: start.output
''';

// Static fan-out (mirrors packs/reference/pipelines/example-fan-out-static.yaml):
// a fan-out node with an inline `items:` list and a downstream merge. Opening
// this in the offline editor renders the Items list editor and the Policy
// dropdown. Kept byte-for-byte in step with the pack so the offline editor
// shows what a live demo workspace serves.
const _demoFanoutStaticYaml = '''
pipeline:
  id: example-fan-out-static
  pack: artalized/reference
  user_invocable: true

  nodes:
    begin:
      uuid: 43464cd7-3095-488e-a5d1-b7da7f4c8498
      type: start
      run_lane: main

    regions:
      uuid: cb30f272-2e94-4eaa-a4db-6a62ed9e8af7
      type: fan-out
      items:
        - alpha
        - beta
      policy: fail_fast
      input:
        upstream_output: "\${nodes.begin.output}"

    sync:
      uuid: 96b72b92-c43b-4248-9517-1ed625971eaa
      type: merge
      input:
        upstream_output: "\${nodes.regions.output}"
''';

// Dynamic fan-out (mirrors packs/reference/pipelines/example-fan-out-dynamic.yaml):
// a fan-out node with `dynamic: true` and a policy. Opening this in the offline
// editor renders the Dynamic toggle (on), the Policy dropdown, and the canvas
// dynamic-fan-out cue; the Items editor is hidden.
const _demoFanoutDynamicYaml = '''
pipeline:
  id: example-fan-out-dynamic
  pack: artalized/reference
  user_invocable: true

  nodes:
    begin:
      uuid: 580921d3-5c1b-437a-82a1-de69d2496510
      type: start
      run_lane: main

    producer:
      uuid: 42fef6c3-4306-45b3-adfb-73e669e1606a
      type: script
      script: printf "alpha\\nbeta\\n"
      input:
        upstream_output: "\${nodes.begin.output}"

    regions:
      uuid: bcd53bf8-8ba6-4eba-a5b5-be2b523c5519
      type: fan-out
      dynamic: true
      policy: fail_fast
      input:
        upstream_output: "\${nodes.producer.output}"

    sync:
      uuid: 0a007cf2-985d-44d6-961e-c89d9629d95d
      type: merge
      input:
        upstream_output: "\${nodes.regions.output}"
''';

// agent `prompt_file:` (mirrors
// packs/reference/pipelines/example-agent-prompt-file.yaml, minus comments):
// an agent node whose prompt is read from a pack file, with a populated
// `additional_context:` field. Opening this in the offline editor selects
// the Prompt file mode of the agent panel's prompt-source control and
// renders the Additional Context field pre-populated with "extra-context
// payload". Kept in step with the pack so the offline editor shows what a
// live demo workspace serves.
const _demoAgentPromptFileYaml = '''
pipeline:
  id: example-agent-prompt-file
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 1d047d75-ff2b-4e5e-b26a-be2df6c04762
      type: start
      run_lane: main

    contextual:
      uuid: a95dd760-61ac-4701-a982-3590f7ff5d77
      type: agent
      prompt_file: reference:pipelines/example-agent-prompt-file.prompt.md
      additional_context: "extra-context payload"
      input:
        upstream_output: "\${nodes.begin.output}"
''';

// REQ-PIPELINE-078 — the reference pack's single-construct isolation of
// `base_session:`. Kept byte-for-byte in step with the pack (minus comments)
// so the offline editor shows what a live demo workspace serves: `downstream`
// names `base` directly via `base_session`, distinct from `sibling`'s
// implicit `predecessor` default.
const _demoBaseSessionYaml = '''
pipeline:
  id: example-base-session
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 2c9a7f14-5e3b-4d82-91a6-7c0f4e2b8a3d
      type: start
      run_lane: main

    base:
      uuid: 6b1d4a82-3f9c-4e07-8a5d-1e6b9c2f4a70
      type: agent
      contract: example-analyse
      input:
        text: "\${nodes.begin.output}"

    sibling:
      uuid: 9e4c2b71-8a0d-4f36-b5e2-3d7a1c6f9b84
      type: agent
      contract: example-analyse
      context: shared
      input:
        text: "\${nodes.base.output}"

    downstream:
      uuid: c3a8f905-6d1e-4b7a-9c04-2e5b8a1f6d93
      type: agent
      contract: example-analyse
      context: shared
      base_session: base
      input:
        text: "\${nodes.sibling.output}"
''';

// REQ-PIPELINE-083 — the reference pack's isolation of `context: fork`,
// `agent_environment: isolated` and node `tools:`. Kept byte-for-byte in step
// with the pack (minus comments) so the offline editor shows what a live demo
// workspace serves. Isolated is the engine default since REQ-PIPELINE-117; the
// pack declares it explicitly to demonstrate the construct, and a pipeline that
// needs the ambient environment declares `agent_environment: ambient` with an
// `agent_environment_reason`.
const _demoForkSessionYaml = '''
pipeline:
  id: example-fork-session
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock
  agent_environment: isolated

  nodes:
    begin:
      uuid: c0763cd2-1ff7-491d-ba42-f3ed4de31944
      type: start
      run_lane: main

    base:
      uuid: f47ef447-230a-41ba-b7e3-a308cf693be7
      type: agent
      contract: example-analyse
      tools: [Read]
      input:
        text: "\${nodes.begin.output}"

    reviews:
      uuid: c47ee554-f79c-416a-a66c-4f800200a7fd
      type: fan-out
      items:
        - design
        - tests
      input:
        upstream_output: "\${nodes.base.output}"

    review:
      uuid: 2f677d24-67c3-4c4e-ad4d-84291f334aca
      type: agent
      contract: example-analyse
      context: fork
      base_session: base
      tools: [Read]
      input:
        text: "\${nodes.reviews.output}"
        item: "\${item.value}"

    sync:
      uuid: 511d8540-346e-439b-969b-87b55c0bedc9
      type: merge
      input:
        upstream_output: "\${nodes.review.output}"

    summary:
      uuid: 7fbcae6b-54f7-4ef6-9265-6d54ad26e379
      type: agent
      contract: example-analyse
      context: fork
      base_session: base
      tools: [Read]
      result: true
      input:
        text: "\${nodes.sync.output}"
''';

// REQ-PIPELINE-124 — the reference pack's named context presets. Kept
// byte-for-byte in step with the pack (minus comments) so the offline editor
// shows what a live demo workspace serves.
const _demoContextPresetsYaml = '''
pipeline:
  id: example-context-presets
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock
  agent_environment: isolated
  context_sources:
    - project_memory
    - local_memory

  nodes:
    begin:
      uuid: 6b8d5e0a-7f3c-4a52-9e1d-2c4f8a6b1d37
      type: start
      run_lane: main

    step:
      uuid: c41e9a72-35bd-4f08-a6c3-9d2e7b50f1a8
      type: agent
      contract: example-analyse
      input:
        text: "\${nodes.begin.output}"

    override:
      uuid: 0f7a3c95-b8e2-4d16-8a4b-e3d95c1270fb
      type: agent
      contract: example-analyse
      context_sources:
        - rules
      input:
        text: "\${nodes.step.output}"

    bare:
      uuid: a92d6b18-4e07-4c3f-b5a1-71f08e3d9c64
      type: agent
      contract: example-analyse
      context_sources: []
      result: true
      input:
        text: "\${nodes.override.output}"
''';

// REQ-PIPELINE-085 — the reference pack's isolation of `mcp_servers` and
// `instruction_files`. Kept byte-for-byte in step with the pack (minus
// comments) so the offline editor shows what a live demo workspace serves.
const _demoIsolatedContextYaml = '''
pipeline:
  id: example-isolated-context
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock
  agent_environment: isolated
  mcp_servers:
    - reference-tools
  instruction_files:
    - CLAUDE.md

  nodes:
    begin:
      uuid: 69b97a5a-8c54-484c-80bc-9c49815570af
      type: start
      run_lane: main

    step:
      uuid: 368c309d-392c-4f83-8457-76339cc0ef69
      type: agent
      contract: example-analyse
      input:
        text: "\${nodes.begin.output}"

    override:
      uuid: 2f554aa2-61b7-4098-9933-dbb1a8d480e7
      type: agent
      contract: example-analyse
      mcp_servers: []
      instruction_files:
        - .claude/rules/*.md
      result: true
      input:
        text: "\${nodes.step.output}"
''';

// REQ-PIPELINE-120 — the reference pack's project-overlay example. Kept
// byte-for-byte in step with the pack (minus comments). The overlay itself is
// project state under .artalized/overlays/ and is not part of this file.
const _demoProjectOverlayYaml = '''
pipeline:
  id: example-project-overlay
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock
  agent_environment: isolated

  nodes:
    begin:
      uuid: 5b0f2a3e-7c41-4d58-9a36-1e8d2c4f6b07
      type: start
      run_lane: main

    step:
      uuid: c3e19d72-5a84-4b6f-8d20-7f1a9e3b5c14
      type: agent
      contract: example-analyse
      input:
        text: "\${nodes.begin.output}"

    override:
      uuid: 8a64f1d9-2b37-4e05-b7c8-3d5e0a9f1c62
      type: agent
      contract: example-analyse
      result: true
      input:
        text: "\${nodes.step.output}"
''';

// REQ-PIPELINE-083 — mirrors demo/pipelines/forked-review.yaml (minus comments).
const _demoForkedReviewYaml = '''
pipeline:
  id: forked-review
  pack: artalized/demo
  binding_profile: mock
  user_invocable: true
  agent_environment: isolated

  nodes:
    main:
      uuid: b1bfd4ff-9b80-498d-82ab-35d932e86648
      type: start
      run_lane: main

    prepare:
      uuid: 90e88e51-eb62-4e51-9d51-272ecc4da4dd
      type: agent
      contract: analyse
      label: "Load the change once"
      tools: [Read]
      input:
        text: "\${nodes.main.output}"

    angles:
      uuid: 8bc09973-04c1-46ba-b44c-8ad994a02963
      type: fan-out
      items:
        - correctness
        - tests
      input:
        upstream_output: "\${nodes.prepare.output}"

    review:
      uuid: faa6100b-aebc-49fa-963f-7192fe5a2bb3
      type: agent
      contract: narrate
      label: "Review one angle (forks prepare)"
      context: fork
      base_session: prepare
      tools: [Read]
      input:
        text: "\${nodes.angles.output}"
        angle: "\${item.value}"

    collect:
      uuid: 27478620-9d46-48a4-98ce-e8e4892acfdb
      type: merge
      input:
        upstream_output: "\${nodes.review.output}"

    verdict:
      uuid: ced3bf56-1190-48ff-bd5f-f2813192fd31
      type: agent
      contract: narrate
      label: "Verdict (forks prepare)"
      context: fork
      base_session: prepare
      tools: [Read]
      result: true
      input:
        text: "\${nodes.collect.output}"
''';

// REQ-PIPELINE-078 — the demo scenario mirroring
// demo/pipelines/shared-context-base.yaml: `apply` names `plan` directly via
// `base_session`, so it resumes `plan`'s session rather than `note`'s aside.
const _demoSharedContextBaseYaml = '''
pipeline:
  id: shared-context-base
  pack: artalized/demo
  binding_profile: mock
  user_invocable: true

  nodes:
    main:
      uuid: 7a2d9c14-4b6e-4f0a-9d3c-1e8b5a7f2c60
      type: start
      run_lane: main

    plan:
      uuid: 3f8e1a92-6c4d-4b17-8a5e-9d0c2b6f4e83
      type: agent
      contract: analyse
      label: "Plan the change"
      input:
        text: "\${nodes.main.output}"

    note:
      uuid: b5d7c206-2a9f-4e83-b1c6-7f4d8a0e3b95
      type: agent
      contract: narrate
      context: shared
      label: "Aside (resumes plan by default)"
      input:
        text: "\${nodes.plan.output}"

    apply:
      uuid: e91a4c73-5d0b-4f28-9c6a-2b8e1d5a7f34
      type: agent
      contract: narrate
      context: shared
      base_session: plan
      label: "Apply (names plan directly, skipping note's aside)"
      result: true
      input:
        text: "\${nodes.note.output}"
''';

// REQ-PIPELINE-079 — the reference pack's single-construct isolation of a
// `pipeline` node handing its own base session down across the nested-run
// boundary. Mirrors `packs/reference/pipelines/example-pipeline-base-session.yaml`.
const _demoPipelineBaseSessionYaml = '''
pipeline:
  id: example-pipeline-base-session
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 276c550d-4ebd-4aa1-ba00-81dada32d3ae
      type: start
      run_lane: main

    base:
      uuid: e4be0b4c-5db1-4d94-8737-b608148b9b7f
      type: agent
      contract: example-analyse
      input:
        text: "\${nodes.begin.output}"

    sub:
      uuid: 5e3a5d28-a2e1-4136-be1a-38485f3e0c8a
      type: pipeline
      pipeline: example-pipeline-base-session-callee
      base_session: base
      input:
        upstream_output: "\${nodes.base.output}"
''';

// The callee example-pipeline-base-session invokes. Mirrors
// `demo/pipelines/example-pipeline-base-session-callee.yaml`.
const _demoPipelineBaseSessionCalleeYaml = '''
pipeline:
  id: example-pipeline-base-session-callee
  pack: artalized/demo
  user_invocable: false
  binding_profile: mock

  inputs:
    caller_session:
      type: session
      source: caller
      label: "Session handed down from the caller"

  nodes:
    step:
      uuid: f158d0e8-d72e-4172-a777-cbe00d3be984
      type: agent
      contract: analyse
      context: shared
      base_session: inputs.caller_session
      input:
        text: "callee turn, resuming the caller's handed-down session"
''';

// REQ-PIPELINE-079 — the demo scenario mirroring
// demo/pipelines/handed-down-session.yaml: [sub]'s base_session: plan hands
// [plan]'s session down across the nested-run boundary to the callee.
const _demoHandedDownSessionYaml = '''
pipeline:
  id: handed-down-session
  pack: artalized/demo
  binding_profile: mock
  user_invocable: true

  nodes:
    main:
      uuid: 0e80653c-a713-4a73-97fc-4502188a6d29
      type: start
      run_lane: main

    plan:
      uuid: 9cc424f4-696a-4dd2-8a39-12ed70b967e2
      type: agent
      contract: analyse
      label: "Plan the change"
      input:
        text: "\${nodes.main.output}"

    sub:
      uuid: d08209bc-7738-4963-8127-152bd0df16e2
      type: pipeline
      pipeline: handed-down-session-callee
      base_session: plan
      label: "Hand plan's session down to the callee"
      input:
        upstream_output: "\${nodes.plan.output}"
''';

// The callee handed-down-session invokes. Mirrors
// `demo/pipelines/handed-down-session-callee.yaml`.
const _demoHandedDownSessionCalleeYaml = '''
pipeline:
  id: handed-down-session-callee
  pack: artalized/demo
  user_invocable: false
  binding_profile: mock

  inputs:
    caller_session:
      type: session
      source: caller
      label: "Session handed down from the caller"

  nodes:
    step:
      uuid: 45e11878-b22d-4160-bc4d-d820a95f0fd6
      type: agent
      contract: narrate
      context: shared
      base_session: inputs.caller_session
      label: "Apply (resumes plan's handed-down session)"
      result: true
      input:
        text: "apply the plan, resuming the caller's handed-down session"
''';

// REQ-UI-086: byte-for-byte copy of `demo/pipelines/agent-dialogue.yaml`,
// header comment block included -- the launch panel's summary derivation
// reads the leading comment block, and its topology preview / interactivity
// marker read the parsed nodes (`begin:start` -> `concierge:agent,
// interactive: true`). A hand-written stub would let the offline demo show a
// panel that does not match what a real server serves for this pipeline;
// `demo_topology_pipelines_test.dart` guards this copy against drifting away
// from the real file.
const _demoAgentDialogueYaml = '''
# Demo pipeline — Travel Concierge interactive AGENT dialogue showcase.
#
# The agent-side counterpart to hitl-dialogue.yaml (which uses interactive
# script nodes). A single interactive agent node holds a multi-turn
# conversation with the human via the engine-shipped `human_input` MCP tool
# (REQ-PIPELINE-048):
#
#   begin --> concierge (interactive agent)
#
# When a node is `interactive: true`, the engine starts its MCP server with
# `--interactive`, advertising `human_input`. The agent asks the human a
# question, the run pauses (hitl_needed) until the human replies through the
# monitor, then the agent continues with the answer. `binding_profile: mock`
# keeps out-of-the-box demo runs on the scripted mock workflow (no real LLM);
# the mock scenario asks two questions then writes a trip plan.
#
# This pipeline is part of the demo project (artalized/demo). It is copied
# into the demo workspace by demo/setup.sh and registered alongside the other
# demo pipelines.

pipeline:
  id: agent-dialogue
  pack: artalized/demo
  binding_profile: mock
  auto_start: false

  nodes:
    begin:
      uuid: c1e8b4a2-7d63-4f51-9a08-2b46d9f3e1c7
      type: start
      run_lane: main

    concierge:
      uuid: e4a9d271-3b85-4c60-8f12-7a05c9e6b2d4
      type: agent
      interactive: true
      contract: concierge
      label: "Travel concierge dialogue"
      input:
        text: "\${nodes.begin.output}"
''';

// REQ-BUG-013 SHELL-10: Demo Sandbox's own pipeline -- a short two-node
// scenario (script -> interactive script gate) distinct from every Demo
// Project pipeline, so opening it in the offline editor shows Sandbox's own
// content rather than falling back to `_demoPipelineYaml`. The gate uses
// `type: script` with `interactive: true` rather than the removed `type:
// hitl` (bug-005 -- the fixture predated that removal and the editor's
// parser rejected it, so the Sandbox pipeline never actually opened).
const _demoSandboxHelloYaml = '''
pipeline:
  id: demo-sandbox-hello
  pack: artalized/demo
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 8f1c9d2a-6b3e-4f70-9a1d-5c2e8b7f3a01
      type: start
      run_lane: main

    greet:
      uuid: 3a7d1e94-5c2b-4f81-9e6a-7b0d3f2c8a15
      type: script
      script: greet.py
      input:
        upstream_output: "\${nodes.begin.output}"

    review:
      uuid: c6e2a8f1-9d4b-4c73-8a05-2f7e1b9c3d60
      type: script
      script: review.py
      interactive: true
      prompt: "Approve the greeting before it ships."
      input:
        upstream_output: "\${nodes.greet.output}"
''';

// REQ-BUG-013 AC-005 (EDIT-02): parses [yaml] and derives review findings
// that reference only node ids the pipeline actually declares, so a review
// never names a node (e.g. `build`) absent from the reviewed pipeline. One
// `warning` `model_hint` finding per `agent` node lacking a `model:` key
// (capped so a large pipeline cannot flood the panel), plus the fixed
// pipeline-level `info` finding every demo pipeline gets. A pipeline whose
// agent nodes all declare a model gets only the `info` finding.
const _maxDemoModelHintFindings = 5;

List<ReviewFinding> _demoReviewFindings(String yaml) {
  final findings = <ReviewFinding>[];
  final doc = loadYaml(yaml);
  final pipeline = doc is YamlMap ? doc['pipeline'] : null;
  final nodes = pipeline is YamlMap ? pipeline['nodes'] : null;
  if (nodes is YamlMap) {
    for (final entry in nodes.entries) {
      if (findings.length >= _maxDemoModelHintFindings) break;
      final nodeId = entry.key.toString();
      final node = entry.value;
      if (node is! YamlMap) continue;
      if (node['type']?.toString() != 'agent') continue;
      if (node.containsKey('model')) continue;
      findings.add(
        ReviewFinding(
          severity: ReviewSeverity.warning,
          category: 'model_hint',
          message:
              'No model hint specified; the executor will use the default model.',
          path: 'pipeline.nodes.$nodeId',
          nodeId: nodeId,
        ),
      );
    }
  }
  findings.add(
    const ReviewFinding(
      severity: ReviewSeverity.info,
      category: 'pipeline_meta',
      message:
          'Pipeline id does not match a registered workflow pack entry.',
      path: 'pipeline',
    ),
  );
  return findings;
}

class DemoPipelineEditorApiService implements PipelineEditorApiService {
  // Per-config store so the offline editor serves the right pipeline for each
  // demo entry. Seeded with the development pipeline (which carries a `pipeline`
  // node) plus the reference pack's static and dynamic fan-out examples, so
  // every topology construct is reachable and editable without a live server.
  final Map<String, String> _store = {
    '.artalized/pipelines/development.yaml': _demoPipelineYaml,
    '.artalized/pipelines/agent-dialogue.yaml': _demoAgentDialogueYaml,
    'acme:pipelines/acme-breakdown.yaml':
        _demoAcmeBreakdownYaml,
    'reference:pipelines/example-fan-out-static.yaml': _demoFanoutStaticYaml,
    'reference:pipelines/example-fan-out-dynamic.yaml': _demoFanoutDynamicYaml,
    'reference:pipelines/example-agent-prompt-file.yaml':
        _demoAgentPromptFileYaml,
    'reference:pipelines/example-base-session.yaml': _demoBaseSessionYaml,
    'reference:pipelines/example-fork-session.yaml': _demoForkSessionYaml,
    'reference:pipelines/example-isolated-context.yaml':
        _demoIsolatedContextYaml,
    'reference:pipelines/example-context-presets.yaml':
        _demoContextPresetsYaml,
    'reference:pipelines/example-project-overlay.yaml':
        _demoProjectOverlayYaml,
    '.artalized/pipelines/shared-context-base.yaml':
        _demoSharedContextBaseYaml,
    '.artalized/pipelines/forked-review.yaml': _demoForkedReviewYaml,
    'reference:pipelines/example-pipeline-base-session.yaml':
        _demoPipelineBaseSessionYaml,
    '.artalized/pipelines/example-pipeline-base-session-callee.yaml':
        _demoPipelineBaseSessionCalleeYaml,
    '.artalized/pipelines/handed-down-session.yaml':
        _demoHandedDownSessionYaml,
    '.artalized/pipelines/handed-down-session-callee.yaml':
        _demoHandedDownSessionCalleeYaml,
    'reference:pipelines/example-pipeline-nested-cross-pack.yaml':
        _demoNestedCrossPackYaml,
    // REQ-EXTENSION-026: the two new constructs -- a node-level `retry:`
    // block and the `input:` object form `{from, when}` -- so both are
    // editable offline instead of silently serving the development pipeline.
    'reference:pipelines/example-bounded-retry.yaml': _demoBoundedRetryYaml,
    // REQ-PIPELINE-112: the delivery-verdict reference example, so the
    // offline editor serves the node-level `delivery_verdict:` declaration.
    'reference:pipelines/example-delivery-verdict.yaml':
        _demoDeliveryVerdictYaml,
    // REQ-PIPELINE-126: flat orchestration demo and its five reference examples.
    '.artalized/pipelines/flat-orchestration.yaml': _demoFlatOrchestrationYaml,
    'reference:pipelines/example-fan-out-empty.yaml': _demoFanOutEmptyYaml,
    'reference:pipelines/example-script-routing-typed.yaml': _demoScriptRoutingTypedYaml,
    'reference:pipelines/example-non-interactive-gate.yaml': _demoNonInteractiveGateYaml,
    'reference:pipelines/example-ends-run.yaml': _demoEndsRunYaml,
    'reference:pipelines/example-ends-run-when.yaml': _demoEndsRunWhenYaml,
    'reference:pipelines/example-pipeline-capture-ending.yaml': _demoCaptureEndingYaml,
    'reference:pipelines/example-working-directory.yaml': _demoWorkingDirectoryYaml,
    // REQ-PIPELINE-125: a script node's `reference:` document, in the reference pack and as a demo scenario.
    'reference:pipelines/example-script-reference.yaml': _demoScriptReferenceYaml,
    '.artalized/pipelines/script-reference.yaml': _demoScriptReferenceDemoYaml,
    demoGroupedPipeline.pipelineConfig: demoGroupedPipelineYaml,
    'reference:pipelines/example-conditional-edge.yaml':
        _demoConditionalEdgeYaml,
    // REQ-EXTENSION-036: the element-constrained agent output plus the
    // per-node `retry_budget:` ceiling, so the offline editor serves the
    // construct instead of falling back to the development pipeline.
    'reference:pipelines/example-output-retry-budget.yaml':
        _demoOutputRetryBudgetYaml,
    '.artalized/pipelines/sandbox-hello.yaml': _demoSandboxHelloYaml,
    // REQ-UI-104: seeded broken so each editor error class the fix helper
    // handles can be raised offline. Shared with the demo fix helper, which
    // applies an approved fix straight into this store.
    ...demoEditorErrorFiles(),
  };

  /// The workspace files this service serves; the demo fix helper writes an
  /// approved fix into the same map.
  Map<String, String> get workspaceFiles => _store;

  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String pipelineConfig,
  ) async {
    final yaml = _store[pipelineConfig] ?? _demoPipelineYaml;
    final packName = _packNameOfAddress(pipelineConfig);
    // REQ-UI-119: the demo project's overlay marks the pack pipeline's nodes.
    final nodeOverlays = pipelineConfig == demoProjectOverlayPipelineConfig
        ? demoProjectOverlayNodeOverlays
        : const <String, NodeOverlay>{};
    // REQ-UI-102 AC-1: a first-party pack pipeline opens read-only up front,
    // with the same refusal wording `writePipeline` below throws on a save
    // attempt -- one message for the one restriction, whether it surfaces as
    // an on-open banner or a write-time refusal.
    if (packName != null && _firstPartyPacks.contains(packName)) {
      return PipelineReadResult(
        yaml: yaml,
        nodeOverlays: nodeOverlays,
        readOnly: true,
        readOnlyReason:
            "Pipeline '$pipelineConfig' belongs to pack '$packName', which "
            'ships with the platform and is not editable in this project. '
            'Copy the pipeline into .artalized/pipelines/ and edit that '
            'copy instead.',
      );
    }
    return PipelineReadResult(yaml: yaml, nodeOverlays: nodeOverlays);
  }

  @override
  Future<String?> writePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async {
    // REQ-PLATFORM-031: the editor opens a first-party pack's pipeline (it
    // resolves from the platform) but saving it back is refused -- a
    // first-party pack is never installed or authored into the workspace, so
    // there is no workspace-owned copy for the write to land in. The live
    // server answers `pack_is_first_party`, which the WebSocket client
    // surfaces as a PipelineEditorApiException carrying the server's own
    // message and code (`packIsFirstPartyWriteErrorCode`); the offline demo
    // says the same thing with the same code, so the two seeded
    // reference-pack pipelines behave here exactly as they do against a real
    // server.
    final packName = _packNameOfAddress(pipelineConfig);
    if (packName != null && _firstPartyPacks.contains(packName)) {
      throw PipelineEditorApiException(
        "Pipeline '$pipelineConfig' belongs to pack '$packName', which ships "
        'with the platform and is not editable in this project. Copy the '
        'pipeline into .artalized/pipelines/ and edit that copy instead.',
        code: packIsFirstPartyWriteErrorCode,
      );
    }
    // REQ-UI-104: the server's save-time schema check, simulated for the
    // seeded broken examples; the message is the real wording with no code.
    final schemaRejection = demoSchemaRejection(pipelineConfig, yaml);
    if (schemaRejection != null) {
      throw PipelineEditorApiException(schemaRejection);
    }
    _store[pipelineConfig] = yaml;
    // bug-006: mirror the server's auto-registration so the offline demo's
    // pipeline list also picks up a copy-into-workspace write with no
    // restart. Only a plain workspace path with no existing demo pipeline
    // record qualifies -- a pack address is never registered this way, and
    // a config that already names a seeded or previously-copied pipeline
    // must not mint a second record.
    final isPackAddress = _packNameOfAddress(pipelineConfig) != null;
    final alreadyKnown = [..._demoPipelines, ..._demoCopiedPipelines]
        .any((p) => p.pipelineConfig == pipelineConfig);
    if (!isPackAddress && !alreadyKnown) {
      final basename = pipelineConfig.split('/').last;
      _demoCopiedPipelines.add(Pipeline(
        id: 'demo-copy-$basename',
        pipelineConfig: pipelineConfig,
        status: 'registered',
        userInvocable: true,
      ));
    }
    return null;
  }

  @override
  Future<PipelineValidationResult> validatePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    final rejection = demoSchemaRejection(pipelineConfig, yaml);
    return rejection == null
        ? const PipelineValidationResult(valid: true)
        : PipelineValidationResult(valid: false, message: rejection);
  }

  @override
  Future<ReviewReport?> reviewPipeline(
    String workspace,
    String pipelineConfig,
  ) async {
    // REQ-BUG-013 AC-005 (EDIT-02): derived from the reviewed pipeline's OWN
    // YAML -- the same `_store[pipelineConfig] ?? _demoPipelineYaml` fallback
    // `readPipeline` uses, so review and editor never disagree about which
    // pipeline is open -- rather than a fixed pair of findings that named a
    // `build` node absent from most pipelines.
    final yaml = _store[pipelineConfig] ?? _demoPipelineYaml;
    final findings = [
      ..._demoReviewFindings(yaml),
      ...demoEditorFixFindings(pipelineConfig, yaml, _store),
    ];
    return ReviewReport(
      rootPipeline: pipelineConfig,
      pipelinesVisited: [pipelineConfig],
      findings: findings,
      fatalCount: findings
          .where((f) => f.severity == ReviewSeverity.fatal)
          .length,
      warningCount: findings
          .where((f) => f.severity == ReviewSeverity.warning)
          .length,
      infoCount: findings
          .where((f) => f.severity == ReviewSeverity.info)
          .length,
    );
  }

  @override
  Future<StubRunReport?> stubRunPipeline(
    String workspace,
    String pipelineConfig,
  ) async {
    // Demo pipelines are curated to stub-run clean, so the on-demand action
    // reports a single passing path rather than driving a real engine
    // dispatch offline.
    return const StubRunReport(
      ok: true,
      pathCount: 1,
      coveredPathCount: 1,
      paths: [
        StubRunPathResult(pathId: 'default', forcedNodeId: '', status: 'pass'),
      ],
      unreachableBranches: [],
      nonDerivableFanouts: [],
    );
  }

  // REQ-UI-107: binding files each reference-pack pipeline ships, by profile.
  static const Map<String, List<String>> _shippedBindingProfiles = {
    'example-agent-prompt-file': ['mock'],
    'example-inline-prompt': ['default', 'mock'],
  };

  List<String> _bindingPathsFor(String sourcePipelineConfig) {
    final match = RegExp(r'^reference:pipelines/(.+)\.yaml$')
        .firstMatch(sourcePipelineConfig);
    final id = match?.group(1);
    final profiles = id == null ? null : _shippedBindingProfiles[id];
    if (id == null || profiles == null) return const <String>[];
    return [
      for (final profile in profiles)
        '.artalized/bindings/$id.$profile.binding.yaml',
    ];
  }

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async {
    return [
      for (final path in _bindingPathsFor(sourcePipelineConfig))
        BindingCopyTarget(
          profile: path.split('.').reversed.elementAt(2),
          path: path,
          exists: _store.containsKey(path),
        ),
    ];
  }

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async {
    final paths = _bindingPathsFor(sourcePipelineConfig);
    for (final path in paths) {
      _store[path] = '# demo binding copy\n';
    }
    return paths;
  }

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
    String projectId,
    String path,
  ) async {
    if (path == '.artalized/bindings') {
      return WorkspaceBrowseResult(
        path: path,
        entries: [
          for (final key in _store.keys.where(
            (k) => k.startsWith('.artalized/bindings/'),
          ))
            WorkspaceEntry(
              name: key.substring('.artalized/bindings/'.length),
              kind: 'file',
            ),
        ],
      );
    }
    // REQ-UI-079: `.artalized/pipelines` is answered from the fake's own
    // `_store` rather than the fixed stub below, so the offline demo's
    // overwrite-confirmation probe (existingWorkspaceCopyTargets) sees the same
    // world the demo's own writes create. Without this, the probe would
    // always see an empty listing here and the offline demo could never
    // demonstrate AC-003's overwrite prompt.
    if (path == '.artalized/pipelines') {
      final entries = _store.keys
          .where((key) => key.startsWith('.artalized/pipelines/'))
          .map(
            (key) => WorkspaceEntry(
              name: key.substring('.artalized/pipelines/'.length),
              kind: 'file',
            ),
          )
          .toList();
      return WorkspaceBrowseResult(path: path, entries: entries);
    }
    // REQ-UI-022: every other path keeps the fixed stub the file-browser
    // dialog depends on.
    return WorkspaceBrowseResult(
      path: path,
      entries: const [
        WorkspaceEntry(name: 'scripts', kind: 'dir'),
        WorkspaceEntry(name: 'validate.py', kind: 'file'),
      ],
    );
  }

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      _demoModels;

  @override
  Future<Map<String, String>> readArtializedConfigKeys(
    String workspace,
  ) async => _demoConfigKeys;

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      _demoContracts;
}

/// Demo-mode auth client. Completes login with a fixed fake session so the
/// offline demo build (`lib/main_demo.dart`) resumes straight into the demo
/// project's workbench after the user taps "Sign in" (REQ-UI-094 AC-5, via
/// [DemoLastActiveProjectPreferences] below) — no real OAuth round-trip and no
/// live server.
///
/// [signInDelay] holds the sign-in pending for that long first, so the login
/// screen's in-progress message and Cancel action (REQ-BUG-014) are visible and
/// can be exercised offline; `lib/main_demo.dart` passes
/// [visibleSignInDelay]. It defaults to zero so the demo-hosting test harnesses
/// that sign in and expect the next screen at once stay deterministic.
/// Cancelling during the delay completes [login] with [AuthCancelledException].
///
/// [raiseConfigurationError] drives the REQ-UI-065 missing-`GOOGLE_CLIENT_SECRET`
/// path instead of the happy path, so the sign-in screen's build-misconfiguration
/// rendering is exercisable through this fake service without a real desktop
/// build that omits the secret. [failBrowserLaunch] drives the real client's
/// browser-launch failure instead, after the [signInDelay].
class DemoAuthClient implements CancellableAuthClient {
  DemoAuthClient({
    this.raiseConfigurationError = false,
    this.signInDelay = Duration.zero,
    this.failBrowserLaunch = false,
  });

  /// Long enough to read the in-progress message and press Cancel.
  static const Duration visibleSignInDelay = Duration(seconds: 4);

  final bool raiseConfigurationError;
  final Duration signInDelay;
  final bool failBrowserLaunch;

  Completer<void>? _cancellation;

  @override
  Future<AuthResult> login() async {
    if (raiseConfigurationError) {
      throw AuthConfigurationException(
        'Google sign-in is unavailable: this build is missing the '
        'GOOGLE_CLIENT_SECRET build-time value. Launch via the '
        '"Launch Flutter UI (Linux)" VS Code task or `demo/launch.sh`, both '
        'of which inject it from ~/.artalized/dev.env.json.',
      );
    }
    if (signInDelay > Duration.zero) {
      final cancellation = Completer<void>();
      _cancellation = cancellation;
      final cancelled = await Future.any<bool>([
        Future<void>.delayed(signInDelay).then((_) => false),
        cancellation.future.then((_) => true),
      ]);
      if (identical(_cancellation, cancellation)) {
        _cancellation = null;
      }
      if (cancelled) {
        throw AuthCancelledException();
      }
    }
    if (failBrowserLaunch) {
      throw AuthException('Failed to launch system browser for OAuth flow');
    }
    return const AuthResult(token: 'demo-token', userId: 'demo-owner');
  }

  @override
  Future<void> cancelLogin() async {
    final cancellation = _cancellation;
    if (cancellation != null && !cancellation.isCompleted) {
      cancellation.complete();
    }
  }

  @override
  Future<void> logout() async {}
}

/// REQ-UI-094 AC-5: seeds [ArtalizedApp.lastActiveProjectPreferences] so the
/// demo build launches directly into [_demoProject]'s workbench, landing on
/// its project overview page (REQ-UI-111), for any signed-in user id -- [load]
/// falls back to the fixed demo project's id rather than matching
/// [DemoAuthClient]'s `'demo-owner'` id specifically, so a future change to
/// that literal can never silently change which project the demo opens.
/// Real persistence (`shared_preferences`, same
/// mechanism as the production [LastActiveProjectPreferences]) backs
/// [save]/[clear] too, so a project switched via the rail's Projects
/// switcher (AC-3) survives a real quit-and-relaunch of the demo build, as
/// `doc/demo.md`'s walkthrough for this requirement demonstrates -- a
/// fresh install with nothing saved yet still falls back to the demo
/// project rather than crashing on a missing key.
///
/// The fallback applies only until [clear] runs in this process: sign-out
/// clears the record, and the demo must then resolve the launch exactly as the
/// production store does (REQ-UI-120: the home project when nothing is
/// recorded). A fresh launch starts a new instance, so it still resumes per
/// AC-5.
class DemoLastActiveProjectPreferences implements LastActiveProjectPreferences {
  DemoLastActiveProjectPreferences({
    Future<SharedPreferences>? prefs,
    this.activeEndpoint,
  }) : _prefs = prefs ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;

  /// REQ-UI-108: the resumed project is the active demo endpoint's own.
  final DemoActiveEndpoint? activeEndpoint;

  static const String _baseKey = 'demo-last-active-project';

  String get _key => activeEndpoint == null
      ? _baseKey
      : '$_baseKey-${activeEndpoint!.id}';

  bool _clearedThisSession = false;

  @override
  Future<String?> load(String userId) async {
    final prefs = await _prefs;
    final fallback = _clearedThisSession
        ? null
        : (activeEndpoint == null
              ? _demoProject.id
              : demoProjectsForEndpoint(activeEndpoint!.id).first.id);
    return prefs.getString(_key) ?? fallback;
  }

  @override
  Future<void> save(String userId, String projectId) async {
    final prefs = await _prefs;
    await prefs.setString(_key, projectId);
  }

  @override
  Future<void> clear(String userId) async {
    // Set before the await: sign-out fires this unawaited, and the next
    // sign-in's load() may run before the removal completes.
    _clearedThisSession = true;
    final prefs = await _prefs;
    await prefs.remove(_key);
  }
}

// REQ-UI-082 bug-003: the second, short-lived run the offline demo's
// background activity ticker starts and finishes on a loop. It is
// deliberately NOT part of [listRunsForPipeline]'s seeded set -- the seeded
// [_demoRunId] is the stable anchor every other demo surface (monitor, DAG,
// incidents, the sidebar row the walkthrough taps) keys off, so the value
// that MOVES has to be a run of its own rather than that anchor flickering
// in and out of existence.
// REQ-BUG-013 MON-06: must never collide with any other seeded demo run id
// (this once equaled `_demoCancelledRunId`, so one run was simultaneously
// running, waiting and cancelled). Uniqueness across every id this file
// serves is enforced by `demo_services_run_ids_test.dart` reading
// [demoRunIdsForTesting] below.
const _demoTickerRunId = 'demo-run-ticker001';

// REQ-UI-099 bug-003: the ticker run's per-pipeline number, carried on every
// run_state_changed it emits (as the real server's broadcast does) so the
// sidebar, Runs page and toasts show "#5" rather than an id fragment. Next
// after Demo Pipeline's seeded runs #1-#4.
const _demoTickerRunNumber = 5;

// One phase of the ticker's four-phase loop (start -> gate -> gate answered
// -> finish). Four seconds is slow enough to read on screen during the
// walkthrough and fast enough that a full loop completes several times over
// within a short observation window.
const _demoActivityPhase = Duration(seconds: 4);

// REQ-BUG-013 MON-06: a small, named DAG for the ticker run so its compact
// run card's node-progress counts something real instead of the `0 of 0`
// an empty snapshot used to render. `approve` is the hitl node the ticker
// already emits `hitl_needed`/`succeeded` transitions for (phase 1/2 below);
// `prepare` and `rollout` complete around it so all three of the run's
// phases (start, gate, finish) move a truthful completed-of-3 count.
const _demoTickerDagSnapshot = DagSnapshot(
  runId: _demoTickerRunId,
  nodes: [
    DagNode(
      id: 'prepare',
      label: 'Prepare rollout',
      kind: DagNodeKind.script,
      state: DagNodeState.running,
      resource: 'scripts/prepare.py',
    ),
    DagNode(
      id: 'approve',
      label: 'Approve rollout',
      kind: DagNodeKind.hitl,
      state: DagNodeState.idle,
      resource: 'reviewer',
    ),
    DagNode(
      id: 'rollout',
      label: 'Roll out',
      kind: DagNodeKind.script,
      state: DagNodeState.idle,
      resource: 'scripts/rollout.py',
    ),
  ],
  edges: [
    DagEdge(source: 'prepare', target: 'approve'),
    DagEdge(source: 'approve', target: 'rollout'),
  ],
);

/// Carries the seeded reviewer-gate resolution from
/// [DemoPipelineMonitorApiService], which owns the HITL reply verbs, to
/// [DemoRunningPipelinesApiService], which owns the node-state stream the
/// Runs list derives its waiting state (and so the phone card's Reply
/// affordance) from. `demo_app.dart` builds the two fakes from separate
/// factories, so they share no instance state; without this hop an inline
/// reply resolved the monitor's pending item while the Runs list kept
/// offering Reply for a run nobody was waiting on any more.
final StreamController<String> _demoHitlResolvedRuns =
    StreamController<String>.broadcast();

/// Demo-mode cross-project running-pipelines service. The offline demo has no
/// live run feed, so it synthesizes one: a seeded run that stays running for
/// the whole session (the anchor every other demo fake shares) plus a
/// background activity ticker that repeatedly starts, gates and finishes a
/// second run, so the shell's active-run and waiting-for-you aggregates move
/// on their own with no user action (REQ-UI-082 AC-008).
class DemoRunningPipelinesApiService implements RunningPipelinesApiService {
  DemoRunningPipelinesApiService({Duration activityPhase = _demoActivityPhase})
    : _activityPhase = activityPhase {
    _hitlResolutions = _demoHitlResolvedRuns.stream.listen(
      _clearSeededHitlNode,
    );
    // REQ-BUG-013 AC-007/task-08: subscribes to every run the launcher fake
    // mints, so a run launched from this client session gets a genuine
    // running -> completed lifecycle on this service's own streams (the
    // ones `RunningPipelinesController` -- and so the launched-run "Run
    // finished" toast -- actually derive from).
    _launchedRuns = demoLaunchedRuns.stream.listen(_onDemoRunLaunched);
  }

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController = StreamController<NodeRunStateChange>.broadcast();

  late final StreamSubscription<String> _hitlResolutions;
  late final StreamSubscription<LaunchedDemoRun> _launchedRuns;

  // DAG snapshots for runs launched through this session, keyed by the
  // launched run id `getDag` is later asked for.
  final Map<String, DagSnapshot> _launchedDagsByRunId = {};

  /// Interval between two steps of the background activity loop. Injectable
  /// so a test can observe a full loop without waiting out the demo-paced
  /// default.
  final Duration _activityPhase;

  // Projects currently subscribed. The ticker's `run_state_changed`
  // equivalents must carry a project_id the consuming controller has
  // loaded, or they are filtered out as out-of-scope broadcasts -- so the
  // ticker emits one event per subscribed project rather than assuming
  // which project the shell happens to be showing.
  final Set<String> _subscribedProjectIds = {};

  Timer? _activityTicker;
  int _activityPhaseIndex = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> subscribeProject(String projectId) async {
    _subscribedProjectIds.add(projectId);
    _startActivityTicker();
  }

  @override
  Future<void> unsubscribeProject(String projectId) async {
    _subscribedProjectIds.remove(projectId);
    if (_subscribedProjectIds.isEmpty) {
      _activityTicker?.cancel();
      _activityTicker = null;
    }
  }

  // REQ-UI-082 bug-003: without this, both stream controllers were declared
  // but never fed, so every workbench aggregate derived from them was frozen
  // at its seeded value for the life of the demo session.
  void _startActivityTicker() {
    if (_activityTicker != null) return;
    _activityTicker = Timer.periodic(
      _activityPhase,
      (_) => _advanceDemoActivity(),
    );
  }

  // REQ-BUG-013 AC-007: counts completed loops so the terminal phase below
  // can alternate `completed`/`failed` -- the ticker run is always "started
  // elsewhere" (never in the launched-run registry), so under the resolved
  // toast policy its `completed` phase raises no toast at all; alternating
  // in a `failed` phase is what makes the "Run failed" toast demo-reachable
  // without a scripted-workflow change.
  int _tickerLoopCount = 0;

  /// Emits the next step of the four-phase loop, and what each phase does
  /// under the resolved REQ-BUG-013 AC-007 toast policy (no `started` toast
  /// ever; `finished` only for a run THIS client launched; `failed` always;
  /// `cancelled` never):
  ///
  /// 0. a second run starts       -> active runs 1 -> 2; `prepare` (the
  ///    ticker DAG's first node -- REQ-BUG-013 MON-06) also completes here,
  ///    so the compact card's completed count moves off zero as soon as the
  ///    run appears. No toast: the ticker run is never in the launched-run
  ///    registry.
  /// 1. it reaches its gate       -> waiting for you 1 -> 2; a "Waiting for
  ///    you" toast (this policy branch fires regardless of who launched the
  ///    run).
  /// 2. the gate is answered      -> waiting for you 2 -> 1; `approve`
  ///    completes. No toast (not a run-terminal transition).
  /// 3. `rollout` finishes, then the run reaches a terminal status ->
  ///    active runs 2 -> 1. Alternates `completed` (no toast -- the ticker
  ///    run was started elsewhere) and `failed` (always toasts "Run
  ///    failed") on successive loops, so every reachable policy branch this
  ///    loop can produce is actually reached over two loops.
  ///
  /// Every `RunEventKind` the toast host renders except `started` (dropped
  /// by REQ-BUG-013 AC-007) is reachable from this loop alone, and the
  /// ticker's own node-state emissions now leave its DAG's completed-of-3
  /// count truthful at every phase (task-02/AC-002), so a demo session run
  /// with `--target demo` exercises the policy end to end with no scripted-
  /// workflow changes.
  void _advanceDemoActivity() {
    if (_runStateController.isClosed || _nodeStateController.isClosed) return;
    if (_subscribedProjectIds.isEmpty) return;

    final phase = _activityPhaseIndex % 4;
    _activityPhaseIndex++;
    _advanceSandboxActivity(phase);

    switch (phase) {
      case 0:
        _emitTickerRunState('running');
        _nodeStateController.add(
          const NodeRunStateChange(
            runId: _demoTickerRunId,
            nodeRunId: 'demo-nr-ticker-prepare',
            nodeId: 'prepare',
            nodeName: 'Prepare rollout',
            status: 'succeeded',
          ),
        );
      case 1:
        _nodeStateController.add(
          const NodeRunStateChange(
            runId: _demoTickerRunId,
            nodeRunId: 'demo-nr-ticker-approve',
            nodeId: 'approve',
            nodeName: 'Approve rollout',
            status: 'hitl_needed',
          ),
        );
      case 2:
        _nodeStateController.add(
          const NodeRunStateChange(
            runId: _demoTickerRunId,
            nodeRunId: 'demo-nr-ticker-approve',
            nodeId: 'approve',
            nodeName: 'Approve rollout',
            status: 'succeeded',
          ),
        );
      case _:
        // Alternates so both terminal policy branches (silent `completed`,
        // toasting `failed`) are demo-reachable over two loops rather than
        // only ever the one status.
        final failThisLoop = _tickerLoopCount.isOdd;
        _tickerLoopCount++;
        _nodeStateController.add(
          NodeRunStateChange(
            runId: _demoTickerRunId,
            nodeRunId: 'demo-nr-ticker-rollout',
            nodeId: 'rollout',
            nodeName: 'Roll out',
            status: failThisLoop ? 'failed' : 'succeeded',
          ),
        );
        _emitTickerRunState(failThisLoop ? 'failed' : 'completed');
    }
  }

  // REQ-UI-122: Demo Sandbox runs a smaller ticker of its own, in step with
  // Demo Project's, so that while Demo Project is the active project the
  // switcher shows Demo Sandbox with a running run (the seeded one plus the
  // ticker run), a run waiting for input (phases 1-2) and a failed run
  // (phase 3, a fresh run id every loop so each failure counts once).
  int _sandboxLoopCount = 0;

  String get _sandboxTickerRunId =>
      'demo-run-sbxt${_sandboxLoopCount.toString().padLeft(4, '0')}';

  void _advanceSandboxActivity(int phase) {
    if (!_subscribedProjectIds.contains('demo-project-sandbox')) return;
    final runId = _sandboxTickerRunId;
    switch (phase) {
      case 0:
        _sandboxLoopCount++;
        _emitSandboxRunState(_sandboxTickerRunId, 'running');
      case 1:
        _nodeStateController.add(
          NodeRunStateChange(
            runId: runId,
            nodeRunId: '$runId-review',
            nodeId: '$runId-review',
            nodeShortId: 'review',
            nodeName: 'Review',
            status: 'hitl_needed',
          ),
        );
      case 2:
        _nodeStateController.add(
          NodeRunStateChange(
            runId: runId,
            nodeRunId: '$runId-review',
            nodeId: '$runId-review',
            nodeShortId: 'review',
            nodeName: 'Review',
            status: 'succeeded',
          ),
        );
      case _:
        _emitSandboxRunState(runId, 'failed');
    }
  }

  // REQ-BUG-037: like the real server, every run-state frame carries the
  // run's recorded start and, once it ended, end time (`started_at` and
  // `ended_at`); the demo records them when the run starts and ends.
  String _sandboxRunStartedAt = '';

  void _emitSandboxRunState(String runId, String status) {
    final ended = isTerminalRunStatus(status);
    final now = DateTime.now().toUtc().toIso8601String();
    if (!ended) _sandboxRunStartedAt = now;
    _runStateController.add(
      RunStateChange(
        runId: runId,
        pipelineId: 'demo-sandbox-hello',
        status: status,
        projectId: 'demo-project-sandbox',
        runNumber: 100 + _sandboxLoopCount,
        startedAt: _sandboxRunStartedAt,
        endedAt: ended ? now : null,
      ),
    );
  }

  // REQ-BUG-013 SHELL-10: the ticker below is Demo Project's own background
  // activity; Demo Sandbox's smaller ticker is `_advanceSandboxActivity`.
  String _tickerRunStartedAt = '';

  void _emitTickerRunState(String status) {
    final ended = isTerminalRunStatus(status);
    final now = DateTime.now().toUtc().toIso8601String();
    if (!ended) _tickerRunStartedAt = now;
    for (final projectId in _subscribedProjectIds) {
      if (projectId != 'demo-project') continue;
      _runStateController.add(
        RunStateChange(
          runId: _demoTickerRunId,
          pipelineId: 'demo-pipeline',
          status: status,
          projectId: projectId,
          runNumber: _demoTickerRunNumber,
          startedAt: _tickerRunStartedAt,
          endedAt: ended ? now : null,
        ),
      );
    }
  }

  @override
  Future<List<Pipeline>> listPipelines(String projectId) async =>
      _demoPipelinesForProject(projectId);

  // REQ-UI-082 AC-008: the demo's one seeded running run (bug-009's shared
  // id, the same run DemoPipelineOverviewApiService/DemoPipelineMonitorApiService
  // already surface), so the shell's sidebar Runs section and rail/status-bar
  // active-run count are non-zero out of the box rather than showing three
  // empty regions on first launch. REQ-BUG-013 SHELL-10: Demo Sandbox's own
  // pipeline gets its own seeded running run, ignoring `projectId` the same
  // way Demo Project's branch already did -- both are keyed off `pipelineId`
  // alone, which is unique across the two projects' disjoint catalogs.
  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async {
    if (pipelineId == 'demo-pipeline') return [_demoRunningRun];
    if (pipelineId == _demoFanoutPipelineId) {
      return [_demoFanoutRunningRun, _demoFanoutCompletedRun];
    }
    if (pipelineId == 'demo-sandbox-hello') return [_demoSandboxRun];
    if (pipelineId == demoNestedPipelineId) return [_demoNestedRun];
    if (pipelineId == demoSkillToPipelineId) return [_demoSkillToPipelineRun];
    if (pipelineId == demoFanOutPipelineId) return [_demoFanOutItemRunsRun];
    if (pipelineId == demoLifecyclePipelineId) return [_demoLifecycleRun];
    if (pipelineId == demoGroupedPipelineId) return [_demoGroupedRun];
    if (pipelineId == demoFixHelperPipelineId) return [_demoFixHelperRun];
    if (pipelineId == demoFailingScriptPipelineId) {
      return [
        _demoFailingScriptRun,
        ...DemoRunFixWorld.instance.runsOf(pipelineId),
      ];
    }
    if (pipelineId == demoRunFixHelperPipelineId) {
      return DemoRunFixWorld.instance.runsOf(pipelineId);
    }
    if (pipelineId == _demoDecisionFormPipelineId) {
      return [_demoDecisionFormRun];
    }
    if (pipelineId == _demoAgentWatchdogPipeline.id) {
      return [_demoWatchdogRecoveringRun];
    }
    if (pipelineId == demoWatchdogRepairPipelineId) {
      return [_demoWatchdogRepairRun];
    }
    if (pipelineId == _demoWatchdogIntegrationPipeline.id) {
      return [_demoWatchdogIntegrationRun];
    }
    if (pipelineId == _demoWatchdogIntegratePipeline.id) {
      return [_demoWatchdogIntegrateRun];
    }
    return const [];
  }

  // The project-wide form of the listing above, as a current server answers
  // it: every run of the project's pipelines with one of [statuses], newest
  // first, each with its pipeline's id and name. Derived from the per-pipeline
  // seed so the two never disagree about which runs the demo has.
  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) async {
    final projectRuns = <ProjectRun>[];
    for (final pipeline in _demoPipelinesForProject(projectId)) {
      for (final run in await listRunsForPipeline(projectId, pipeline.id)) {
        if (!statuses.contains(run.status)) continue;
        projectRuns.add(
          ProjectRun(
            run: run,
            pipelineId: pipeline.id,
            pipelineName: pipeline.name,
          ),
        );
      }
    }
    projectRuns.sort((a, b) => b.run.startedAt.compareTo(a.run.startedAt));
    return projectRuns;
  }

  @override
  Future<void> subscribeRun(String runId) async {
    // REQ-UI-082 AC-008: a beat after subscribing, put the run's "build"
    // node on a hitl_needed gate -- the same "beat after init" pattern
    // DemoPipelineOverviewApiService already uses for its own node-state
    // broadcast -- so the sidebar's "Needs you" section and the status
    // bar's waiting-for-you count are non-zero too.
    if (runId != _demoRunId) return;
    // REQ-UI-087 AC-002: the sidebar/status-bar current-node text and the
    // compact Runs view's "Active runs" progress line both come from this
    // broadcast channel, never from the monitor's own DAG -- so without an
    // event here the demo run's row showed no current node at all, even
    // though `DemoPipelineMonitorApiService.getDag` already renders
    // `_streamingNodeId` as running. Emitted immediately (no delay): this is
    // the run's starting state, not a later transition.
    _nodeStateController.add(const NodeRunStateChange(
      runId: _demoRunId,
      nodeRunId: 'demo-nr-narrate',
      nodeId: 'demo-node-uuid-narrate',
      nodeShortId: 'narrate',
      nodeName: 'Streaming narration',
      status: 'running',
    ));
    // REQ-UI-093 AC-004: emitted synchronously (no delay) rather than the
    // ~200ms beat this used to wait out. The phone Runs destination renders
    // its Needs-you card from this same broadcast, and a demo step should not
    // have to wait on a timer to see the run it just opened already asking
    // for a reply. The waiting node named here is the one the sidebar/phone
    // Needs-you row navigates to, so it has to be a node that actually
    // exists in the monitor's DAG -- `reviewer-gate`, the hitl_needed node
    // DemoPipelineMonitorApiService seeds for this same run (REQ-UI-083
    // bug-001). The short id and the display label deliberately differ,
    // which is what makes the offline demo exercise the id-vs-label
    // distinction rather than hiding it behind two equal strings.
    if (_nodeStateController.isClosed) return;
    _nodeStateController.add(
      const NodeRunStateChange(
        runId: _demoRunId,
        nodeRunId: 'demo-nr-reviewer-gate',
        nodeId: 'demo-node-uuid-reviewer-gate',
        nodeShortId: 'reviewer-gate',
        nodeName: 'Reviewer gate',
        status: 'hitl_needed',
      ),
    );
  }

  @override
  Future<void> unsubscribeRun(String runId) async {}

  // REQ-UI-093 AC-002: the same DAG snapshot `DemoPipelineMonitorApiService
  // .getDag` renders for the seeded run, so the compact run card's "N of M"
  // progress matches what the demo monitor screen itself shows for that run.
  // REQ-BUG-013 MON-06: the ticker run now has its own small named DAG
  // ([_demoTickerDagSnapshot]) rather than an empty snapshot -- an empty one
  // left the card's total at 0, which used to render the false `0 of 0
  // nodes` line task-02 now omits outright, but a truthful 3-node total is
  // strictly better: the card's progress count actually moves as the ticker
  // advances. Any other (unrecognized) run id still gets an empty snapshot,
  // exactly as a real failed/slow fetch would leave it.
  @override
  Future<DagSnapshot> getDag(String runId, String projectId) async {
    if (runId == _demoRunId) {
      return DemoPipelineMonitorApiService._demoMonitorDagSnapshot;
    }
    if (runId == _demoTickerRunId) {
      return _demoTickerDagSnapshot;
    }
    if (runId == _demoSandboxRunId) {
      return _demoSandboxDagSnapshot;
    }
    if (runId == _demoFixHelperRunId) {
      return _demoFixHelperDagSnapshot;
    }
    final runFixDag = DemoRunFixWorld.instance.dagOf(runId);
    if (runFixDag != null) return runFixDag;
    if (runId == _demoDecisionFormRunId) {
      return _demoDecisionFormDagSnapshot;
    }
    if (runId == demoSkillToPipelineRunId) {
      return demoSkillToPipelineDag(null);
    }
    if (runId == _demoWatchdogRecoveringRunId) {
      return _demoWatchdogRecoveringDagSnapshot;
    }
    if (runId == demoWatchdogRepairRunId) {
      return demoWatchdogRepairDag(null);
    }
    if (runId == _demoWatchdogIntegrationRunId) {
      return _demoWatchdogIntegrationDagSnapshot;
    }
    if (runId == _demoWatchdogIntegrateRunId) {
      return _demoWatchdogIntegrateDagSnapshot;
    }
    final launchedDag = _launchedDagsByRunId[runId];
    if (launchedDag != null) {
      return launchedDag;
    }
    // REQ-BUG-013 AC-007/task-08: launched run ids (demo-run-l*) may not yet
    // be in the map if getDag is called before the stream listener processes
    // the launch event. Return a minimal but non-empty DAG so the canvas
    // renders rather than showing blank, matching the behavior once the
    // listener eventually populates the map. The map entry will override this
    // once ready.
    if (runId.startsWith('demo-run-l')) {
      return DagSnapshot(
        runId: runId,
        nodes: const [
          DagNode(
            id: 'start',
            label: 'Start',
            kind: DagNodeKind.start,
            state: DagNodeState.completed,
          ),
          DagNode(
            id: 'run',
            label: 'Run',
            kind: DagNodeKind.script,
            state: DagNodeState.running,
          ),
        ],
        edges: const [DagEdge(source: 'start', target: 'run')],
      );
    }
    return DagSnapshot(runId: runId, nodes: const [], edges: const []);
  }

  // REQ-BUG-013 AC-007/task-08: drives a launched run's lifecycle on this
  // service's own streams -- running immediately, then completed after two
  // ticker phases -- so the caller's `LaunchedRunsRegistry` entry (recorded
  // by the launcher screen the moment `triggerPipeline` returns) sees a
  // genuine `completed` transition and raises the "Run finished" toast.
  void _onDemoRunLaunched(LaunchedDemoRun launched) {
    final projectId = _demoProjectIdForPipeline(launched.pipelineId);
    if (projectId == null || _runStateController.isClosed) return;

    _launchedDagsByRunId[launched.runId] = _demoLaunchedRunDag(launched);
    final runNumber =
        DemoLaunchedRunRegistry.instance.runFor(launched.runId)?.runNumber ?? 0;

    _runStateController.add(
      RunStateChange(
        runId: launched.runId,
        pipelineId: launched.pipelineId,
        status: 'running',
        projectId: projectId,
        runNumber: runNumber,
        startedAt: DemoLaunchedRunRegistry.instance
            .runFor(launched.runId)
            ?.startedAt,
      ),
    );
    Future<void>.delayed(_activityPhase * 2, () {
      if (_runStateController.isClosed) return;
      DemoLaunchedRunRegistry.instance.updateStatus(
        launched.runId,
        'completed',
      );
      final recorded = DemoLaunchedRunRegistry.instance.runFor(launched.runId);
      _runStateController.add(
        RunStateChange(
          runId: launched.runId,
          pipelineId: launched.pipelineId,
          status: 'completed',
          projectId: projectId,
          runNumber: runNumber,
          startedAt: recorded?.startedAt,
          endedAt: recorded?.endedAt,
        ),
      );
    });
  }

  /// Pushes the `hitl_needed` -> `completed` transition for the seeded
  /// reviewer-gate node once the reply has been answered through the monitor
  /// service. `RunningPipelinesController` drops a waiting node on any
  /// subsequent non-`hitl_needed` status for the same storage node id, which
  /// is what clears the Needs-you entry and the card's Reply action. Against
  /// a real server the same transition arrives on this subscription on its
  /// own; only the offline fakes have to relay it by hand.
  void _clearSeededHitlNode(String runId) {
    if (runId != _demoRunId || _nodeStateController.isClosed) return;
    _nodeStateController.add(
      const NodeRunStateChange(
        runId: _demoRunId,
        nodeRunId: 'demo-nr-reviewer-gate',
        nodeId: 'demo-node-uuid-reviewer-gate',
        nodeShortId: 'reviewer-gate',
        nodeName: 'Reviewer gate',
        status: 'completed',
      ),
    );
  }

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeStateController.stream;

  @override
  void dispose() {
    _activityTicker?.cancel();
    _activityTicker = null;
    unawaited(_hitlResolutions.cancel());
    unawaited(_launchedRuns.cancel());
    _runStateController.close();
    _nodeStateController.close();
  }
}

/// REQ-UI-070: demo-mode incidents backlog service. Serves the shared
/// [_demoIncidentsBacklog] fixture, scoped by the project id a request carries --
/// pipeline-name resolution for the list and its filter dropdown comes from
/// [DemoPipelineApiService] (already wired), not from this service. The offline demo has no live push
/// source, matching [DemoPipelineMonitorApiService.incidentCreated].
class DemoIncidentsApiService implements IncidentsApiService {
  @override
  Future<void> initialize() async {}

  @override
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  }) async {
    final projectPipelineIds = projectId == null
        ? null
        : {
            for (final pipeline in _demoPipelinesForProject(projectId))
              pipeline.id,
          };
    return List.unmodifiable(
      _demoIncidentsBacklog.where((incident) {
        if (projectPipelineIds?.contains(incident.pipelineId) == false) {
          return false;
        }
        if (resolved != null && incident.resolved != resolved) return false;
        if (pipelineId != null && incident.pipelineId != pipelineId) {
          return false;
        }
        return true;
      }),
    );
  }

  @override
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  }) async {
    final owned = await listIncidents(resolved: false, projectId: projectId);
    final resolvedIds = [
      for (final incident in owned)
        if (incidentIds.contains(incident.id)) incident.id,
    ];
    for (final (index, incident) in _demoIncidentsBacklog.indexed) {
      if (resolvedIds.contains(incident.id)) {
        _demoIncidentsBacklog[index] = incident.copyWith(resolved: true);
      }
    }
    return resolvedIds;
  }

  @override
  Stream<Incident> get incidentCreated => const Stream<Incident>.empty();

  @override
  Stream<List<int>> get incidentsClosed => const Stream<List<int>>.empty();

  @override
  void dispose() {}
}

// Runs whose notes were opened this session; every monitor service instance of
// the demo reads it.
final Set<String> _demoReadRunNotes = {};

// REQ-UI-103 AC-004: the global thread's seeded messages, chronologically
// ordered. The last message's body/timestamp must equal the
// `listChatThreads` preview (`lastMessagePreview`/`lastActivityAt`), and
// `'demo-owner'` is the demo user id (`DemoAuthClient.login` returns
// `AuthResult(userId: 'demo-owner')`), so message 1 renders as an own bubble
// offline.
List<ChatMessage> _demoGlobalThreadMessages(String runId) => [
      ChatMessage(
        id: 1,
        runId: runId,
        authorUserId: 'demo-owner',
        authorDisplayName: 'Demo owner',
        body: 'Kicked off the deploy; watching the build step.',
        createdAt: _demoAgo(const Duration(minutes: 9)),
      ),
      ChatMessage(
        id: 2,
        runId: runId,
        authorUserId: 'demo-reviewer',
        authorDisplayName: 'Reviewer',
        body: 'Build logs show it waiting on the artifact cache.',
        createdAt: _demoAgo(const Duration(minutes: 7)),
      ),
      ChatMessage(
        id: 3,
        runId: runId,
        authorUserId: 'demo-reviewer',
        authorDisplayName: 'Reviewer',
        body: 'Deploy looks stalled on the build step.',
        createdAt: _demoAgo(const Duration(minutes: 5)),
      ),
    ];

/// REQ-UI-062: demo-mode editor-launch service. `isAvailable` returns `true`
/// unconditionally -- unlike the `dart:io`/web implementations, the offline
/// demo never touches a real filesystem or process, so the "Open in editor"
/// menu is shown on every target, including web. [listWorktrees] builds its
/// fixture from the requested workspace path: a fixed main worktree, the
/// project's own workspace as a linked worktree (unless it *is* the main
/// root), and one detached worktree -- so every demo project gets a `current`
/// row, and `main` and `current` land on different rows wherever the
/// workspace is a linked worktree ([Worktree.isMain] reflects porcelain
/// position, not a path comparison). [launchEditor] spawns nothing; it
/// records every call into [launchedPaths] instead.
class DemoEditorLaunchService implements EditorLaunchService {
  static const mainWorktreePath = '/home/demo/artalized';
  static const detachedWorktreePath = '/home/demo/artalized/.worktrees/spike';

  final List<String> launchedPaths = [];

  @override
  Future<bool> isAvailable(String workspacePath) async => true;

  @override
  Future<List<Worktree>> listWorktrees(String workspacePath) async {
    const main = Worktree(
      path: mainWorktreePath,
      branch: 'master',
      isMain: true,
    );
    const detached = Worktree(path: detachedWorktreePath, isDetached: true);
    if (main.matchesPath(workspacePath)) {
      return const [main, detached];
    }
    final branch = workspacePath
        .split('/')
        .lastWhere((segment) => segment.isNotEmpty, orElse: () => 'feature');
    return [main, Worktree(path: workspacePath, branch: branch), detached];
  }

  @override
  Future<String?> readConfiguredEditor(String workspacePath) async => 'code';

  @override
  Future<void> launchEditor({
    required String editorCommand,
    required String worktreePath,
  }) async {
    launchedPaths.add(worktreePath);
  }
}

/// Demo-mode monitor service. The offline demo opens the monitor screen after
/// a launch (to confirm `trigger_pipeline` fired) and from the overview's
/// pipeline tile / running-run row; it serves one seeded run whose DAG and
/// node fixtures render the full monitor surface without a WebSocket or a
/// live server.
class DemoPipelineMonitorApiService
    with
        MonitorNodeRunDetailSource,
        MonitorIncidentSource,
        MonitorRunUsageSource,
        MonitorTokenEconomicsSource,
        MonitorRunControlSource,
        MonitorScopedDagSource,
        MonitorScopedThreadSource,
        MonitorNodeHistorySource,
        MonitorNodeAnalyticsSource,
        MonitorPipelineAuditSource,
        MonitorDeepAuditSource,
        MonitorAuditPatchSource,
        MonitorNodeReplaySource,
        MonitorRunAuditSource,
        HitlChoiceAnswering
    implements PipelineMonitorApiService {
  // REQ-PIPELINE-058: a demo agent node whose reasoning/tool-call output is
  // streamed live. The offline demo emits simulated `node.output_chunk` events
  // so the run monitor shows accumulating agent output without a real server.
  // The run id is the file-level `_demoRunId` shared with the overview
  // fixture (bug-009).
  static const _streamingNodeId = 'narrate';
  static const _streamingNodeRunId = 'nr-demo-narrate';

  // REQ-PIPELINE-059: a demo INTERACTIVE agent node whose reasoning/tool-call
  // output was captured under a streaming-enabled binding -- the offline
  // counterpart to the `agent-dialogue` pipeline's live `concierge` node.
  // Unlike [_streamingNodeId] (which streams live via [_emitDemoStream]),
  // this fixture is terminal/read-only: the offline demo has no live
  // hitl.pending push mechanism (see the generic two-turn history below), so
  // its conversation and reasoning are both seeded statically through
  // [fetchThreadHistory] instead. It demonstrates the run monitor's
  // "Show reasoning" toggle: the reasoning/tool-call chunks below are held
  // out of the conversation timeline and surfaced only via that toggle.
  static const _interactiveStreamingNodeId = 'concierge';

  final _outputChunksController = StreamController<NodeOutputChunk>.broadcast();
  bool _streamStarted = false;

  // Chunks already emitted by the simulated stream, mirroring the server's
  // chunk persistence (REQ-PIPELINE-058): `fetchThreadHistory` replays them so
  // reopening the streaming node's thread renders the full transcript instead
  // of an empty panel (bug-010) — the same behavior the live server provides.
  final List<NodeThreadOutputChunk> _persistedStreamChunks = [];

  // REQ-CLI-018 — the persisted invocation context for the demo run. A
  // terminal-triggered run carries the caller's worktree/branch/repo plus the
  // server-resolved execution directory; the offline demo exposes the same
  // contract so the run-detail surface can render it without a live server,
  // returning null for a run that was not terminal-triggered.
  InvocationContext? invocationContextForRun(String runId) =>
      runId == _demoRunId ? _demoInvocationContext : null;

  // REQ-BUG-013 SHELL-10: which pipeline this monitor instance was opened
  // for, so `listRuns`/`getDag` can serve Demo Sandbox's own run and DAG
  // instead of Demo Project's four seeded runs.
  String? _pipelineId;

  @override
  Future<void> initialize(String projectId, String pipelineId) async {
    _pipelineId = pipelineId;
  }

  // REQ-UI-083: mutable copy of the seeded running run, so [cancelRun] can
  // flip its status locally. There is no live server for the offline demo
  // to actually cancel against, but the Stop control must not be a lie
  // about the run's own state once pressed.
  PipelineRun _monitoredRunningRun = _demoRunningRun;

  // bug-009: the monitor controller only selects a run from this list — an
  // empty list left the whole monitor surface ("No DAG data available.")
  // unreachable in the offline demo. Serve the one seeded running run the
  // overview also references, so both entry paths select it and the DAG,
  // node details, and the failed node's Incidents block render.
  @override
  Future<List<PipelineRun>> listRuns() async {
    // REQ-UI-102 AC-5: any run the offline launcher started for this
    // pipeline, so a launch-to-monitor handoff selects the actual launched
    // run rather than silently falling back to `runs.first` (see the
    // registry's own note).
    final launched = DemoLaunchedRunRegistry.instance.runsFor(_pipelineId);
    if (_pipelineId == 'demo-sandbox-hello') {
      return [_demoSandboxRun, ..._demoSandboxHistory, ...launched];
    }
    if (_pipelineId == demoFixHelperPipelineId) {
      return [_demoFixHelperRun, ...launched];
    }
    if (_pipelineId == demoFailingScriptPipelineId) {
      return [
        _demoFailingScriptRun,
        ...DemoRunFixWorld.instance.runsOf(_pipelineId),
        ...launched,
      ];
    }
    if (_pipelineId == demoRunFixHelperPipelineId) {
      return DemoRunFixWorld.instance.runsOf(_pipelineId);
    }
    if (_pipelineId == _demoDecisionFormPipelineId) {
      return [_demoDecisionFormRun, ...launched];
    }
    if (_pipelineId == _demoAgentWatchdogPipeline.id) {
      return [_demoWatchdogRecoveringRun, ...launched];
    }
    if (_pipelineId == demoWatchdogRepairPipelineId) {
      return [_demoWatchdogRepairRun, ...launched];
    }
    if (_pipelineId == _demoWatchdogIntegrationPipeline.id) {
      return [_demoWatchdogIntegrationRun, ...launched];
    }
    if (_pipelineId == _demoWatchdogIntegratePipeline.id) {
      return [_demoWatchdogIntegrateRun, ...launched];
    }
    if (_pipelineId == _demoFanoutPipelineId) {
      return [_demoFanoutRunningRun, _demoFanoutCompletedRun, ...launched];
    }
    if (_pipelineId == demoSkillToPipelineId) {
      return [_demoSkillToPipelineRun, ...launched];
    }
    if (_pipelineId == demoNestedPipelineId) {
      return [_demoNestedRun, ...launched];
    }
    if (_pipelineId == demoFanOutPipelineId) {
      return [_demoFanOutItemRunsRun, ...launched];
    }
    if (_pipelineId == demoLifecyclePipelineId) {
      return [_demoLifecycleRun, ...launched];
    }
    if (_pipelineId == demoGroupedPipelineId) {
      return [_demoGroupedRun, ...launched];
    }
    if (_pipelineId == demoAuditedPipelineId) {
      return [_demoSeededAuditedRun, ..._demoAuditTargetHistory, ...launched];
    }
    return [
      _monitoredRunningRun,
      _demoFailedRun,
      _demoCompletedRun,
      _demoCancelledRun,
      _demoIncompleteRun,
      demoRefusedRun,
      ...launched,
    ];
  }

  @override
  Future<void> cancelRun(String runId) async {
    if (runId != _monitoredRunningRun.id) {
      return;
    }
    _monitoredRunningRun = PipelineRun(
      id: _monitoredRunningRun.id,
      runNumber: _monitoredRunningRun.runNumber,
      branch: _monitoredRunningRun.branch,
      status: 'cancelled',
      startedAt: _monitoredRunningRun.startedAt,
      endedAt: _monitoredRunningRun.endedAt,
      failureReason: _monitoredRunningRun.failureReason,
      failureKind: _monitoredRunningRun.failureKind,
      bindingProfile: _monitoredRunningRun.bindingProfile,
    );
  }

  // REQ-SERVER-037: flips the seeded running run's status the same way
  // [cancelRun] does, and pushes the transition through [_runStateController]
  // so the offline demo walkthrough (doc/demo.md) exercises the same
  // `run_state_changed`-driven refresh a live server's runs.pause/runs.resume
  // reply triggers.
  final _runStateController = StreamController<RunStatusChange>.broadcast();

  void _setMonitoredRunStatus(String status) {
    _monitoredRunningRun = PipelineRun(
      id: _monitoredRunningRun.id,
      runNumber: _monitoredRunningRun.runNumber,
      branch: _monitoredRunningRun.branch,
      status: status,
      startedAt: _monitoredRunningRun.startedAt,
      endedAt: _monitoredRunningRun.endedAt,
      failureReason: _monitoredRunningRun.failureReason,
      failureKind: _monitoredRunningRun.failureKind,
      bindingProfile: _monitoredRunningRun.bindingProfile,
    );
    _runStateController.add(
      RunStatusChange(runId: _monitoredRunningRun.id, status: status),
    );
  }

  @override
  Future<void> pauseRun(String runId) async {
    if (runId != _monitoredRunningRun.id) {
      return;
    }
    _setMonitoredRunStatus('paused');
  }

  @override
  Future<void> resumeRun(String runId) async {
    if (runId != _monitoredRunningRun.id) {
      return;
    }
    _setMonitoredRunStatus('running');
  }

  // REQ-PIPELINE-021: a node pruned by a falsy `when` gate. The demo run
  // carries a `publish` node gated on `config.enable_optional_stage == true`;
  // evaluated once at startup against the (false) demo config it is `skipped`,
  // and its `announce` descendant is pruned along with it. Surfacing both in
  // the offline demo lets the monitor render the distinct grayed-out `skipped`
  // cards — and the read-only "Node skipped" detail — without a live server.
  static const _gatedNodeId = 'publish';
  static const _prunedNodeId = 'announce';

  // REQ-EXTENSION-034: the config-scope counterpart of the pair above. The
  // gate reads the pipeline's own declared config (`when-skip-config`), not
  // the workspace config; falsy at startup, so both nodes render `skipped`.
  static const _configGatedNodeId = 'preview_publish';
  static const _configPrunedNodeId = 'announce_config';

  // REQ-SERVER-028: a failed script node whose failure the demo incident
  // store attributes incidents to, so the monitor's Failure Detail surfaces
  // the incident rows (occurrence count, resolved/open chip, Resolve action)
  // without a live server.
  static const _failedNodeId = 'deploy';

  // REQ-PIPELINE-113: a failed node whose failure is environmental (the git
  // remote rejected authentication). The Agent Watchdog does not repair it,
  // so its Failure Detail names the class and no recovery run exists.
  static const _environmentalFailedNodeId = 'push_release';

  // REQ-UI-115: a failed node whose Agent Watchdog recovery was skipped because
  // the run budget cap was already reached before its first attempt. The
  // monitor marks it "Recovery not attempted: Budget cap" instead of showing it
  // as an attempted recovery. (No shipped demo pipeline reaches the cap before
  // its first attempt, so this node exists in the offline demo only.)
  static const _budgetCappedNodeId = 'publish_docs';

  // An agent node that declared `capabilities.credentials: [GH_TOKEN]` and
  // whose `gh` call was still rejected: its Failure Detail lists the conveyed
  // credential beside `network`, the boundary the node's execution was granted.
  static const _agentCredentialNodeId = 'open_pull_request';

  // REQ-UI-081 AC-003/AC-005: before this requirement, `DagNodeWidget`'s
  // state badge silently dropped `hitlNeeded`, `cancelled` and `paused` --
  // no badge rendered at all for those three states. `StatusPalette.forState`
  // is now total over `DagNodeState`, and these three fixtures are the demo
  // evidence that the gap actually closed: every state the palette defines
  // renders a badge (with the palette's colour) somewhere reachable in the
  // offline demo, in both themes.
  static const _hitlNeededNodeId = 'reviewer-gate';
  static const _cancelledNodeId = 'regional-rollout';
  static const _pausedNodeId = 'budget-approval';

  // REQ-UI-083 task-10 (AC-004/AC-007): the reviewer-gate node's per-run
  // execution id -- the demo counterpart to the streaming node's
  // `_streamingNodeRunId` above -- so the seeded [HitlPendingItem] and the
  // prompt chunks [fetchPrompt] emits key on the same id the real wire uses
  // to correlate a pending item with its prompt and its reply.
  static const _hitlNeededNodeRunId = 'nr-demo-reviewer-gate';

  // REQ-BUG-013 AC-006 (SHELL-03): the reviewer-gate's own pending turn index
  // -- shared by the pending item, `fetchPrompt`, and the reply verbs'
  // expected `turnIndex` -- kept strictly greater than every turn index its
  // resolved history (turns 0 and 1, see `fetchThreadHistory`) returns, so
  // the pending question renders last and separately rather than colliding
  // with the generic fallback's default `turnIndex: 0`.
  static const _hitlNeededTurnIndex = 2;

  // A fixed few-minutes-old timestamp (rather than "now") so the cockpit's
  // Waiting-for-you wait-duration timer shows a non-trivial elapsed time as
  // soon as the demo opens, instead of counting up from zero. Uses the
  // shared [_demoNow] session anchor (REQ-BUG-013 COPY-02) rather than its
  // own `DateTime.now()` call, for consistency with every other seeded
  // timestamp in this file.
  static final String _hitlNeededTimestamp =
      _demoAgo(const Duration(minutes: 6));

  // REQ-BUG-013 bug-002: the reviewer-gate's pending question, shared by
  // `fetchPrompt` (the streamed prompt chunk) and `fetchThreadHistory` (the
  // pending turn's own `prompt` field) so the two copies cannot drift apart.
  static const _hitlNeededPromptText =
      'Narration draft is ready for release 0.9 — reply with any '
      'edits, or accept to publish as written.';

  // REQ-BUG-013 bug-002: the reply text `_resolveDemoHitlItem` records for
  // the reviewer-gate's pending turn, mirroring how the real server's
  // `hitl_items` row gets its `response` filled in once
  // `hitl.respond.message`/`hitl.respond.accept` resolves it -- null before
  // resolution, populated after.
  String? _hitlNeededResponse;

  // The reviewer-gate offers two one-tap answers beside its free-text reply,
  // so the offline demo shows a `choice` question.
  static const _hitlNeededChoices = [
    HitlChoiceOption(label: 'Publish now', value: 'publish'),
    HitlChoiceOption(label: 'Hold for 1.0', value: 'hold'),
  ];

  final _hitlPendingController = StreamController<HitlPendingItem>.broadcast();
  bool _hitlPendingStarted = false;

  final _hitlPromptController = StreamController<HitlPromptChunk>.broadcast();
  final _draftUpdatesController = StreamController<HitlDraft>.broadcast();

  // Flips true once [_resolveDemoHitlItem] has fired, so a reply the offline
  // demo already resolved does not re-seed the pending item or re-answer.
  bool _hitlNeededResolved = false;

  // REQ-PIPELINE-129: the decision-form gate's own resolution state.
  bool _decisionGateResolved = false;
  String? _decisionGateResponse;
  // The skill-to-pipeline gate's decision; null while it still waits.
  String? _skillGateResponse;

  // REQ-UI-083 task-10: the offline demo previously never pushed a node
  // state transition at all -- [cancelRun] flipped the run's own status
  // locally instead. The reviewer-gate reply round trip needs a genuine
  // push so the shared monitor controller clears the pending item the same
  // way it would against a live server (see
  // `PipelineMonitorController._subscribeToStateChanges`'s hitlNeeded exit
  // handling).
  final _stateChangesController =
      StreamController<DagNodeStateChange>.broadcast();

  @override
  Future<List<Incident>> listIncidents({String? runId}) async =>
      List.unmodifiable(
        runId == null
            ? _demoIncidentsBacklog
            : _demoIncidentsBacklog.where(
                (incident) => incident.runId == runId,
              ),
      );

  // The offline demo has no live server pushing `incident_created`
  // broadcasts; its incident store is the static fixture above, so the push
  // surface is inert (never fires).
  @override
  Stream<Incident> get incidentCreated => const Stream<Incident>.empty();

  @override
  Future<Incident> resolveIncident(int incidentId) async {
    final index = _demoIncidentsBacklog.indexWhere(
      (incident) => incident.id == incidentId,
    );
    if (index < 0) {
      throw PipelineMonitorApiException('Incident not found: $incidentId');
    }
    final resolved = _demoIncidentsBacklog[index].copyWith(resolved: true);
    _demoIncidentsBacklog[index] = resolved;
    return resolved;
  }

  @override
  Future<DagSnapshot> getDag(String runId) async {
    // REQ-UI-102 AC-5: a launched run gets the same DAG the running-pipelines
    // fake reports for it, instead of silently rendering the unrelated seeded
    // fixture under a run id that does not otherwise appear in it.
    final launchedPipelineId =
        DemoLaunchedRunRegistry.instance.pipelineIdFor(runId);
    if (launchedPipelineId != null) {
      return _demoLaunchedRunDag(
        LaunchedDemoRun(runId: runId, pipelineId: launchedPipelineId),
      );
    }
    if (runId == _demoFanoutRunningRunId ||
        runId == _demoFanoutCompletedRunId) {
      return _demoLaunchedRunDag(
        LaunchedDemoRun(runId: runId, pipelineId: _demoFanoutPipelineId),
      );
    }
    if (runId == _demoFixHelperRunId) return _demoFixHelperDagSnapshot;
    final runFixDag = DemoRunFixWorld.instance.dagOf(runId);
    if (runFixDag != null) return runFixDag;
    if (runId == _demoDecisionFormRunId) return _demoDecisionFormDagSnapshot;
    if (runId == demoRefusedRunId) return _demoRefusedRunDagSnapshot;
    if (runId == _demoWatchdogRecoveringRunId) {
      return _demoWatchdogRecoveringDagSnapshot;
    }
    if (runId == _demoWatchdogIntegrationRunId) {
      return _demoWatchdogIntegrationDagSnapshot;
    }
    if (runId == _demoWatchdogIntegrateRunId) {
      return _demoWatchdogIntegrateDagSnapshot;
    }
    if (runId == demoNestedRunId) return demoNestedDag(null);
    if (runId == demoSkillToPipelineRunId) return demoSkillToPipelineDag(null);
    // REQ-UI-116: the failed run whose `deploy` node carries a repair run.
    if (runId == demoWatchdogRepairRunId) return demoWatchdogRepairDag(null);
    // REQ-BUG-021: the fan-out run whose interior nodes carry per-item executions.
    if (runId == demoFanOutRunId) return demoFanOutDag();
    // REQ-BUG-041: the run whose graph holds conditional edges and a retry loop.
    if (runId == demoLifecycleRunId) return demoLifecycleDag;
    // REQ-UI-131: the run whose nodes are in named groups.
    if (runId == demoGroupedRunId) return demoGroupedDag;
    if (_isAuditTargetRun(runId)) return demoAuditedDag(runId);
    if (_demoSandboxHistory.any((run) => run.id == runId)) {
      return _demoSandboxFinishedDag(runId);
    }
    return runId == _demoSandboxRunId ? _demoSandboxDagSnapshot : _demoMonitorDagSnapshot;
  }

  // REQ-UI-113: scoped `runs.dag` for the nested demo run; any other run or
  // scope answers like the server's `scope_not_found`.
  @override
  Future<DagSnapshot> getScopedDag(String runId, String variableScope) async {
    // REQ-PIPELINE-107: the audited demo run's one sub-run.
    if (_isAuditTargetRun(runId) &&
        variableScope == demoAuditedSubRunScope(runId)) {
      return demoAuditedDag(runId, variableScope: variableScope);
    }
    // REQ-UI-116: the repair pipeline's DAG, served for the repair scope.
    if (runId == demoWatchdogRepairRunId) {
      try {
        return demoWatchdogRepairDag(variableScope);
      } on StateError {
        throw PipelineMonitorApiException('scope_not_found');
      }
    }
    if (runId != demoNestedRunId && runId != demoSkillToPipelineRunId) {
      throw PipelineMonitorApiException('scope_not_found');
    }
    try {
      return runId == demoNestedRunId
          ? demoNestedDag(variableScope)
          : demoSkillToPipelineDag(variableScope);
    } on StateError {
      throw PipelineMonitorApiException('scope_not_found');
    }
  }

  // REQ-UI-113: the nested run's streaming node replays the chunks emitted so
  // far for its own scope only, as `hitl.history` with `variable_scope` does.
  @override
  Future<NodeThreadHistory> fetchScopedThreadHistory(
    String runId,
    String nodeId,
    String variableScope,
  ) async {
    // REQ-PLATFORM-053: the improver gate's one review turn.
    if (runId == demoSkillToPipelineRunId &&
        nodeId == demoSkillGateNodeId &&
        variableScope == demoSkillImproverScope) {
      return NodeThreadHistory(
        nodeRunId: demoSkillGateNodeRunId,
        turns: [
          NodeThreadTurn(
            turnIndex: 0,
            prompt: demoSkillGatePromptText,
            response: _skillGateResponse,
            reviewContent: ReviewPromptContent.fromContentBlocks(
              demoSkillGateReviewBlocks,
            ),
          ),
        ],
      );
    }
    final isDeepStream = runId == demoNestedRunId &&
        nodeId == demoNestedStreamingNodeId &&
        variableScope == demoNestedDeepScope;
    return NodeThreadHistory(
      nodeRunId: isDeepStream ? demoNestedDeepNodeRunId : null,
      turns: const [],
      outputChunks: isDeepStream
          ? List.unmodifiable(_persistedNestedChunks)
          : const [],
    );
  }

  final List<NodeThreadOutputChunk> _persistedNestedChunks = [];

  Timer? _nestedStreamTimer;
  int _nestedChunkIndex = 0;

  // Cycles through [demoNestedChunks] while the nested run stays subscribed,
  // each chunk tagged with its own scope exactly as the server tags a chunk
  // frame. It repeats rather than stopping so a monitor stepped in at any
  // moment sees the deepest level stream live.
  void _emitNestedDemoStream() {
    if (_nestedStreamTimer != null) return;
    _nestedStreamTimer =
        Timer.periodic(const Duration(milliseconds: 600), (_) {
      if (_outputChunksController.isClosed) return;
      final (scope, content) =
          demoNestedChunks[_nestedChunkIndex % demoNestedChunks.length];
      _nestedChunkIndex++;
      final isDeep = scope == demoNestedDeepScope;
      if (isDeep) {
        _persistedNestedChunks.add(NodeThreadOutputChunk(
          seq: _persistedNestedChunks.length,
          content: content,
          stream: 'stdout',
        ));
      }
      _outputChunksController.add(NodeOutputChunk(
        runId: demoNestedRunId,
        nodeId: demoNestedStreamingNodeId,
        content: content,
        nodeRunId: isDeep ? demoNestedDeepNodeRunId : demoNestedTopNodeRunId,
        seq: isDeep ? _persistedNestedChunks.length - 1 : _nestedChunkIndex,
        variableScope: scope,
      ));
    });
  }

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      runId == _demoWatchdogIntegrationRunId
      ? _demoWatchdogIntegrationNodeOutputs
      : runId == demoFanOutRunId
      ? demoFanOutNodeOutputs()
      : const {};

  // REQ-UI-138: a run of the audit target pipeline, seeded or launched.
  static bool _isAuditTargetRun(String runId) =>
      runId == demoSeededAuditedRunId ||
      _demoAuditTargetHistory.any((run) => run.id == runId) ||
      DemoLaunchedRunRegistry.instance.pipelineIdFor(runId) ==
          demoAuditedPipelineId;

  // REQ-PIPELINE-107: the per-run audit recorded for the seeded run; any other
  // run has no audit block, so the monitor shows no audit UI for it.
  @override
  Future<RunAuditSnapshot> getRunAudit(String runId) async =>
      demoRunAuditSnapshot(runId, isAuditTarget: _isAuditTargetRun(runId));

  // REQ-UI-138: the runs a pipeline audit reads, newest first as the server
  // lists them.
  Future<List<PipelineRun>> _finishedRuns() async =>
      (await listRuns()).where((run) => isTerminalRunStatus(run.status)).toList()
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  Future<DemoAuditTarget> _auditTarget() async {
    final runs = await _finishedRuns();
    final pipelineId = _pipelineId ?? 'demo-pipeline';
    return DemoAuditTarget(
      pipelineId: pipelineId,
      runs: runs,
      nodeIds: runs.isEmpty || pipelineId == demoAuditedPipelineId
          ? const []
          : [for (final node in (await getDag(runs.first.id)).nodes) node.id],
    );
  }

  @override
  Future<PipelineAudit> getPipelineAudit({
    int? lastRuns,
    String? startedAfter,
    String? startedBefore,
  }) async => demoPipelineAudit(
    await _auditTarget(),
    lastRuns: lastRuns,
    startedAfter: startedAfter,
    startedBefore: startedBefore,
  );

  @override
  Future<DeepAudit> planDeepAudit({
    required List<String> nodes,
    List<String> rejudge = const [],
    int? lastRuns,
  }) async => DemoDeepAudits.instance.plan(
    await _auditTarget(),
    nodes: nodes,
    rejudge: rejudge,
    lastRuns: lastRuns,
  );

  @override
  Future<DeepAuditApproval> approveDeepAudit(
    String deepAuditId, {
    required List<String> drop,
    required int capTokens,
  }) async => DemoDeepAudits.instance.approve(
    await _auditTarget(),
    deepAuditId,
    drop: drop,
    capTokens: capTokens,
  );

  @override
  Future<DeepAudit> getDeepAudit(String deepAuditId) async =>
      DemoDeepAudits.instance.read(deepAuditId);

  @override
  Future<DeepAuditList> listDeepAudits() async =>
      DemoDeepAudits.instance.list(await _auditTarget());

  // REQ-PIPELINE-109: patches for the findings of those audits.
  @override
  Future<AuditPatchPlan> planAuditPatches(
    String deepAuditId, {
    required List<String> verdictIds,
  }) async => DemoAuditPatches.instance.plan(deepAuditId, verdictIds);

  @override
  Future<AuditPatchPlan> approveAuditPatches(
    String planId, {
    required List<String> drop,
    required int capTokens,
  }) async => DemoAuditPatches.instance.approve(
    planId,
    drop: drop,
    capTokens: capTokens,
    integrationRunId: _demoWatchdogIntegrateRunId,
  );

  @override
  Future<AuditPatchPlan> getAuditPatchPlan(String planId) async =>
      DemoAuditPatches.instance.read(planId);

  @override
  Future<List<AuditPatch>> listAuditPatches({
    String? deepAuditId,
    String? runId,
  }) async =>
      DemoAuditPatches.instance.list(deepAuditId: deepAuditId, runId: runId);

  @override
  Future<Map<String, NodeRunDetail>> getNodeRunDetails(String runId) async => {
        ..._seededNodeRunDetails(runId),
        // REQ-UI-116 AC-004: the skill-bound watchdog example mid-recovery --
        // the `watchdog_recovery` usage row beside the recovery invocation's
        // final output, recorded apart from the node's own output. Applied
        // after the seeded details because `deploy` is also their failed node.
        if (runId == _demoWatchdogRecoveringRunId)
          'deploy': _demoWatchdogRecoveryDetail,
      };

  static final _demoWatchdogRecoveryDetail = NodeRunDetail.fromJson(const {
            'status': 'running',
            'start_timestamp': '2026-07-04T10:30:00Z',
            'invocation_count': 2,
            'invocations': [
              {
                'attempt_number': 1,
                'invocation_kind': 'script_node',
                'outcome_status': 'error',
                'usage_reported': false,
                'served_model': null,
                'created_at': '2026-07-04T10:30:01Z',
              },
              {
                'attempt_number': 1,
                'invocation_kind': 'watchdog_recovery',
                'outcome_status': 'success',
                'usage_reported': true,
                'usage': {
                  'input_tokens': 310,
                  'output_tokens': 95,
                  'cache_creation_tokens': null,
                  'cache_read_tokens': null,
                  'thinking_tokens': null,
                  'reported_cost': 0.006,
                },
                'served_model': 'claude-sonnet-5',
                'created_at': '2026-07-04T10:30:05Z',
              },
            ],
            'recovery_outputs': [
              {
                'attempt': 1,
                'output':
                    'Re-pointed deploy at the standby host and re-ran the '
                        'release; the standby accepted it.',
              },
            ],
          });

  Map<String, NodeRunDetail> _seededNodeRunDetails(String runId) => {
        // REQ-BUG-021: one timing record per fan-out item execution.
        if (runId == demoFanOutRunId) ...demoFanOutNodeRunDetails(),
        // REQ-UI-036: seed the Resolved Inputs and Status Timeline sub-sections
        // so the offline demo shows the enriched detail panel without a live
        // server or run feed.
        _streamingNodeId: NodeRunDetail.fromJson(const {
          'status': 'running',
          'start_timestamp': '2026-07-04T10:15:00Z',
          // REQ-UI-127: the identity the inspector's History tab lists by.
          'node_identity': demoNarrateIdentity,
          'resolved_inputs': {
            'request': 'Narrate the release notes for the 0.9 milestone.',
          },
          // REQ-PIPELINE-076: mirrors the DAG fixture's usage above so a
          // freshly (re)selected run shows the same figures immediately,
          // matching how `_withUsageFromDetails` seeds them from `runs.get`.
          'usage': {
            'input_tokens': 420,
            'output_tokens': 180,
            'cache_creation_tokens': null,
            'cache_read_tokens': null,
            'thinking_tokens': null,
            'reported_cost': 0.012,
          },
          'served_model': 'claude-sonnet-5',
          // REQ-PIPELINE-082 AC-004: three ledger rows -- an output-schema
          // retry followed by a watchdog recovery before the attempt that
          // finally succeeded -- so the offline demo shows the "x3" badge
          // and a per-attempt breakdown without a live server.
          'invocation_count': 3,
          'invocations': [
            {
              'attempt_number': 1,
              'invocation_kind': 'agent_node',
              'outcome_status': 'error',
              'usage_reported': true,
              'usage': {
                'input_tokens': 150,
                'output_tokens': 40,
                'cache_creation_tokens': null,
                'cache_read_tokens': null,
                'thinking_tokens': null,
                'reported_cost': 0.003,
              },
              'served_model': 'claude-sonnet-5',
              'created_at': '2026-07-04T10:15:01Z',
            },
            {
              'attempt_number': 1,
              'invocation_kind': 'output_schema_retry',
              'outcome_status': 'error',
              // Demonstrates the absent-vs-zero distinction (AC-002): this
              // attempt's tool reported nothing at all before it failed.
              'usage_reported': false,
              'served_model': null,
              'created_at': '2026-07-04T10:15:03Z',
            },
            {
              'attempt_number': 1,
              'invocation_kind': 'watchdog_recovery',
              'outcome_status': 'success',
              'usage_reported': true,
              'usage': {
                'input_tokens': 270,
                'output_tokens': 140,
                'cache_creation_tokens': null,
                'cache_read_tokens': null,
                'thinking_tokens': null,
                'reported_cost': 0.009,
              },
              'served_model': 'claude-sonnet-5',
              'created_at': '2026-07-04T10:15:06Z',
            },
          ],
        }),
        // REQ-PIPELINE-072: seed the composed failed-node diagnostic so the
        // offline demo's Failure Detail panel shows the Declared Contract
        // sub-section (declared output never produced, granted-capability
        // boundary) without a live server.
        _failedNodeId: NodeRunDetail.fromJson(const {
          'status': 'failed',
          'start_timestamp': '2026-07-04T10:20:00Z',
          'end_timestamp': '2026-07-04T10:20:00Z',
          'failure_diagnostic': '{"node_id": "$_failedNodeId", '
              '"node_type": "script", "declared_inputs": [], '
              '"declared_outputs": [{"name": "deploy_status", '
              '"type": "string", "required": true, "observed": null, '
              '"supplied": false}], "granted_capabilities": [], '
              '"capability_boundary_note": "these are the capabilities '
              'this node\'s execution was granted; they are a fixed '
              'boundary for this run and may not be exceeded by recovery", '
              '"configuration_finding": false, '
              '"configuration_finding_detail": null, '
              '"failure_class": "code_or_definition"}',
        }),
        // REQ-PIPELINE-113: an environmental failure -- the class is named
        // beside its cause and no Agent Watchdog recovery run follows it.
        _environmentalFailedNodeId: NodeRunDetail.fromJson(const {
          'status': 'failed',
          'start_timestamp': '2026-07-04T10:21:00Z',
          'end_timestamp': '2026-07-04T10:21:00Z',
          'failure_diagnostic': '{"node_id": "$_environmentalFailedNodeId", '
              '"node_type": "script", "declared_inputs": [], '
              '"declared_outputs": [], "granted_capabilities": [], '
              '"capability_boundary_note": "these are the capabilities '
              'this node\'s execution was granted; they are a fixed '
              'boundary for this run and may not be exceeded by recovery", '
              '"configuration_finding": true, '
              '"configuration_finding_detail": "a git remote is unreachable '
              'or rejected the node\'s authentication -- fix the remote or '
              'its credentials; no code edit can repair it", '
              '"failure_class": "git_remote_unavailable"}',
        }),
        _agentCredentialNodeId: NodeRunDetail.fromJson(const {
          'status': 'failed',
          'start_timestamp': '2026-07-04T10:22:00Z',
          'end_timestamp': '2026-07-04T10:22:00Z',
          'failure_diagnostic': '{"node_id": "$_agentCredentialNodeId", '
              '"node_type": "agent", "declared_inputs": [], '
              '"declared_outputs": [], "granted_capabilities": '
              '["network", "credential:GH_TOKEN"], '
              '"capability_boundary_note": "these are the capabilities '
              'this node\'s execution was granted; they are a fixed '
              'boundary for this run and may not be exceeded by recovery", '
              '"configuration_finding": false, '
              '"configuration_finding_detail": null, '
              '"failure_class": "code_or_definition"}',
        }),
      };

  // REQ-PIPELINE-076 AC-003: the run-level total, matching the sum of the
  // one node run above that reports usage — offline stand-in for the
  // server's `usage_total`.
  @override
  Future<NodeUsage?> getRunUsageTotal(String runId) async => const NodeUsage(
        inputTokens: 420,
        outputTokens: 180,
        reportedCost: 0.012,
      );

  // REQ-PIPELINE-090: the Tokens tab and the inspector Interactions tab read
  // these wire-shaped fixtures offline.
  @override
  Future<RunUsageLedger> getRunUsageLedger(String runId) async =>
      DemoRunFixWorld.instance.isHelperRun(runId)
      ? demoRunFixUsageLedger(runId)
      : demoRunUsageLedger();

  @override
  Future<NodeInteractions> getNodeInteractions(
    String runId,
    String nodeId, {
    int? attempt,
  }) async => demoNodeInteractions(nodeId, runId);

  // REQ-SERVER-039 / REQ-UI-112: offline node history -- 27 executions of one
  // identity across three definition hashes (1-12 `demo-hash-a`, 13-24
  // `demo-hash-b`, 25-27 `demo-hash-c`), newest first, so the filters, the
  // detail view and the analytics comparison have enough rows to exercise
  // (a-vs-b is a delta case, any comparison with the three `-c` executions is
  // below the minimum sample). Every sixth execution failed.
  static final _demoHistoryExecutions = [
    for (var index = 27; index >= 1; index--)
      NodeExecutionSummary(
        nodeRunId: 'demo-nr-$index',
        runId: 'demo-run-$index',
        status: index % 6 == 0 ? 'failed' : 'completed',
        startedAt:
            '2026-10-${index.toString().padLeft(2, '0')}T10:00:00Z',
        durationSeconds: 2.0 + index / 10,
        attempt: index % 6 == 0 ? 2 : 1,
        definitionHash: index > 24
            ? 'demo-hash-c'
            : index > 12
            ? 'demo-hash-b'
            : 'demo-hash-a',
        servedModel: 'claude-sonnet-5',
        totalTokens: 1000 + index * 40,
      ),
  ];

  // REQ-UI-127: the `narrate` node's executions in the four seeded runs of the
  // demo pipeline, newest first, so the inspector's History tab shows run
  // numbers (#1..#4), mixed statuses and the current-run marker offline.
  static final _demoNarrateHistory = [
    NodeExecutionSummary(
      nodeRunId: 'nr-demo-narrate',
      runId: _demoRunId,
      status: 'running',
      startedAt: _demoAgo(const Duration(minutes: 11)),
      durationSeconds: 41.5,
      attempt: 1,
      definitionHash: 'demo-hash-a',
      servedModel: 'claude-sonnet-5',
      totalTokens: 600,
      nodeIdentity: demoNarrateIdentity,
    ),
    NodeExecutionSummary(
      nodeRunId: 'demo-narrate-nr-2',
      runId: _demoFailedRunId,
      status: 'failed',
      startedAt: _demoAgo(const Duration(hours: 2, minutes: 1)),
      durationSeconds: 12.0,
      attempt: 2,
      definitionHash: 'demo-hash-a',
      servedModel: 'claude-sonnet-5',
      totalTokens: 1450,
      nodeIdentity: demoNarrateIdentity,
    ),
    NodeExecutionSummary(
      nodeRunId: 'demo-narrate-nr-3',
      runId: _demoCompletedRunId,
      status: 'completed',
      startedAt: _demoAgo(const Duration(hours: 3, minutes: 1)),
      durationSeconds: 38.2,
      attempt: 1,
      definitionHash: 'demo-hash-a',
      servedModel: 'claude-sonnet-5',
      totalTokens: 1120,
      nodeIdentity: demoNarrateIdentity,
    ),
    NodeExecutionSummary(
      nodeRunId: 'demo-narrate-nr-4',
      runId: _demoCancelledRunId,
      status: 'cancelled',
      startedAt: _demoAgo(const Duration(hours: 4)),
      durationSeconds: 5.4,
      attempt: 1,
      definitionHash: 'demo-hash-a',
      servedModel: 'claude-sonnet-5',
      totalTokens: 310,
      nodeIdentity: demoNarrateIdentity,
    ),
  ];

  @override
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  }) async {
    if (identity == demoNarrateIdentity) {
      return NodeHistoryPage(
        executions: _demoNarrateHistory.take(limit ?? 500).toList(),
      );
    }
    final audited = demoAuditedExecutions(await _auditTarget(), identity);
    if (audited.isNotEmpty) return NodeHistoryPage(executions: audited);
    final status = filters['status'];
    final hash = filters['definition_hash'];
    return NodeHistoryPage(
      executions: [
        for (final execution in _demoHistoryExecutions)
          if ((status == null || execution.status == status) &&
              (hash == null || execution.definitionHash == hash))
            execution,
      ],
    );
  }

  @override
  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId) async {
    final audited = demoAuditedExecutionDetail(await _auditTarget(), nodeRunId);
    if (audited != null) return audited;
    final summary = [..._demoNarrateHistory, ..._demoHistoryExecutions]
        .firstWhere(
      (execution) => execution.nodeRunId == nodeRunId,
      orElse: () => _demoHistoryExecutions.first,
    );
    final failed = summary.status == 'failed';
    return NodeExecutionDetail(
      summary: summary,
      inputs: const {'topic': 'release notes', 'api_key': '***'},
      output: failed ? null : 'Drafted the release notes.',
      retries: (summary.attempt ?? 1) - 1,
      watchdogRecoveries: 0,
      failureReason: failed ? 'tool_error' : null,
      failureDiagnostic: failed ? 'The tool call timed out after 30s.' : null,
      turns: const [
        NodeHistoryTurn(
          turnIndex: 0,
          turnKind: 'human_prompt',
          source: 'node_prompt',
          inputTokens: 12,
          outputTokens: 310,
          cacheReadTokens: 0,
          cacheWriteTokens: 640,
        ),
        NodeHistoryTurn(
          turnIndex: 1,
          turnKind: 'tool_result',
          source: 'Read',
          inputTokens: 8,
          outputTokens: 120,
          cacheReadTokens: 652,
          cacheWriteTokens: 410,
        ),
        NodeHistoryTurn(
          turnIndex: 2,
          turnKind: 'tool_result',
          source: 'Write',
          inputTokens: 6,
          outputTokens: 540,
          cacheReadTokens: 1062,
          cacheWriteTokens: 95,
        ),
        // REQ-PIPELINE-119: a sub-agent the Write turn dispatched, as its own
        // marked rows rather than folded into that turn.
        NodeHistoryTurn(
          turnIndex: 0,
          turnKind: 'tool_round_trip',
          inputTokens: 2,
          outputTokens: 54,
          cacheReadTokens: 0,
          cacheWriteTokens: 3200,
          subAgentToolUseId: 'toolu_demo_review',
          subAgentType: 'general-purpose',
          subAgentParentTurnIndex: 2,
        ),
        NodeHistoryTurn(
          turnIndex: 1,
          turnKind: 'tool_round_trip',
          inputTokens: 2,
          outputTokens: 230,
          cacheReadTokens: 3200,
          cacheWriteTokens: 340,
          subAgentToolUseId: 'toolu_demo_review',
          subAgentType: 'general-purpose',
          subAgentParentTurnIndex: 2,
        ),
      ],
      prefixComposition: const NodePrefixComposition(
        attemptNumber: 1,
        source: 'claude_code.init',
        totalTokens: 652,
        mcpToolSchemaTokens: null,
        instructionFileTokens: 310,
        // REQ-PIPELINE-124: the per-source split of the 310 instruction-file
        // tokens; a preset whose file the workspace lacks loads nothing and costs 0.
        instructionSources: const [
          InstructionSource(
            source: 'preset:project_memory',
            level: 'pipeline',
            tokens: 250,
            files: [
              InstructionSourceFile(
                path: 'CLAUDE.md',
                tokens: 250,
                note: 'managed_block_excluded',
              ),
            ],
          ),
          InstructionSource(
            source: 'preset:rules',
            level: 'pipeline',
            tokens: 60,
            files: [
              InstructionSourceFile(path: '.claude/rules/style.md', tokens: 60),
            ],
          ),
          InstructionSource(
            source: 'preset:local_memory',
            level: 'pipeline',
            tokens: 0,
          ),
        ],
        listingTokens: 84,
        nodePromptTokens: 120,
        unattributedTokens: 138,
        derivation: {
          'total': 'measured:turn0.input+cache_write+cache_read',
          'mcp_tool_schemas': 'unknown:schemas_not_reported_by_backend',
          'instruction_files': 'estimated:chars/4',
          'listings': 'estimated:chars/4',
          'node_prompt': 'estimated:chars/4',
        },
      ),
    );
  }

  @override
  Future<NodeAnalytics> getNodeAnalytics(
    String identity, {
    Map<String, Object> filters = const {},
  }) async => demoNodeAnalytics(identity, filters);

  @override
  Future<NodeComparison> compareNodeDefinitions(
    String identity,
    String hashA,
    String hashB, {
    Map<String, Object> filters = const {},
    int? minSample,
  }) async => demoNodeComparison(identity, hashA, hashB, minSample);

  @override
  Future<NodeReplayLaunch> launchNodeReplay(
    String nodeRunId, {
    int? samples,
    String? patchPrompt,
    Map<String, String>? patchAssets,
  }) async {
    final replay = DemoNodeReplay.instance.launch(
      nodeRunId,
      samples: samples,
      patchPrompt: patchPrompt,
      patchAssets: patchAssets,
    );
    DemoLaunchedRunRegistry.instance.registerReplay(replay);
    return replay.launch;
  }

  @override
  Future<NodeReplayComparison> getReplayComparison(String comparisonId) async =>
      DemoNodeReplay.instance.comparison(comparisonId);

  @override
  Future<NodeReplayComparisonList> listReplayComparisons(
    String identity, {
    String? hashA,
    String? hashB,
  }) async =>
      DemoNodeReplay.instance.list(identity, hashA: hashA, hashB: hashB);

  @override
  Future<NodeHistoryStorage> getNodeHistoryStorage() async =>
      const NodeHistoryStorage(
        capBytes: 1073741824,
        currentBytes: 4096,
        blobBytes: 0,
      );

  @override
  Future<void> triggerRun() async {}

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChangesController.stream;

  @override
  Stream<NodeOutputChunk> get outputChunks {
    if (!_streamStarted) {
      _streamStarted = true;
      _emitDemoStream();
    }
    return _outputChunksController.stream;
  }

  // Emits a short, delayed sequence of reasoning/tool-call chunks so the agent
  // detail pane fills incrementally, mirroring the live server stream. The
  // `[thinking] ` prefix marks extended-thinking chunks, which the thread view
  // renders as a distinct reasoning segment (arch-005).
  void _emitDemoStream() {
    // The leading `headline`-stream chunk mirrors a node's declarative
    // `headline:` (emitted at node start on the same chunk channel). The
    // thread transcript must ignore it — clients that render progress (the
    // CLI's per-node lines) read it via the `stream` discriminator.
    const chunks = [
      ('headline', 'Narrating the incoming request\n'),
      (
        'stdout',
        '[thinking] Reading the request to decide how to narrate it.\n',
      ),
      ('stdout', '[thinking] Outlining the three key points to cover.\n'),
      ('stdout', '[tool] write_output — persisting the composed narration.\n'),
      // REQ-PIPELINE-095 AC-002: the served-model mismatch warning the engine
      // emits on the node's stderr channel when the tool served a model other
      // than the tier's mapped id (this node's served model is
      // `claude-sonnet-5`, so the mapping id below reads as retired).
      (
        'stderr',
        "warning: model tier 'sonnet' requested 'claude-sonnet-4-6' but the "
            "tool served 'claude-sonnet-5'; the mapping id may be retired or "
            'unavailable\n',
      ),
      ('stdout', 'Narrated the request in three streamed reasoning steps.\n'),
    ];
    for (var i = 0; i < chunks.length; i++) {
      Future<void>.delayed(Duration(milliseconds: 400 * (i + 1)), () {
        if (_outputChunksController.isClosed) return;
        final (stream, content) = chunks[i];
        // "Persist" before broadcasting, matching the server's write-then-push
        // order, so a thread (re)opened at any point replays every chunk
        // emitted so far via fetchThreadHistory.
        _persistedStreamChunks.add(
          NodeThreadOutputChunk(seq: i, content: content, stream: stream),
        );
        _outputChunksController.add(
          NodeOutputChunk(
            runId: _demoRunId,
            nodeId: _streamingNodeId,
            content: content,
            nodeRunId: _streamingNodeRunId,
            seq: i,
            stream: stream,
            // REQ-PIPELINE-030 AC-010: the real server tags every chunk frame
            // with the emitting node run's variable scope. This node belongs to
            // the triggered pipeline itself, so its scope is the bare run id —
            // the fixture mirrors the real wire shape rather than omitting the
            // field, so the monitor's boundary filter is exercised offline too.
            variableScope: _demoRunId,
          ),
        );
      });
    }
  }

  @override
  Stream<RunStatusChange> get runStateChanges => _runStateController.stream;

  // REQ-UI-083 task-10 (AC-004/AC-007): seeds a pending item for the
  // `reviewer-gate` node so the offline demo can reach the cockpit's
  // Waiting-for-you state at all -- the empty stream this replaces meant
  // that state was simply unreachable offline (a demo authoring gap this
  // requirement closes; see task-10's own rationale).
  @override
  Stream<HitlPendingItem> get hitlPending {
    if (!_hitlPendingStarted) {
      _hitlPendingStarted = true;
      _emitDemoHitlPending();
    }
    return _hitlPendingController.stream;
  }

  void _emitDemoHitlPending() {
    // REQ-PIPELINE-129: the Decision Form pipeline's monitor waits at its
    // review gate; every other pipeline keeps the seeded reviewer gate.
    if (_pipelineId == _demoDecisionFormPipelineId) {
      Future<void>.delayed(const Duration(milliseconds: 200), () {
        if (_hitlPendingController.isClosed || _decisionGateResolved) {
          return;
        }
        _hitlPendingController.add(
          HitlPendingItem(
            runId: _demoDecisionFormRunId,
            nodeId: _demoDecisionFormGateNodeId,
            nodeRunId: _demoDecisionFormGateNodeRunId,
            nodeLabel: 'Review the recipe',
            timestamp: _hitlNeededTimestamp,
            variableScope: _demoDecisionFormRunId,
            turnIndex: 0,
          ),
        );
      });
      return;
    }
    if (_pipelineId == demoSkillToPipelineId) {
      Future<void>.delayed(const Duration(milliseconds: 200), () {
        if (_hitlPendingController.isClosed || _skillGateResponse != null) {
          return;
        }
        _hitlPendingController.add(
          HitlPendingItem(
            runId: demoSkillToPipelineRunId,
            nodeId: demoSkillGateNodeId,
            nodeRunId: demoSkillGateNodeRunId,
            nodeLabel: demoSkillGateLabel,
            timestamp: _hitlNeededTimestamp,
            variableScope: demoSkillImproverScope,
            turnIndex: 0,
          ),
        );
      });
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (_hitlPendingController.isClosed || _hitlNeededResolved) {
        return;
      }
      _hitlPendingController.add(
        HitlPendingItem(
          runId: _demoRunId,
          nodeId: _hitlNeededNodeId,
          nodeRunId: _hitlNeededNodeRunId,
          nodeLabel: 'Reviewer gate',
          timestamp: _hitlNeededTimestamp,
          variableScope: _demoRunId,
          turnIndex: _hitlNeededTurnIndex,
        ),
      );
    });
  }

  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptController.stream;

  // REQ-UI-083 task-10 (AC-004): mirrors the live `hitl.get` request/stream
  // pairing -- the reply composer's open-turn prompt renders from these
  // chunks, so a demo that left this a no-op would never show the question.
  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {
    if (runId == _demoDecisionFormRunId &&
        nodeRunId == _demoDecisionFormGateNodeRunId) {
      Future<void>.delayed(const Duration(milliseconds: 150), () {
        if (_hitlPromptController.isClosed) {
          return;
        }
        _hitlPromptController.add(
          HitlPromptChunk(
            runId: _demoDecisionFormRunId,
            nodeRunId: _demoDecisionFormGateNodeRunId,
            content: _demoDecisionFormPromptText,
            isFinal: true,
            reviewContent: ReviewPromptContent.fromContentBlocks(
              _demoDecisionFormReviewBlocks,
            ),
          ),
        );
      });
      return;
    }
    if (runId == demoSkillToPipelineRunId &&
        nodeRunId == demoSkillGateNodeRunId) {
      Future<void>.delayed(const Duration(milliseconds: 150), () {
        if (_hitlPromptController.isClosed) {
          return;
        }
        _hitlPromptController.add(
          HitlPromptChunk(
            runId: demoSkillToPipelineRunId,
            nodeRunId: demoSkillGateNodeRunId,
            content: demoSkillGatePromptText,
            isFinal: true,
            reviewContent: ReviewPromptContent.fromContentBlocks(
              demoSkillGateReviewBlocks,
            ),
          ),
        );
      });
      return;
    }
    if (runId != _demoRunId || nodeRunId != _hitlNeededNodeRunId) {
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 150), () {
      if (_hitlPromptController.isClosed) {
        return;
      }
      _hitlPromptController.add(
        const HitlPromptChunk(
          runId: _demoRunId,
          nodeRunId: _hitlNeededNodeRunId,
          content: _hitlNeededPromptText,
          isFinal: true,
          choices: _hitlNeededChoices,
        ),
      );
    });
  }

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
    String runId,
    String nodeId,
  ) async {
    // The streaming demo node replays its "persisted" chunks (bug-010): a
    // thread reopened after (or during) the simulated stream seeds the full
    // transcript from history, exactly as the live server's hitl.history does.
    if (runId == _demoRunId && nodeId == _streamingNodeId) {
      return NodeThreadHistory(
        nodeRunId: _streamingNodeRunId,
        turns: const [],
        outputChunks: List.unmodifiable(_persistedStreamChunks),
      );
    }
    // REQ-PIPELINE-059: the interactive+streaming demo node replays both a
    // resolved two-turn dialogue AND the reasoning/tool-call chunks a
    // streaming-enabled binding captured for it -- read-only (terminal),
    // since the offline demo has no live hitl.pending push mechanism. This
    // is what the "Show reasoning" toggle has to show once opened.
    if (runId == _demoRunId && nodeId == _interactiveStreamingNodeId) {
      return const NodeThreadHistory(
        nodeRunId: null,
        turns: [
          NodeThreadTurn(
            turnIndex: 0,
            prompt: 'Where would you like to travel?',
            response: 'Kyoto',
          ),
          NodeThreadTurn(
            turnIndex: 1,
            prompt: 'Great choice! What dates are you thinking of?',
            response: 'Late October',
          ),
        ],
        outputChunks: [
          NodeThreadOutputChunk(
            seq: 0,
            stream: 'stdout',
            content:
                "[thinking] Reviewing the traveler's request for a destination.\n",
          ),
          NodeThreadOutputChunk(
            seq: 1,
            stream: 'stdout',
            content: '[tool] lookup_destination(Kyoto)\n',
          ),
          NodeThreadOutputChunk(
            seq: 2,
            stream: 'stdout',
            content:
                '[thinking] Destination noted; checking for a travel window.\n',
          ),
          NodeThreadOutputChunk(
            seq: 3,
            stream: 'stdout',
            content: 'Drafting a short itinerary summary from both answers.\n',
          ),
        ],
      );
    }
    // REQ-UI-134: the gate of the AI helper's own run, with its proposal.
    final runFixGate = nodeId == demoRunFixGateNodeId
        ? DemoRunFixWorld.instance.gateBlocksOf(runId)
        : null;
    if (runFixGate != null) {
      return NodeThreadHistory(
        nodeRunId: null,
        turns: [
          NodeThreadTurn(
            turnIndex: 0,
            prompt: "Review requested for the output of node 'render'",
            response: DemoRunFixWorld.instance.gateDecisionOf(runId),
            reviewContent: ReviewPromptContent.fromContentBlocks(runFixGate),
          ),
        ],
      );
    }
    // REQ-PIPELINE-129: the decision-form gate's one open review turn, with
    // the review block the live server's `hitl.history` returns for it.
    if (runId == _demoDecisionFormRunId &&
        nodeId == _demoDecisionFormGateNodeId) {
      return NodeThreadHistory(
        nodeRunId: _demoDecisionFormGateNodeRunId,
        turns: [
          NodeThreadTurn(
            turnIndex: 0,
            prompt: _demoDecisionFormPromptText,
            response: _decisionGateResponse,
            reviewContent: ReviewPromptContent.fromContentBlocks(
              _demoDecisionFormReviewBlocks,
            ),
          ),
        ],
      );
    }
    // REQ-BUG-013 AC-006 / bug-001 / bug-002: the reviewer-gate node's own
    // history mirrors what the real server's hitl.history returns -- every
    // hitl_items row for the node run (store.list_hitl_items_by_node_run,
    // server/artalized_server/store.py:604). Turns 0 and 1 are resolved;
    // turn `_hitlNeededTurnIndex` (2) is the pending question also streamed
    // by `fetchPrompt`, with a null response before `_resolveDemoHitlItem`
    // has fired and the recorded reply once it has -- so reopening the
    // thread after answering shows the reply instead of a still-pending
    // question on a node that is no longer waiting.
    if (runId == _demoRunId && nodeId == _hitlNeededNodeId) {
      return NodeThreadHistory(
        nodeRunId: _hitlNeededNodeRunId,
        turns: [
          const NodeThreadTurn(
            turnIndex: 0,
            prompt: 'Narration draft ready for the first pass. Look good?',
            response: 'Mostly — tighten the second paragraph.',
          ),
          const NodeThreadTurn(
            turnIndex: 1,
            prompt: 'Second paragraph tightened. Anything else?',
            response: 'No, that reads well now.',
          ),
          NodeThreadTurn(
            turnIndex: _hitlNeededTurnIndex,
            prompt: _hitlNeededPromptText,
            response: _hitlNeededResponse,
            choices: _hitlNeededChoices,
          ),
        ],
      );
    }
    // REQ-UI-050 AC-016: the unified thread loads its durable conversation on
    // open. The demo returns a representative resolved two-turn exchange so a
    // node opened from the thread-list drawer renders its full history
    // read-only without a live server feed. node_run_id is null because the
    // exchange is terminal — the controller only adopts it on a paused node.
    return const NodeThreadHistory(
      nodeRunId: null,
      turns: [
        NodeThreadTurn(
          turnIndex: 0,
          prompt: 'Drafted the spec. Does the scope look right?',
          response: 'Yes — proceed with the acceptance criteria.',
        ),
        NodeThreadTurn(
          turnIndex: 1,
          prompt: 'Acceptance criteria added. Ready to finalise?',
          response: 'Looks good, accept.',
        ),
      ],
    );
  }

  // REQ-UI-083 task-10 (AC-004): both the free-text reply and the Accept
  // control resolve the seeded reviewer-gate item offline, mirroring how the
  // real server resolves a pending item on either `hitl.respond.message` or
  // `hitl.respond.accept` -- without this, a reply from the inspector
  // composer would send successfully but the Waiting-for-you banner would
  // never clear.
  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {
    _resolveDemoHitlItem(runId, nodeRunId, response: response);
  }

  // bug-003: the real server's `_handle_hitl_respond_accept`
  // (server/artalized_server/api.py) joins any operator messages sent since
  // the item was created into `item.response`, or stores an empty string
  // when there were none -- it never invents an accepted-marker sentence.
  // `respondToHitlAccept` has no free-text reply of its own to relay, so it
  // mirrors that empty-string case rather than fabricating reply text the
  // real server would never show.
  @override
  Future<void> respondToHitlAccept(
    String runId,
    String nodeRunId, {
    int turnIndex = 0,
  }) async {
    _resolveDemoHitlItem(runId, nodeRunId, response: '');
  }

  @override
  Future<void> respondToHitlChoice(
    String runId,
    String nodeRunId,
    String choice, {
    int turnIndex = 0,
  }) async {
    _resolveDemoHitlItem(runId, nodeRunId, response: choice);
  }

  void _resolveDemoHitlItem(
    String runId,
    String nodeRunId, {
    required String response,
  }) {
    if (runId != _demoRunId ||
        nodeRunId != _hitlNeededNodeRunId ||
        _hitlNeededResolved) {
      return;
    }
    _hitlNeededResolved = true;
    _hitlNeededResponse = response;
    // Relay to the running-pipelines fake before the early-out below: the
    // Runs list's waiting state is independent of this service's own DAG
    // stream, so it has to clear even when nothing is watching the monitor.
    if (!_demoHitlResolvedRuns.isClosed) {
      _demoHitlResolvedRuns.add(runId);
    }
    if (_stateChangesController.isClosed) {
      return;
    }
    _stateChangesController.add(
      const DagNodeStateChange(
        runId: _demoRunId,
        nodeId: _hitlNeededNodeId,
        state: DagNodeState.completed,
        nodeRunId: _hitlNeededNodeRunId,
        variableScope: _demoRunId,
      ),
    );
  }

  @override
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) async {
    _resolveDemoDecisionGate(runId, nodeRunId, decision);
    _resolveDemoSkillGate(runId, nodeRunId, decision);
  }

  // REQ-PLATFORM-053: an approval of the improver's gate completes the rest of
  // the skill-to-pipeline run, scope by scope. A live rejection re-opens the
  // gate as a new turn, which the offline demo does not model, so the gate
  // stays open.
  void _resolveDemoSkillGate(String runId, String nodeRunId, String decision) {
    if (runId != demoSkillToPipelineRunId ||
        nodeRunId != demoSkillGateNodeRunId ||
        decision != 'approved' ||
        _skillGateResponse != null) {
      return;
    }
    _skillGateResponse = decision;
    if (_stateChangesController.isClosed) {
      return;
    }
    for (final (nodeId, scope) in demoSkillNodesAfterApproval) {
      _stateChangesController.add(
        DagNodeStateChange(
          runId: demoSkillToPipelineRunId,
          nodeId: nodeId,
          state: DagNodeState.completed,
          nodeRunId: 'nr-demo-skill-$nodeId',
          variableScope: scope,
        ),
      );
    }
  }

  // REQ-PIPELINE-129: an approval or rejection of the decision-form gate
  // resolves it offline -- the gate completes and `publish` runs, mirroring the
  // engine's flow after an approval (a rejection would re-run the producer,
  // which the offline demo does not model, so it also just clears the gate).
  void _resolveDemoDecisionGate(
    String runId,
    String nodeRunId,
    String decision,
  ) {
    if (runId != _demoDecisionFormRunId ||
        nodeRunId != _demoDecisionFormGateNodeRunId ||
        _decisionGateResolved) {
      return;
    }
    _decisionGateResolved = true;
    _decisionGateResponse = decision;
    if (_stateChangesController.isClosed) {
      return;
    }
    _stateChangesController.add(
      const DagNodeStateChange(
        runId: _demoDecisionFormRunId,
        nodeId: _demoDecisionFormGateNodeId,
        state: DagNodeState.completed,
        nodeRunId: _demoDecisionFormGateNodeRunId,
        variableScope: _demoDecisionFormRunId,
      ),
    );
    _stateChangesController.add(
      const DagNodeStateChange(
        runId: _demoDecisionFormRunId,
        nodeId: 'publish',
        state: DagNodeState.completed,
        nodeRunId: 'nr-demo-decision-publish',
        variableScope: _demoDecisionFormRunId,
      ),
    );
  }

  // REQ-UI-096 AC1/AC8: the seeded reviewer gate gates an artifact -- the
  // release narration draft -- so the one reply composer (the inspector
  // Thread tab) shows the draft with Send and Accept together offline, the
  // way a live artifact-approval pause does.
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdatesController.stream;

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {
    if (runId != _demoRunId ||
        nodeRunId != _hitlNeededNodeRunId ||
        _hitlNeededResolved) {
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 100), () {
      if (_draftUpdatesController.isClosed) {
        return;
      }
      _draftUpdatesController.add(
        const FileDraft(
          nodeRunId: _hitlNeededNodeRunId,
          path: 'docs/release-0.9-narration.md',
          mimeType: 'text/markdown',
          content: '# Release 0.9\n\n'
              'One reply surface: answer a waiting agent from the inspector, '
              'reached in one action from the Waiting-for-you banner or any '
              'Needs-you row.',
        ),
      );
    });
  }

  // REQ-UI-082 AC-008: a global thread with unread messages so the
  // offline demo's rail Threads badge and status bar unread count are
  // non-zero out of the box, the same way a live run with an
  // in-progress conversation would show them. REQ-UI-103 AC-004: the
  // messages themselves are also seeded (below), so the restyled run-notes
  // panel shows both own and other bubbles offline. Opening the notes reads
  // them for the rest of the session, as `chat.mark_read` does on a server.
  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => [
    ChatThread(
      threadKey: 'demo-global-thread',
      kind: 'global',
      label: 'Run notes',
      lastMessagePreview: 'Deploy looks stalled on the build step.',
      lastActivityAt: _demoAgo(const Duration(minutes: 5)),
      unreadCount: _demoReadRunNotes.contains(runId) ? 0 : 2,
    ),
    // REQ-UI-096 AC1/AC8: the seeded reviewer gate's own thread, so the
    // All threads pane shows a waiting node's
    // conversation read-only, with an Answer in inspector link, offline.
    // REQ-BUG-026 AC-005: unread, so the Threads destination leads to an
    // unread node conversation as well as to run notes.
    if (runId == _demoRunId)
      ChatThread(
        threadKey: 'node:$_hitlNeededNodeId',
        kind: 'node',
        nodeId: _hitlNeededNodeId,
        nodeRunId: _hitlNeededNodeRunId,
        label: 'Reviewer gate',
        lastMessagePreview: 'Narration draft ready for the first pass.',
        lastActivityAt: _demoAgo(const Duration(minutes: 6)),
        unreadCount: 1,
      ),
  ];

  @override
  Future<List<ChatMessage>> getGlobalThread(
    String runId, {
    int cursor = 0,
  }) async => _demoGlobalThreadMessages(runId)
      .where((message) => message.id > cursor)
      .toList();

  @override
  Future<({int id, String createdAt})> postChatMessage(
    String runId,
    String body,
  ) async => (id: 0, createdAt: '');

  @override
  Future<void> markChatRead(
    String runId,
    String threadKey,
    int lastSeenMessageId,
  ) async {
    if (threadKey == 'global') _demoReadRunNotes.add(runId);
  }

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => const Stream.empty();

  @override
  Future<void> subscribeRun(String runId) async {
    if (runId == demoNestedRunId) {
      _emitNestedDemoStream();
    }
  }

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  void dispose() {
    _nestedStreamTimer?.cancel();
    _outputChunksController.close();
    _hitlPendingController.close();
    _hitlPromptController.close();
    _stateChangesController.close();
    _draftUpdatesController.close();
  }
  // REQ-UI-093 AC-002: extracted so `DemoRunningPipelinesApiService.getDag`
  // (the compact run card's node-progress source) returns the exact same
  // snapshot the demo monitor itself renders, rather than a second, driftable
  // literal.
  static const _demoMonitorDagSnapshot = DagSnapshot(
      runId: _demoRunId,
      nodes: [
        DagNode(
          id: _streamingNodeId,
          label: 'Streaming narration',
          kind: DagNodeKind.agent,
          state: DagNodeState.running,
          resource: 'narrator',
          elapsedSeconds: 3.1,
          // REQ-UI-036: config drives the detail panel's Configuration and
          // Source sub-sections in the offline demo.
          config: NodeConfig(
            model: 'sonnet',
            contract: '.artalized/contracts/narrator.md',
            inputs: {'request': '\${pipeline.request}'},
          ),
          // REQ-PIPELINE-076: a still-running node with usage already
          // ticking up — demonstrates the live-accumulation surface (AC-004)
          // offline, before the node has finished.
          // REQ-PIPELINE-089: also resumed a predecessor idle past the 5m
          // cache TTL, so the inspector's cache-lapse line renders offline.
          usage: NodeUsage(
            inputTokens: 420,
            outputTokens: 180,
            cacheLapse: CacheLapse(
              predecessor: 'base',
              elapsedSeconds: 420,
              effectiveTtlSeconds: 300,
            ),
          ),
          servedModel: 'claude-sonnet-5',
          // REQ-PIPELINE-082 AC-004: mirrors the node-run-detail fixture's
          // three ledger rows above, so the "x3" badge renders on the DAG
          // card itself, not only in the detail panel.
          invocationCount: 3,
        ),
        // REQ-PIPELINE-059: interactive + streaming agent node, terminal so
        // the offline demo can render it read-only via fetchThreadHistory.
        // REQ-PIPELINE-076: deliberately carries NO usage/served model
        // (both left at their defaults) even though it is completed —
        // demonstrates the absent-vs-zero distinction (AC-005) offline: a
        // terminal node with nothing reported renders "not reported", never
        // "0 tokens".
        DagNode(
          id: _interactiveStreamingNodeId,
          label: 'Travel concierge dialogue',
          kind: DagNodeKind.agent,
          interactive: true,
          state: DagNodeState.completed,
          resource: 'concierge',
          elapsedSeconds: 12.4,
          config: NodeConfig(
            contract: '.artalized/contracts/concierge.md',
            inputs: {'text': '\${nodes.begin.output}'},
          ),
        ),
        DagNode(
          id: _gatedNodeId,
          label: 'Optional publish',
          kind: DagNodeKind.script,
          state: DagNodeState.skipped,
          resource: 'echo',
        ),
        DagNode(
          id: _prunedNodeId,
          label: 'Announce',
          kind: DagNodeKind.script,
          state: DagNodeState.skipped,
          resource: 'echo',
        ),
        DagNode(
          id: _configGatedNodeId,
          label: 'Preview publish',
          kind: DagNodeKind.script,
          state: DagNodeState.skipped,
          resource: 'scripts/publish_preview.py',
        ),
        DagNode(
          id: _configPrunedNodeId,
          label: 'Announce preview',
          kind: DagNodeKind.script,
          state: DagNodeState.skipped,
          resource: 'echo',
        ),
        // REQ-SERVER-028: the failed node the demo incidents attribute to.
        DagNode(
          id: _failedNodeId,
          label: 'Deploy',
          kind: DagNodeKind.script,
          state: DagNodeState.failed,
          resource: 'scripts/deploy.py',
          // REQ-UI-118: the script file the Open script action opens in the
          // offline demo's run monitor.
          config: NodeConfig(script: 'scripts/deploy.py'),
          elapsedSeconds: 0.4,
          failureReason: 'Deploy failed: exited non-zero',
          // REQ-PIPELINE-076: a script node reports no LLM usage at all —
          // no served model either — the other half of the absent-vs-zero
          // demonstration (a non-agent tool that never reports usage,
          // distinct from the concierge node above, which is an agent that
          // simply reported nothing this run).
        ),
        // REQ-PIPELINE-113: an environmental failure the Agent Watchdog
        // does not repair.
        DagNode(
          id: _environmentalFailedNodeId,
          label: 'Push release',
          kind: DagNodeKind.script,
          state: DagNodeState.failed,
          resource: 'scripts/push_release_denied.py',
          elapsedSeconds: 0.2,
          failureReason: 'git push failed: fatal: Authentication failed',
        ),
        // REQ-UI-115: recovery skipped, run budget cap reached first.
        DagNode(
          id: _budgetCappedNodeId,
          label: 'Publish docs',
          kind: DagNodeKind.script,
          state: DagNodeState.failed,
          resource: 'scripts/publish_docs.py',
          elapsedSeconds: 0.3,
          failureReason: 'Publish docs failed: exited non-zero',
        ),
        // An agent node that declared a GH_TOKEN credential request; its
        // Failure Detail shows the credential the run conveyed to it.
        DagNode(
          id: _agentCredentialNodeId,
          label: 'Open pull request',
          kind: DagNodeKind.agent,
          state: DagNodeState.failed,
          resource: 'open-pull-request',
          elapsedSeconds: 0.3,
          failureReason: 'gh pr create failed: HTTP 401: Bad credentials',
        ),
        // REQ-UI-081: a HITL gate genuinely awaiting a human -- the badge
        // this fixture proves is no longer dropped.
        DagNode(
          id: _hitlNeededNodeId,
          label: 'Reviewer gate',
          kind: DagNodeKind.hitl,
          interactive: true,
          state: DagNodeState.hitlNeeded,
          resource: 'reviewer',
        ),
        // REQ-UI-081: a deliberately-stopped node -- distinct in meaning
        // from `skipped` (an un-taken branch, REQ-UI-058 bug-009) per
        // StatusPalette's own doc comment.
        DagNode(
          id: _cancelledNodeId,
          label: 'Regional rollout',
          kind: DagNodeKind.script,
          state: DagNodeState.cancelled,
          resource: 'scripts/rollout.py',
        ),
        // REQ-UI-081: a user-initiated pause holding for outside input --
        // reuses waitingForHuman's hue (same "holding for input" meaning,
        // different trigger) per StatusPalette's own doc comment.
        DagNode(
          id: _pausedNodeId,
          label: 'Budget approval',
          kind: DagNodeKind.script,
          interactive: true,
          state: DagNodeState.paused,
          resource: 'scripts/request_budget.py',
        ),
      ],
      edges: [
        DagEdge(source: _streamingNodeId, target: _gatedNodeId),
        DagEdge(source: _gatedNodeId, target: _prunedNodeId),
        DagEdge(source: _streamingNodeId, target: _configGatedNodeId),
        DagEdge(source: _configGatedNodeId, target: _configPrunedNodeId),
        DagEdge(source: _streamingNodeId, target: _failedNodeId),
        DagEdge(source: _streamingNodeId, target: _environmentalFailedNodeId),
        DagEdge(source: _streamingNodeId, target: _budgetCappedNodeId),
        DagEdge(source: _streamingNodeId, target: _agentCredentialNodeId),
        DagEdge(source: _streamingNodeId, target: _interactiveStreamingNodeId),
        DagEdge(source: _streamingNodeId, target: _hitlNeededNodeId),
        DagEdge(source: _streamingNodeId, target: _cancelledNodeId),
        DagEdge(source: _streamingNodeId, target: _pausedNodeId),
      ],
    );

}

// REQ-UI-092 AC-004: the offline demo's fake `TestRunnerApiService` --
// serves a fixed set of test cases for `_demoPipeline` (id `demo-pipeline`)
// so the editor's Test cases tab and the sidebar's Test cases entry both
// have real content to show without a live server. Only `demo-pipeline`
// carries cases; every other demo pipeline returns an empty list, matching
// how a real workspace need not co-locate test cases with every pipeline.
class DemoTestRunnerApiService implements TestRunnerApiService {
  static const _demoTestCases = <String, TestCase>{
    'happy_path.yaml': TestCase(
      name: 'Happy path',
      description: 'Triggers the demo pipeline and checks the build output.',
      agent: 'mock',
      steps: [
        TriggerStep(),
        WaitStateStep(node: 'build', state: 'completed', timeoutSeconds: 30),
        AssertOutputStep(node: 'build', contains: ['demo']),
      ],
    ),
    'review_gate.yaml': TestCase(
      name: 'Review gate',
      description: 'Verifies the review node reaches a not_started state '
          'before the build completes.',
      agent: 'mock',
      steps: [
        TriggerStep(),
        AssertStateStep(node: 'review', state: 'not_started'),
      ],
    ),
  };

  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async {
    if (pipelineId != 'demo-pipeline') return const [];
    return _demoTestCases.entries
        .map((e) => TestCaseSummary(
              filename: e.key,
              name: e.value.name,
              description: e.value.description,
            ))
        .toList();
  }

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) async {
    final testCase = _demoTestCases[caseName];
    if (testCase == null) {
      throw TestRunnerApiException('No test case named $caseName');
    }
    return testCase;
  }
}

// The pack-qualified, cross-pack nested-reference reference example. Listed
// alongside the git-ops entry above because the two demonstrate the same point
// from opposite ends: that one names a second pack's pipeline as a launch
// target, this one names it as a `pipeline:` node's target from inside a
// reference-pack pipeline (`noop:test`). Both packs are installed by
// `demo/setup.sh`, so the offline list mirrors the live demo workspace.
const _demoNestedCrossPackPipeline = Pipeline(
  id: 'demo-example-pipeline-nested-cross-pack',
  pipelineConfig: 'reference:pipelines/example-pipeline-nested-cross-pack.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// The shared-session reference example: a chain of agent nodes resuming one
// another's AI-tool session (`context: shared`) instead of each starting
// fresh, alongside its sibling `example-shared-session.context.md` run-level
// overview -- the first pipeline in either pack to declare `context: shared`.
const _demoSharedSessionPipeline = Pipeline(
  id: 'demo-example-shared-session',
  pipelineConfig: 'reference:pipelines/example-shared-session.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-EXTENSION-030 AC-003 — the `acme` pack's own demo surface,
// an example of a generated pack: a serial chain with a config-gated step, an
// agent-bearing chain, a fan-out/merge pipeline, and a single-agent pipeline.
const _demoBootstrapPipeline = Pipeline(
  id: 'demo-acme-git-bootstrap',
  pipelineConfig: 'acme:pipelines/acme-git-bootstrap.yaml',
  status: 'registered',
  pack: 'artalized/acme',
);

const _demoFeedbackPipeline = Pipeline(
  id: 'demo-acme-feedback',
  pipelineConfig: 'acme:pipelines/acme-feedback.yaml',
  status: 'registered',
  pack: 'artalized/acme',
);

const _demoRequirementsBrainstormPipeline = Pipeline(
  id: 'demo-acme-requirements-brainstorm',
  pipelineConfig: 'acme:pipelines/acme-requirements-brainstorm.yaml',
  status: 'registered',
  pack: 'artalized/acme',
);

const _demoIntegrationPipeline = Pipeline(
  id: 'demo-acme-integration',
  pipelineConfig: 'acme:pipelines/acme-integration.yaml',
  status: 'registered',
  pack: 'artalized/acme',
);

// REQ-EXTENSION-083, REQ-EXTENSION-137 -- the `acme-ops` example pack: pipelines
// written by hand in a repository of their own, which call the generated `acme`
// pack by address (`acme:<pipeline>`). The lifecycle stands for the pack here,
// under its own pack badge.
const _demoLifecyclePipeline = Pipeline(
  id: demoLifecyclePipelineId,
  pipelineConfig: 'acme-ops:pipelines/lifecycle.yaml',
  status: 'registered',
  pack: 'artalized/acme-ops',
);

// REQ-EXTENSION-088 -- the scheduled drain of one requirement category, from the
// same referenced acme-ops pack. It declares an hourly `schedule:` in its own
// YAML and the server registers it with the pipeline, so nothing here arms it.
const _demoAutomatonDrainPipeline = Pipeline(
  id: 'demo-automaton-drain',
  pipelineConfig: 'acme-ops:pipelines/automaton-drain.yaml',
  status: 'registered',
  pack: 'artalized/acme-ops',
);

// REQ-EXTENSION-088 -- the reference pack's single-construct isolation of a
// pipeline-level `schedule:` declared in the pipeline's own YAML.
const _demoSchedulePipeline = Pipeline(
  id: 'demo-example-schedule',
  pipelineConfig: 'reference:pipelines/example-schedule.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-EXTENSION-026 — the bounded-retry reference example, served from the
// reference pack alongside the other single-construct examples above. A
// node-level `retry:` block re-enters an upstream region a bounded number of
// times while the declaring node's own typed output stays truthy.
const _demoBoundedRetryPipeline = Pipeline(
  id: 'demo-example-bounded-retry',
  pipelineConfig: 'reference:pipelines/example-bounded-retry.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-PIPELINE-112 -- the delivery-verdict reference example: a deciding
// node declares `delivery_verdict:`, and a run whose verdict fails ends
// `incomplete` rather than `completed`. The seeded `_demoIncompleteRun` of the
// demo pipeline shows that terminal state in the run monitor.
const _demoDeliveryVerdictPipeline = Pipeline(
  id: 'demo-example-delivery-verdict',
  pipelineConfig: 'reference:pipelines/example-delivery-verdict.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-EXTENSION-026 — the deterministic-edge-condition reference example:
// the `input:` map entry's object form `{from, when}` gates a single
// consumer's edge on an upstream node's own typed output at edge-traversal
// time, distinct from `example-when.yaml`'s startup-time, config-scoped
// node-level gate.
const _demoConditionalEdgePipeline = Pipeline(
  id: 'demo-example-conditional-edge',
  pipelineConfig: 'reference:pipelines/example-conditional-edge.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// REQ-EXTENSION-036 -- the output-contract-enforcement reference example: an
// agent contract whose list output constrains every element (`items` +
// `pattern`), on a node carrying `retry_budget:` -- the per-node ceiling on
// output-schema re-prompts, distinct from the `retry:` block above.
const _demoOutputRetryBudgetPipeline = Pipeline(
  id: 'demo-example-output-retry-budget',
  pipelineConfig: 'reference:pipelines/example-output-retry-budget.yaml',
  status: 'registered',
  pack: 'artalized/reference',
);

// Pack-qualified cross-pack nested reference (mirrors
// packs/reference/pipelines/example-pipeline-nested-cross-pack.yaml):
// the `pipeline:` node's target is another pack's pipeline, addressed
// `<pack>:<id>` rather than searched for by bare name.
const _demoNestedCrossPackYaml = '''
pipeline:
  id: example-pipeline-nested-cross-pack
  pack: artalized/reference
  user_invocable: true

  nodes:
    begin:
      uuid: 40065c12-18f2-4b1c-9030-2e1d6026b6ec
      type: start
      run_lane: main

    sub:
      uuid: fe3556d2-23ff-4e58-8ab9-49db8cf33c12
      type: pipeline
      pipeline: noop:test
      input:
        upstream_output: "\${nodes.begin.output}"
''';

// REQ-EXTENSION-026: the bounded-retry reference example's YAML, so the
// offline editor serves the `retry:` construct rather than falling back to the
// development pipeline. Mirrors
// `packs/reference/pipelines/example-bounded-retry.yaml`.
const _demoBoundedRetryYaml = '''
pipeline:
  id: example-bounded-retry
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 9a2c9c6f-2d3a-4c9f-8a2b-9d6f1e7a5c31
      type: start
      run_lane: main

    attempt:
      uuid: 3f4d8b2e-6c1a-4f9d-9e2b-7a3c5d8f1b64
      type: script
      script: echo "[example-bounded-retry] attempt"
      outputs:
        output: "stdout"
      input:
        upstream_output: "\${nodes.begin.output}"

    decide:
      uuid: c1e7a9d4-5f2b-4a8c-8d3e-2b6f9c4a7e15
      type: script
      script: reference:scripts/bounded_retry_decide.py
      input:
        upstream_output: "\${nodes.attempt.output}"
      outputs:
        verdict: "stdout"
      retry:
        max_attempts: 2
        from: attempt
        when: nodes.decide.verdict == 'retry'

    downstream:
      uuid: 6d8e1a3c-9b4f-4d7e-8a1c-3f5b9d2e6a48
      type: script
      script: echo "[example-bounded-retry] downstream"
      input:
        upstream_output: "\${nodes.decide.verdict}"
''';

// REQ-PIPELINE-112: the delivery-verdict reference example's YAML, so the
// offline editor serves the `delivery_verdict:` construct. Mirrors
// `packs/reference/pipelines/example-delivery-verdict.yaml`.
const _demoDeliveryVerdictYaml = '''
pipeline:
  id: example-delivery-verdict
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 6b1f4c2e-8d3a-4e5b-9a7c-1d2e3f4a5b61
      type: start
      run_lane: main

    gate:
      uuid: 0c9d8e7f-6a5b-4c3d-8e2f-1a0b9c8d7e62
      type: script
      label: Definition-of-done gate
      command: "printf 'verdict=fail\\\\nreason=open-feedback: 2 open findings remain\\\\n'"
      input:
        upstream_output: "\${nodes.begin.output}"
      outputs:
        verdict:
          type: enum
          values: [pass, fail]
        reason:
          type: string
          required: false
      delivery_verdict:
        output: verdict
        reason: reason

    report:
      uuid: 4e3d2c1b-0a9f-4b8e-9d7c-6a5b4c3d2e63
      type: script
      label: Report
      result: true
      script: echo "[example-delivery-verdict] report"
      input:
        upstream_output: "\${nodes.gate.verdict}"
''';

// REQ-EXTENSION-036: the output-contract-enforcement reference example's
// YAML -- an agent node carrying `retry_budget:`, bound to a contract whose
// list output constrains every element. Mirrors
// `packs/reference/pipelines/example-output-retry-budget.yaml`.
const _demoOutputRetryBudgetYaml = '''
pipeline:
  id: example-output-retry-budget
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 5c1f3a78-2b94-4d6e-8f07-1a3c9e5d7b62
      type: start
      run_lane: main

    select:
      uuid: e4a7b219-8d35-4c60-9f1a-6b2d8c40e7f3
      type: agent
      contract: example-select-identifiers
      retry_budget: 1
      input:
        text: "\${nodes.begin.output}"

    consume:
      uuid: 71d6c082-4f9a-4e23-b58c-0d3a6f19e2b4
      type: script
      script: echo "[example-output-retry-budget] consumed the validated identifiers"
      input:
        identifiers: "\${nodes.select.IDENTIFIERS}"
''';

// REQ-EXTENSION-026: the deterministic-edge-condition reference example's
// YAML -- the `input:` map entry's object form `{from, when}`. Mirrors
// `packs/reference/pipelines/example-conditional-edge.yaml`.
const _demoConditionalEdgeYaml = '''
pipeline:
  id: example-conditional-edge
  pack: artalized/reference
  user_invocable: true

  nodes:
    begin:
      uuid: 1b4e6a9c-8d2f-4a3b-9c7e-5f1a2d8b6e30
      type: start
      run_lane: main

    audit:
      uuid: 3a7d1c9e-5b2f-4c8d-9e1b-6a3c7d1f9e42
      type: script
      script: echo "[example-conditional-edge] audit"
      input:
        upstream_output: "\${nodes.begin.output}"

    assess:
      uuid: 4e9a2c7d-1f6b-4d8e-8a3c-6b5f9d2a7c14
      type: script
      script: echo approve
      input:
        upstream_output: "\${nodes.begin.output}"
      outputs:
        verdict: "stdout"
      retry:
        max_attempts: 0
        from: begin
        when: nodes.assess.verdict == 'escalate'

    approved:
      uuid: 7c3f8b1e-2a9d-4c6f-9b1e-8a4c7d2f6b95
      type: script
      script: echo "[example-conditional-edge] approved"
      outputs:
        output: "stdout"
      input:
        upstream_output:
          from: "\${nodes.assess.verdict}"
          when: "nodes.assess.verdict == 'approve'"

    after_approved:
      uuid: 5a1c9e3b-6d4f-4a8c-9e1b-3d7f5c9a2e64
      type: script
      script: echo "[example-conditional-edge] after_approved"
      input:
        upstream_output: "\${nodes.approved.output}"

    escalate:
      uuid: 2f8d6c4a-9b1e-4f7c-8d2a-1e6b9c4f7d38
      type: script
      script: echo "[example-conditional-edge] escalate"
      outputs:
        output: "stdout"
      input:
        upstream_output:
          from: "\${nodes.assess.verdict}"
          when: "nodes.assess.verdict == 'escalate'"

    after_escalate:
      uuid: 9d3b7f1c-4e8a-4d6b-8c3f-7a1e9d4b6f52
      type: script
      script: echo "[example-conditional-edge] after_escalate"
      input:
        upstream_output: "\${nodes.escalate.output}"
''';

// REQ-PIPELINE-126: flat-orchestration (REQ-PIPELINE-126): an empty fan-out, a routed script with typed outputs, a gate with a non-interactive outcome and a node that ends the run.
const _demoFlatOrchestrationPipeline = Pipeline(
  id: 'demo-flat-orchestration',
  pipelineConfig: '.artalized/pipelines/flat-orchestration.yaml',
  status: 'registered',
  pack: 'artalized/demo',
);

// REQ-PIPELINE-126: YAML of `demo/pipelines/flat-orchestration.yaml`, so the offline editor serves the construct.
const _demoFlatOrchestrationYaml = '''
pipeline:
  id: flat-orchestration
  pack: artalized/demo
  user_invocable: true

  nodes:
    main:
      uuid: cfdac72c-a443-40a5-af4c-3d37153dfd6a
      type: start
      run_lane: main

    list_items:
      uuid: be21f3af-2c14-4fb1-8fbd-c08fb2d588ce
      type: script
      script: "true"
      input:
        upstream_output: "\${nodes.main.output}"

    regions:
      uuid: 9da9c702-65fa-449d-b072-51d2824e483e
      type: fan-out
      dynamic: true
      policy: fail_fast
      input:
        upstream_output: "\${nodes.list_items.output}"

    sync:
      uuid: 220ceff7-3a56-4791-8a0d-e24e0076e05b
      type: merge
      input:
        upstream_output: "\${nodes.regions.output}"

    verify:
      uuid: 71dec670-c169-4e35-bff4-1f344f47d877
      type: script
      script: demo/scripts/flat_orchestration_verify.py
      input:
        upstream_output: "\${nodes.sync.output}"
      outputs:
        mode: return_code
        map:
          "0": passed
          "3": needs_work
        count:
          type: number
        summary:
          type: string

    on_passed:
      uuid: c75cd665-bf56-4ea6-bc6b-b0c942fb90fe
      type: script
      script: echo "[flat-orchestration] passed"
      input:
        route: "\${nodes.verify.passed}"

    on_needs_work:
      uuid: 5972c23d-be8f-4f7b-a584-23c4ff527f44
      type: script
      script: echo "[flat-orchestration] needs work -- \$ARTALIZED_INPUT_count item(s) -- \$ARTALIZED_INPUT_summary"
      outputs:
        report: stdout
      input:
        route: "\${nodes.verify.needs_work}"
        count: "\${nodes.verify.count}"
        summary: "\${nodes.verify.summary}"

    confirm:
      uuid: f645084f-21c5-4635-a22f-38b80c951e8b
      type: script
      interactive: true
      label: Proceed?
      script: |
        printf '{"prompt": "Proceed?", "type": "choice", "choices": ["yes", "no"]}' > "\$ARTALIZED_DIALOG_DIR/request.json"
        until [ -f "\$ARTALIZED_DIALOG_DIR/response.json" ]; do sleep 0.1; done
        answer="\$(python3 -c "import json,os; f=os.environ['ARTALIZED_DIALOG_DIR']+'/response.json'; d=json.load(open(f)); os.unlink(f); print(d['response'])")"
        printf '{"decision": "%s"}' "\$answer" > "\$ARTALIZED_OUTPUT_FILE"
      input:
        report: "\${nodes.on_needs_work.report}"
      outputs:
        decision:
          type: string
      non_interactive:
        outputs:
          decision: auto
      # REQ-PIPELINE-127: a conditional ending -- the gate ends the run only when its own
      # typed output says "no"; any other answer (and the non-interactive `auto`) routes on.
      ends_run:
        status: halted
        message: "flat orchestration stopped: Proceed? was answered no"
        when:
          output: decision
          equals: "no"

    finish:
      uuid: a3bfac96-4c28-4b72-bb53-a81bfc0c0fe9
      type: script
      script: echo "[flat-orchestration] finish"
      result: true
      input:
        decision: "\${nodes.confirm.decision}"
      ends_run:
        status: completed
        message: "flat orchestration finished with decision \${nodes.confirm.decision}"
''';

// REQ-PIPELINE-126: an empty dynamic fan-out runs zero branches.
const _demoFanOutEmptyPipeline = Pipeline(
  id: 'demo-example-fan-out-empty',
  pipelineConfig: 'reference:pipelines/example-fan-out-empty.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-126: YAML of `packs/reference/pipelines/example-fan-out-empty.yaml`, so the offline editor serves the construct.
const _demoFanOutEmptyYaml = '''
pipeline:
  id: example-fan-out-empty
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 5593e2dd-fa6c-43e0-8f9f-76432a617f7b
      type: start
      run_lane: main

    producer:
      uuid: d7c0805b-e3f2-43cb-8602-c8a11a7d5148
      type: script
      script: "true"
      input:
        upstream_output: "\${nodes.begin.output}"

    regions:
      uuid: 77631542-14d7-4b67-8c7d-77b3f2d9279d
      type: fan-out
      dynamic: true
      policy: fail_fast
      input:
        upstream_output: "\${nodes.producer.output}"

    sync:
      uuid: 2769e2b5-71d2-4ce7-85b9-9e9a475b7809
      type: merge
      input:
        upstream_output: "\${nodes.regions.output}"

    report:
      uuid: ebb4e97e-7a3f-4708-9c14-e8fa048899b0
      type: script
      label: Report
      result: true
      script: echo "[example-fan-out-empty] report -- ran after a fan-out of zero branches"
      input:
        upstream_output: "\${nodes.sync.output}"
''';

// REQ-PIPELINE-126: a script routes on its exit code and returns typed outputs.
const _demoScriptRoutingTypedPipeline = Pipeline(
  id: 'demo-example-script-routing-typed',
  pipelineConfig: 'reference:pipelines/example-script-routing-typed.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-126: YAML of `packs/reference/pipelines/example-script-routing-typed.yaml`, so the offline editor serves the construct.
const _demoScriptRoutingTypedYaml = '''
pipeline:
  id: example-script-routing-typed
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 4fb4c540-7520-4ba8-9f95-c837dad1d82c
      type: start
      run_lane: main

    verify:
      uuid: a074d696-72a7-4090-b198-33f5d4ea61d4
      type: script
      label: Verify
      script: |
        printf '{"count": 2, "summary": "two checks need work"}' > "\$ARTALIZED_OUTPUT_FILE"
        exit 3
      input:
        upstream_output: "\${nodes.begin.output}"
      outputs:
        mode: return_code
        map:
          "0": passed
          "3": needs_work
        count:
          type: number
        summary:
          type: string

    on_passed:
      uuid: 59656cac-d33a-48b0-8884-c72b3ec1d07b
      type: script
      label: On passed
      script: echo "[example-script-routing-typed] passed"
      input:
        route: "\${nodes.verify.passed}"

    on_needs_work:
      uuid: dc73cb38-eaad-43c2-b581-082b1d1420bf
      type: script
      label: On needs work
      result: true
      script: echo "[example-script-routing-typed] needs work -- \$ARTALIZED_INPUT_count -- \$ARTALIZED_INPUT_summary"
      input:
        route: "\${nodes.verify.needs_work}"
        count: "\${nodes.verify.count}"
        summary: "\${nodes.verify.summary}"
''';

// REQ-PIPELINE-126: a gate takes its declared non_interactive outcome in a non-interactive run.
const _demoNonInteractiveGatePipeline = Pipeline(
  id: 'demo-example-non-interactive-gate',
  pipelineConfig: 'reference:pipelines/example-non-interactive-gate.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-126: YAML of `packs/reference/pipelines/example-non-interactive-gate.yaml`, so the offline editor serves the construct.
const _demoNonInteractiveGateYaml = '''
pipeline:
  id: example-non-interactive-gate
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: fed56190-5d34-4803-ba32-72d82dadb274
      type: start
      run_lane: main

    gate:
      uuid: 59e88cba-e567-4afc-9166-8843cdbf209b
      type: script
      interactive: true
      label: Proceed?
      script: |
        printf '{"prompt": "Proceed?", "type": "choice", "choices": ["yes", "no"]}' > "\$ARTALIZED_DIALOG_DIR/request.json"
        until [ -f "\$ARTALIZED_DIALOG_DIR/response.json" ]; do sleep 0.1; done
        answer="\$(python3 -c "import json,os; f=os.environ['ARTALIZED_DIALOG_DIR']+'/response.json'; d=json.load(open(f)); os.unlink(f); print(d['response'])")"
        printf '{"decision": "%s"}' "\$answer" > "\$ARTALIZED_OUTPUT_FILE"
      input:
        upstream_output: "\${nodes.begin.output}"
      outputs:
        decision:
          type: string
      non_interactive:
        outputs:
          decision: auto

    report:
      uuid: 36b7fd69-22c7-4778-ac49-3b2000fce62b
      type: script
      label: Report
      result: true
      script: echo "[example-non-interactive-gate] decision=\$ARTALIZED_INPUT_decision"
      input:
        decision: "\${nodes.gate.decision}"
''';

// REQ-PIPELINE-126: a node ends the run with a status and a message.
const _demoEndsRunPipeline = Pipeline(
  id: 'demo-example-ends-run',
  pipelineConfig: 'reference:pipelines/example-ends-run.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-126: YAML of `packs/reference/pipelines/example-ends-run.yaml`, so the offline editor serves the construct.
const _demoEndsRunYaml = '''
pipeline:
  id: example-ends-run
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 38cdab07-96d2-407e-899d-df622836ed0f
      type: start
      run_lane: main

    check:
      uuid: 97dd4d1d-36cf-4e25-833b-a821447d605b
      type: script
      label: Check
      command: "printf 'reason=nothing to deliver\\n'"
      input:
        upstream_output: "\${nodes.begin.output}"
      outputs:
        reason:
          type: string

    stop:
      uuid: 3787492a-4b59-46e3-9032-ae9d889c0935
      type: script
      label: Stop the run
      script: echo "[example-ends-run] stop"
      input:
        reason: "\${nodes.check.reason}"
      outputs:
        done: stdout
      ends_run:
        status: halted
        message: "stopped: \${nodes.check.reason}"

    never:
      uuid: 9eed2452-1298-4b61-92fa-5c441b3ddb14
      type: script
      label: Never runs
      result: true
      script: echo "[example-ends-run] never -- the run ended at stop"
      input:
        done: "\${nodes.stop.done}"
''';

// REQ-PIPELINE-135: a `pipeline` node captures the declared ending of its callee and the caller continues.
const _demoCaptureEndingPipeline = Pipeline(
  id: 'demo-example-pipeline-capture-ending',
  pipelineConfig: 'reference:pipelines/example-pipeline-capture-ending.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-135: YAML of `packs/reference/pipelines/example-pipeline-capture-ending.yaml`, so the offline editor serves the construct.
const _demoCaptureEndingYaml = '''
pipeline:
  id: example-pipeline-capture-ending
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 4cf4eed3-2405-4b2a-b99c-514f27d9e882
      type: start
      run_lane: main

    call:
      uuid: 5e3bdc75-7960-49af-bd3b-69ee830533da
      type: pipeline
      pipeline: reference:example-pipeline-capture-ending-callee
      capture_ending:
        - halted
      input:
        upstream_output: "\${nodes.begin.output}"

    report:
      uuid: 8c8604df-12fb-4f9c-9453-c2addce06950
      type: script
      label: Report the captured ending
      result: true
      script: 'echo "[example-pipeline-capture-ending] ended=\$(cat)"'
      input:
        ended: "\${nodes.call.ended}"
        end_status: "\${nodes.call.end_status}"
        end_message: "\${nodes.call.end_message}"
        verdict: "\${nodes.call.verdict}"
''';

// REQ-PIPELINE-127: a routing node ends the run only on one of its own outcomes.
const _demoEndsRunWhenPipeline = Pipeline(
  id: 'demo-example-ends-run-when',
  pipelineConfig: 'reference:pipelines/example-ends-run-when.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-127: YAML of `packs/reference/pipelines/example-ends-run-when.yaml`, so the offline editor serves the construct.
const _demoEndsRunWhenYaml = '''
pipeline:
  id: example-ends-run-when
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: 3816dd23-9932-4073-8418-13dbf4b509bc
      type: start
      run_lane: main

    wait:
      uuid: e2dd9486-fbad-4e85-8dfc-017b5def9b29
      type: script
      label: Wait for the merge
      script: |
        printf '{"reason": "not landed yet"}' > "\$ARTALIZED_OUTPUT_FILE"
        exit 3
      input:
        upstream_output: "\${nodes.begin.output}"
      outputs:
        mode: return_code
        map:
          "0": merged
          "3": parked
        reason:
          type: string
      ends_run:
        status: completed
        message: "parked: \${nodes.wait.reason}; teardown did not run"
        when:
          channel: parked

    teardown:
      uuid: 4dd063fc-244d-460f-9e59-d0b142390edc
      type: script
      label: Teardown
      result: true
      script: echo "[example-ends-run-when] teardown"
      input:
        route: "\${nodes.wait.merged}"

    report:
      uuid: dd9b1961-abf2-4589-8f97-4a9cf865cb5c
      type: script
      label: Report
      script: echo "[example-ends-run-when] report -- the run ended at wait"
      input:
        route: "\${nodes.wait.parked}"
''';

// REQ-PIPELINE-125: a script node's `reference:` document reaches the watchdog's repair on a failure.
const _demoScriptReferencePipeline = Pipeline(
  id: 'demo-example-script-reference',
  pipelineConfig: 'reference:pipelines/example-script-reference.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-125: YAML of `packs/reference/pipelines/example-script-reference.yaml`, so the offline editor serves the construct.
const _demoScriptReferenceYaml = '''
pipeline:
  id: example-script-reference
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  watchdog:
    pipeline: reference:example-script-reference-patch
    max_attempts: 1

  nodes:
    main:
      uuid: 3d0c6a52-8d3e-4b57-9a58-5d2f5a0b4c11
      type: start
      run_lane: main

    deploy:
      uuid: 9b6f4f0a-3c0d-4a89-8e0c-6a3a5b0e7d22
      type: script
      script: reference:scripts/flaky-deploy.sh
      reference: reference:nodes/example-script-reference/deploy/reference.md
      outputs:
        output: "stdout"
      input:
        upstream_output: "\${nodes.main.output}"

    announce:
      uuid: c1a7e0d4-52b1-4f3e-9d7a-0b8e6f4c3a33
      type: script
      script: echo "announce reached because the repaired deploy succeeded"
      input:
        upstream_output: "\${nodes.deploy.output}"
''';

// REQ-PIPELINE-125: the end-to-end demo scenario for a script node's `reference:` document.
const _demoScriptReferenceDemoPipeline = Pipeline(
  id: 'demo-script-reference',
  pipelineConfig: '.artalized/pipelines/script-reference.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-125: YAML of `demo/pipelines/script-reference.yaml`, so the offline editor serves the scenario.
const _demoScriptReferenceDemoYaml = '''
pipeline:
  id: script-reference
  pack: artalized/demo
  binding_profile: mock
  user_invocable: true

  watchdog:
    pipeline: reference:example-script-reference-patch
    max_attempts: 1

  nodes:
    main:
      uuid: 5a0e2c3f-9d41-4f6b-a7c8-2b1d0e9f4a60
      type: start
      run_lane: main

    prepare:
      uuid: 0f7d3b8e-61a2-4c95-8d3e-7c4a9b1e2d71
      type: script
      script: echo "[script-reference] prepare -- always succeeds"
      outputs:
        output: "stdout"
      input:
        upstream_output: "\${nodes.main.output}"

    deploy:
      uuid: c8b4a1d2-3e57-4a09-9f6c-1d2e3f4a5b82
      type: script
      script: reference:scripts/flaky-deploy.sh
      reference: .artalized/references/script-reference/deploy.md
      outputs:
        output: "stdout"
      input:
        upstream_output: "\${nodes.prepare.output}"

    announce:
      uuid: 7e1f9a3c-5b6d-4e28-b0a4-9c8d7e6f5a93
      type: script
      script: echo "[script-reference] announce -- reached because the repaired deploy succeeded"
      input:
        upstream_output: "\${nodes.deploy.output}"
''';

// REQ-PIPELINE-126: an agent node starts in its own working directory.
const _demoWorkingDirectoryPipeline = Pipeline(
  id: 'demo-example-working-directory',
  pipelineConfig: 'reference:pipelines/example-working-directory.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

// REQ-PIPELINE-126: YAML of `packs/reference/pipelines/example-working-directory.yaml`, so the offline editor serves the construct.
const _demoWorkingDirectoryYaml = '''
pipeline:
  id: example-working-directory
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  inputs:
    checkout:
      type: text
      label: Checkout the agent works in
      source: external
      default: "."

  nodes:
    begin:
      uuid: 1d2b740d-3258-4beb-8d45-b08bd7a8d57f
      type: start
      run_lane: main

    inspect:
      uuid: 4a5b9677-d7df-48bf-962a-4d86841c9eac
      type: agent
      prompt: "List the files at the top of the directory you started in."
      working_directory: "\${pipeline.checkout}"
      result: true
      input:
        upstream_output: "\${nodes.begin.output}"
''';
