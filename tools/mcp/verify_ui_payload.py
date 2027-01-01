#!/usr/bin/env python3
# Copyright 2026 Dennis Logghe
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""End-to-end check that the monitor renders what the server actually sent.

`verify_ui_drive.py` proves the MCP channel can drive the live app and read
rendered state back; it never checks that state against anything but a
literal the test itself supplies. This sibling closes the other half: it
seeds a real, deterministic run on a real no-auth server, fetches the raw
`runs.get` / `runs.dag` payload for that same run, drives the app to the
run's monitor, and asserts that the rendered node label and node output are
exactly what the payload carries — never a hard-coded string in this source.

This is the check that would have caught the class of bug where the detail
pane's output lookup addresses a node by the wrong id (DAG node `id` versus
`node_runs.short_id` / `node_id` — see tasks/task-04.md Rationale): a mocked
Flutter fixture cannot drift from the real wire shape because there is no
fixture here, only the server's own reply.

Seeds `demo/pipelines/development.yaml` (`binding_profile: mock`), the only
pipeline in the repository carrying both an `agent` node and a `script` node
under a mock binding, answers its `describe` HITL gate, and asserts the
`analyse` (agent) and `validate` (script) nodes once both complete. Reuses
`verify_ui_drive.py`'s launch/connect/teardown scaffolding and
`demo/scripts/trigger_and_watch.py`'s seeding coroutines rather than
re-deriving either.

Usage:
    python3 tools/mcp/verify_ui_payload.py [--with-server] [--keep-app]

Without --with-server, a reachable no-auth server is required (start one with
'./demo/launch.sh --no-auth --no-flutter'); its absence is a graceful SKIP
(exit 0), matching verify_ui_drive.py's convention. With --with-server, this
script bootstraps and tears down that server itself.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import app_launcher
from ui_driver import McpUiDriver, UiDriverError, by_descendant, by_key, by_type
from verify_ui_drive import (
    NO_AUTH_MODE,
    VerificationError,
    probe_connection_auth_mode,
    resolve_server_url,
)

REPO_ROOT = Path(__file__).resolve().parents[2]
# This harness seeds its run through the platform demo (demo/launch.sh and
# demo/scripts/trigger_and_watch.py), so it needs a platform checkout; the client's own CI
# integration tests do not (they run against the installed published package instead).
PLATFORM_DIR = Path(os.environ.get("ARTALIZED_PLATFORM_DIR", str(REPO_ROOT.parent / "artalized"))).resolve()
DEMO_SCRIPTS_DIR = PLATFORM_DIR / "demo" / "scripts"

PROJECTS_RAIL_KEY = "workbench-rail-projects"
OVERVIEW_RAIL_KEY = "workbench-rail-overview"
AVAILABLE_LIST_KEY = "pipeline-overview-available-list"
DAG_OVERVIEW_VIEW_KEY = "monitor-dag-overview-view"
NO_OUTPUT_KEY = "monitor-node-no-output"
AGENT_RESULT_SECTION_KEY = "monitor-node-agent-result"
SCRIPT_STDOUT_SECTION_KEY = "monitor-node-script-stdout-section"

NAVIGATION_TIMEOUT_MS = 15000
TILE_PROBE_TIMEOUT_MS = 3000

SEED_PIPELINE_CONFIG = "development.yaml"
SEED_PROJECT_DESCRIPTION = "REQ-UI-059 payload-fidelity harness seed run"
SEED_APPROVAL_GATE = "Yes"
SEED_TIMEOUT_SECONDS = 90.0
TERMINAL_RUN_STATUSES = frozenset({"completed", "failed", "cancelled", "incomplete"})

DEV_SERVER_BOOTSTRAP_HINT = "'demo/launch.sh --no-auth --no-flutter' (from the platform checkout)"

