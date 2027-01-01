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

// REQ-PIPELINE-030 AC-010 / bug-015: the boundary-membership discriminator.
//
// A subpipeline's node runs are recorded under the INVOKING run's id — they are
// part of the same run — but they are not part of the invoking pipeline's DAG,
// and a node id may legitimately appear on both sides of the boundary. The only
// field that separates them is `variable_scope`: the invoking pipeline's own
// nodes carry the bare `run_id`, a subpipeline's carry the invocation-qualified
// `<run_id>/<invocation_key>`.
//
// Any client surface that maps a DAG node id back to a node run must apply this
// predicate, or a colliding node id silently resolves to the other side of the
// boundary. It is the exact client-side mirror of the server's
// `belongs_to_run_scope` (server/artalized_server/run_monitor.py) — one shared
// helper so the rule is stated once instead of re-derived at each call site.
//
// Absent/empty scope: a row written before the column existed. Server migration
// backfills those to the bare run id, so the case should not survive a migrated
// database; it is tolerated here as the invoking pipeline's own node — the
// pre-discriminator behaviour — rather than dropping a node the DAG needs.
bool belongsToRunScope(String? variableScope, String runId) {
  if (variableScope == null || variableScope.isEmpty) {
    return true;
  }
  return variableScope == runId;
}

// Convenience form for a raw node-run / event JSON map carrying `variable_scope`.
bool jsonBelongsToRunScope(Map<String, dynamic> json, String runId) =>
    belongsToRunScope(json['variable_scope'] as String?, runId);

// REQ-UI-113 / D-6: the exact-scope form of [belongsToRunScope] for a monitor
// that has stepped into a sub-pipeline. At the top level ([scope] equals
// [runId]) the legacy tolerance for an absent scope applies; inside a
// sub-pipeline only an event carrying exactly [scope] belongs, so parent and
// sibling sub-run events never leak onto the drilled-in canvas.
bool belongsToExactScope(String? variableScope, String scope, String runId) {
  if (scope == runId) {
    return belongsToRunScope(variableScope, runId);
  }
  return variableScope == scope;
}