# The two nodes development.yaml's topology guarantees complete before the
# first approval gate, one of each asserted kind. See tasks/task-04.md
# Rationale ("Why development.yaml") for the full topology argument.
#
# The output body widget differs by kind: the agent result box
# (_buildAgentResult) wraps a plain `Text`, while the script STDOUT/STDERR
# section (_buildOutputSection) wraps a `SelectableText` — and its keyed
# Column also contains an earlier `Text` (the "STDOUT" section header), so a
# generic Text descendant search would silently read the header instead of
# the body. flutter_driver's get_text command has no support for
# SelectableText itself (Type SelectableText is currently not supported by
# getText); SelectableText composes an EditableText internally, which is one
# of the three types get_text does read (Text / RichText / EditableText), so
# that is the type matched for the script kind. The matching widget type is
# therefore part of each node's spec.
ASSERTED_NODES: tuple[tuple[str, str, str, str], ...] = (
    ("analyse", "agent", AGENT_RESULT_SECTION_KEY, "Text"),
    ("validate", "script", SCRIPT_STDOUT_SECTION_KEY, "EditableText"),
)


def _seeding():
    """Import the platform demo's seeding coroutines on first use (needs ARTALIZED_PLATFORM_DIR)."""
    if str(DEMO_SCRIPTS_DIR) not in sys.path:
        sys.path.insert(0, str(DEMO_SCRIPTS_DIR))
    try:
        import trigger_and_watch
    except ImportError as error:
        raise VerificationError(
            f"no platform demo at {PLATFORM_DIR} -- set ARTALIZED_PLATFORM_DIR to a platform checkout"
        ) from error
    return trigger_and_watch


def _report(step: str, detail: str = "") -> None:
    """Print one passed step in the same greppable format verify_ui_drive.py uses."""
    print(f"  PASS  {step}{f' — {detail}' if detail else ''}")


# ---------------------------------------------------------------------------
# Prerequisite phase
# ---------------------------------------------------------------------------


def _bootstrap_server() -> None:
    """Start the mock-profile no-auth server via demo/launch.sh (blocks until ready)."""
    result = subprocess.run(
        [str(PLATFORM_DIR / "demo" / "launch.sh"), "--no-auth", "--no-flutter"],
        cwd=PLATFORM_DIR,
        check=False,
    )
    if result.returncode != 0:
        raise VerificationError(
            "demo/launch.sh --no-auth --no-flutter failed to start the server."
        )


def _teardown_bootstrapped_server() -> None:
    """Stop a server this script bootstrapped, the same way run_scenario_tests.sh does."""
    subprocess.run(
        [sys.executable, str(DEMO_SCRIPTS_DIR / "stop_dev_server.py"), str(PLATFORM_DIR)],
        cwd=PLATFORM_DIR,
        check=False,
    )


# ---------------------------------------------------------------------------
# Seed + payload phase
# ---------------------------------------------------------------------------


async def _drive_to_target_nodes(ws: "trigger_and_watch.Connection", run_id: str) -> None:
    """Advance the seeded run, run-scoped, until every asserted node completes.

    Only the pipeline's first HITL gate ('describe') needs answering to reach
    'analyse' and 'validate' — accepted the moment it appears, with an empty
    dialogue response, same as trigger_and_watch.py's --on-hitl accept. This
    stops as soon as both target nodes are completed rather than watching the
    run through to a terminal status, so it never has to handle the later
    'approve' gate at all.
    """
    pending = {node_id for node_id, _kind, _key, _widget_type in ASSERTED_NODES}
    completed: set[str] = set()
    handled_gates: set[str] = set()
    deadline = asyncio.get_event_loop().time() + SEED_TIMEOUT_SECONDS

    while not pending.issubset(completed):
        remaining = deadline - asyncio.get_event_loop().time()
        if remaining <= 0:
            raise VerificationError(
                f"Timed out after {SEED_TIMEOUT_SECONDS:.0f}s waiting for node(s) "
                f"{sorted(pending - completed)} to complete on run {run_id!r}."
            )
        try:
            message = await ws.next_event(remaining)
        except asyncio.TimeoutError:
            continue
        if message.get("run_id") != run_id:
            continue

        message_type = message.get("type")
        if message_type == "run_state_changed" and message.get("status") in TERMINAL_RUN_STATUSES:
            # A run that ended cannot complete the remaining nodes: report it now,
            # with the server's own reason, instead of waiting out the timeout.
            raise VerificationError(
                f"Run {run_id!r} ended {message.get('status')!r} before node(s) "
                f"{sorted(pending - completed)} completed: {message.get('failure_reason')}"
            )
        if message_type == "node_run_state_changed":
            short_id = message.get("short_id") or message.get("node_id")
            if short_id in pending and message.get("status") == "completed":
                completed.add(short_id)
        elif message_type == "hitl.pending":
            node_run_id = message.get("node_run_id")
            if node_run_id in handled_gates:
                continue  # Poller re-broadcast of an already-actioned gate.
            handled_gates.add(node_run_id)
            await _seeding()._accept_hitl_gate(ws, message)


def _to_websocket_url(http_url: str) -> str:
    """Convert an http(s) server URL to the ws(s) URL the same server accepts.

    Mirrors `_toWebSocketUrl` in `web_socket_pipeline_monitor_api_service.dart`
    exactly (scheme swap, no path appended) — the seeding connection below
    must reach the same endpoint the driven app itself connects to.
    """
    if http_url.startswith("https://"):
        return f"wss://{http_url[len('https://'):]}"
    return f"ws://{http_url[len('http://'):]}"


async def _seed_and_fetch_payload(server_url: str) -> tuple[str, str, dict, dict]:
    """Seed a development.yaml run and return (run_id, project_id, runs.get reply, runs.dag reply).

    Both replies are kept raw (never re-derived) — they are the expectation
    the drive phase below asserts the rendered app against.
    """
    try:
        import websockets
    except ImportError as error:
        raise VerificationError(
            "websockets package not installed. Run: pip install websockets"
        ) from error

    url = _to_websocket_url(server_url)
    async with websockets.connect(url) as raw_ws:
        seeding = _seeding()
        async with seeding.Connection(raw_ws) as ws:
            await seeding.authenticate(ws, "")
            pipeline_id = await seeding.resolve_pipeline_id(
                ws, pipeline_config=SEED_PIPELINE_CONFIG
            )
            run_id = await seeding.trigger_run(
                ws,
                pipeline_id,
                inputs={
                    "project_description": SEED_PROJECT_DESCRIPTION,
                    "approval_gate": SEED_APPROVAL_GATE,
                },
                binding_profile="mock",
            )
            _report("run seeded", f"pipeline={SEED_PIPELINE_CONFIG} run_id={run_id}")

            await _drive_to_target_nodes(ws, run_id)
            _report(
                "target nodes completed",
                ", ".join(node_id for node_id, _kind, _key, _widget_type in ASSERTED_NODES),
            )

            project_id = await seeding._resolve_project_id_for_pipeline(ws, pipeline_id)

            run_response = await ws.call(
                {"type": "runs.get", "run_id": run_id, "project_id": project_id}, "run"
            )
            if run_response.get("type") != "run":
                raise VerificationError(f"runs.get failed: {run_response}")

            dag_response = await ws.call(
                {"type": "runs.dag", "run_id": run_id, "project_id": project_id}, "run_dag"
            )
            if dag_response.get("type") != "run_dag":
                raise VerificationError(f"runs.dag failed: {dag_response}")
            _report("payload fetched", f"runs.get + runs.dag for run {run_id}")

            # Best-effort: the assertions only need the two completed node
            # runs captured above, so whether this run finishes, sits parked
            # at the next gate, or fails to cancel cleanly does not matter.
            try:
                await seeding._cancel_run(ws, run_id, project_id)
            except (RuntimeError, TimeoutError, asyncio.TimeoutError):
                pass

    return run_id, project_id, run_response["run"], dag_response["dag"]


# ---------------------------------------------------------------------------
# Payload-side expectation derivation
# ---------------------------------------------------------------------------


def _pick_node_run(run: dict, node_id: str) -> dict:
    """Return the `runs.get` node run addressed by `node_id` (short_id or node_id)."""
    for node_run in run.get("node_runs", []):
        addressing_id = node_run.get("short_id") or node_run.get("node_id")
        if addressing_id == node_id:
            return node_run
    raise VerificationError(
        f"runs.get payload for run {run.get('id')!r} carries no node run "
        f"addressed by {node_id!r}."
    )


def _pick_dag_node(dag: dict, node_id: str) -> dict:
    """Return the `runs.dag` node entry with this DAG id."""
    for node in dag.get("nodes", []):
        if node.get("id") == node_id:
            return node
    raise VerificationError(
        f"runs.dag payload for run {dag.get('run_id')!r} carries no node {node_id!r}."
    )


def _expected_agent_output(node_run: dict) -> str:
    """Mirror `parseNodeRunOutput`'s agent case (node_output.dart): chunks over output."""
    chunks = node_run.get("output_chunks")
    if isinstance(chunks, list) and chunks:
        joined = "\n".join(chunk for chunk in chunks if isinstance(chunk, str))
        if joined:
            return joined
    return node_run.get("output") or ""


def _expected_script_output(node_run: dict) -> str:
    """Mirror `parseNodeRunOutput`'s script case (node_output.dart).

    A *routing* script node (development.yaml's 'validate' has an
    `outputs:` block) persists the matched channel key as `output`, not its
    stdout — the real stdout/stderr live in `output_detail`. Reading the
    plain `output` field here would compare the rendered STDOUT section
    against a channel key it never contains, which is not a payload-fidelity
    check at all. Preferring `output_detail.stdout`, the same precedence the
    Dart client applies, keeps this a comparison of two readings of the same
    payload rather than a literal.
    """
    raw_detail = node_run.get("output_detail")
    if isinstance(raw_detail, str) and raw_detail:
        try:
            detail = json.loads(raw_detail)
        except json.JSONDecodeError:
            detail = {}
        if isinstance(detail, dict):
            stdout = detail.get("stdout")
            if isinstance(stdout, str) and stdout:
                return stdout
    return node_run.get("output") or ""


def _squash_whitespace(text: str) -> str:
    """Strip all whitespace so pretty-printed JSON and its compact source compare equal.

    The agent result section pretty-prints a JSON transcript
    (`_prettyPrintIfJson`), which inserts newlines/indentation the raw
    payload string never had. Collapsing to single spaces would still leave
    brace/colon spacing mismatched; removing whitespace entirely makes the
    containment check care only about character order, which is what
    'the rendered text was built from this payload value' actually means.
    """
    return "".join(text.split())


# ---------------------------------------------------------------------------
# Drive + assertion phase
# ---------------------------------------------------------------------------


def _await_run_tile(driver: McpUiDriver, run_id: str, timeout_ms: int) -> str:
    """Return whichever of the seeded run's Running/Recent tile keys renders first.

    The run may have already left the Running section by the time the app
    reaches the overview screen, so both are probed rather than assuming one.
    """
    running_key = f"pipeline-overview-running-tile-{run_id}"
    recent_key = f"pipeline-overview-recent-tile-{run_id}"
    deadline = time.monotonic() + timeout_ms / 1000
    while True:
        for key in (running_key, recent_key):
            try:
                driver.wait_for(by_key(key), timeout_ms=TILE_PROBE_TIMEOUT_MS)
            except UiDriverError:
                continue
            return key
        if time.monotonic() >= deadline:
            raise VerificationError(
                f"Neither '{running_key}' nor '{recent_key}' rendered within "
                f"{timeout_ms}ms — the seeded run {run_id!r} never appeared in "
                "the overview screen."
            )


def _assert_node(
    driver: McpUiDriver,
    dag: dict,
    run: dict,
    node_id: str,
    kind: str,
    output_section_key: str,
    output_widget_type: str,
) -> None:
    """Tap `node_id` on the DAG and assert its rendered label/output against the payload."""
    dag_node = _pick_dag_node(dag, node_id)
    if dag_node.get("type") != kind:
        raise VerificationError(
            f"Node {node_id!r} has type {dag_node.get('type')!r} in runs.dag, "
            f"expected {kind!r}."
        )
    if dag_node.get("run_state") != "completed":
        raise VerificationError(
            f"Node {node_id!r} run_state in runs.dag is "
            f"{dag_node.get('run_state')!r}, not 'completed'."
        )

    node_run = _pick_node_run(run, node_id)
    if node_run.get("status") != "completed":
        raise VerificationError(
            f"Node {node_id!r} status in runs.get is {node_run.get('status')!r}, "
            "not 'completed'."
        )

    expected_label = node_run.get("node_name") or node_id
    expected_output = (
        _expected_agent_output(node_run)
        if kind == "agent"
        else _expected_script_output(node_run)
    )
    if not expected_output.strip():
        raise VerificationError(
            f"runs.get carries no usable output for completed node {node_id!r}; "
            "cannot assert payload fidelity against nothing."
        )

    # node-card-line1-<id> keys the Line 1 Text widget itself (node_card_widget.dart),
    # not a wrapping container — read it directly rather than via a descendant finder.
    line1_finder = by_key(f"node-card-line1-{node_id}")
    driver.tap(by_key(f"dag-node-{node_id}"))
    driver.wait_for(line1_finder, timeout_ms=NAVIGATION_TIMEOUT_MS)

    rendered_label = driver.get_text(line1_finder)
    if rendered_label != expected_label:
        raise VerificationError(
            f"Node {node_id!r} label mismatch: payload node_name={expected_label!r}, "
            f"rendered={rendered_label!r}."
        )
    _report(f"'{node_id}' label matched", repr(rendered_label))

    try:
        driver.wait_for_absent(by_key(NO_OUTPUT_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS)
    except UiDriverError as error:
        raise VerificationError(
            f"Node {node_id!r} rendered the 'no output' state ('{NO_OUTPUT_KEY}') "
            f"while the payload carries a non-empty output "
            f"({expected_output[:80]!r}). This is the canonical false-green: the "
            "monitor's output lookup diverged from the server's addressing."
        ) from error

    rendered_output = driver.get_text(
        by_descendant(by_key(output_section_key), by_type(output_widget_type))
    )
    if _squash_whitespace(expected_output) not in _squash_whitespace(rendered_output):
        raise VerificationError(
            f"Node {node_id!r} output mismatch: the payload output does not appear "
            f"in the rendered '{output_section_key}' section.\n"
            f"  payload:  {expected_output!r}\n"
            f"  rendered: {rendered_output!r}"
        )
    _report(f"'{node_id}' output matched", f"{rendered_output[:60]!r}...")


def _drive_and_assert(
    driver: McpUiDriver, run_id: str, project_id: str, run: dict, dag: dict
) -> None:
    """Navigate to the seeded run's monitor and assert every node in ASSERTED_NODES.

    Launch opens the recorded or home project (REQ-UI-120), not the seeded
    one, so the seeded project is opened explicitly from the Projects page the
    rail shows (REQ-UI-135), the same path an operator takes.
    """
    driver.wait_for(by_key(PROJECTS_RAIL_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS)
    driver.tap(by_key(PROJECTS_RAIL_KEY))
    open_project_key = f"projects-page-open-{project_id}"
    driver.wait_for(by_key(open_project_key), timeout_ms=NAVIGATION_TIMEOUT_MS)
    driver.tap(by_key(open_project_key))
    _report("switched to the seeded project", f"project_id={project_id}")
    driver.wait_for(by_key(OVERVIEW_RAIL_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS)
    driver.tap(by_key(OVERVIEW_RAIL_KEY))
    driver.wait_for(by_key(AVAILABLE_LIST_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS)

    tile_key = _await_run_tile(driver, run_id, NAVIGATION_TIMEOUT_MS)
    driver.tap(by_key(tile_key))
    driver.wait_for(by_key(DAG_OVERVIEW_VIEW_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS)
    _report("monitor opened on the seeded run", f"run_id={run_id} via '{tile_key}'")

    for node_id, kind, output_section_key, output_widget_type in ASSERTED_NODES:
        _assert_node(
            driver, dag, run, node_id, kind, output_section_key, output_widget_type
        )


# ---------------------------------------------------------------------------
# Orchestration
# ---------------------------------------------------------------------------


def verify(with_server: bool, keep_app: bool) -> bool:
    """Run the whole seed, fetch, launch, drive, assert, teardown loop.

    Returns False when the run was skipped for a missing prerequisite (no
    reachable no-auth server and --with-server was not passed) — a skip, not
    a failure, matching verify_ui_drive.py's convention.
    """
    print("MCP-driven UI payload-fidelity verification")

    server_url = resolve_server_url()
    auth_mode = probe_connection_auth_mode(server_url)
    bootstrapped = False
    if auth_mode != NO_AUTH_MODE:
        if not with_server:
            print(
                f"  SKIP  no no-auth Artalized server reachable at {server_url}. "
                f"Pass --with-server to bootstrap one, or start it yourself with "
                f"{DEV_SERVER_BOOTSTRAP_HINT}."
            )
            return False
        _bootstrap_server()
        bootstrapped = True
        server_url = resolve_server_url()
        auth_mode = probe_connection_auth_mode(server_url)
        if auth_mode != NO_AUTH_MODE:
            raise VerificationError(
                f"Bootstrapped server at {server_url} did not come up in no-auth "
                f"mode (authentication.connection={auth_mode!r})."
            )
    _report("no-auth server reachable", server_url)

    try:
        run_id, project_id, run, dag = asyncio.run(
            _seed_and_fetch_payload(server_url)
        )

        state = app_launcher.launch("server", server_url=server_url)
        _report("app launched headless", f"target=server pid={state['pid']}")
        try:
            with McpUiDriver() as driver:
                _report("connected over MCP", f"dtd={driver.dtd_uri}")
                driver.health()
                _drive_and_assert(driver, run_id, project_id, run, dag)
            _report("disconnected")
        finally:
            if keep_app:
                print(
                    f"  NOTE  app left running (pid {state['pid']}); stop it with "
                    "'python3 tools/mcp/app_launcher.py stop'"
                )
            else:
                app_launcher.stop()
                _report("app stopped")
    finally:
        if bootstrapped:
            _teardown_bootstrapped_server()
            _report("bootstrapped server stopped")
    return True


def main() -> int:
    """Parse arguments, run the verification, and report the verdict."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--with-server",
        action="store_true",
        help="bootstrap a mock-profile no-auth server for this run and tear it "
             "down afterwards, instead of requiring one to already be reachable",
    )
    parser.add_argument(
        "--keep-app",
        action="store_true",
        help="leave the app running after the check, for interactive follow-up",
    )
    args = parser.parse_args()

    try:
        verified = verify(with_server=args.with_server, keep_app=args.keep_app)
    except (VerificationError, UiDriverError, app_launcher.LaunchError) as error:
        print(f"\nFAILED: {error}", file=sys.stderr)
        return 1

    print(
        "\nPayload-fidelity UI verification passed."
        if verified
        else "\nPayload-fidelity UI verification skipped (prerequisite unavailable)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
