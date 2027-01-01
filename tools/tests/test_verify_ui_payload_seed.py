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

"""tools/mcp/verify_ui_payload.py reports a seeded run that ended instead of timing out.

A demo workspace the engine refused at startup failed every run within a second, yet the
payload-fidelity check waited its whole 90-second seed timeout and then reported only that the
target nodes never completed -- hiding the server's own failure reason.
"""

import asyncio
import sys
import time
from pathlib import Path

import pytest

_REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(_REPO_ROOT / "tools" / "mcp"))

import verify_ui_payload  # noqa: E402 - path inserted just above

_RUN_ID = "run-1"
_REASON = "Referenced pack 'acme-ops': its checkout /x/acme-ops does not exist."


class _ScriptedConnection:
    """Replays a fixed sequence of server pushes, then nothing."""

    def __init__(self, events: list[dict]) -> None:
        self._events = list(events)

    async def next_event(self, timeout: float) -> dict:
        if self._events:
            return self._events.pop(0)
        await asyncio.sleep(timeout)
        raise asyncio.TimeoutError


def test_failed_seed_run_is_reported_with_its_reason_without_waiting_for_the_timeout() -> None:
    connection = _ScriptedConnection(
        [
            {"type": "run_state_changed", "run_id": "another-run", "status": "failed"},
            {"type": "run_state_changed", "run_id": _RUN_ID, "status": "running"},
            {"type": "run_state_changed", "run_id": _RUN_ID, "status": "failed", "failure_reason": _REASON},
        ]
    )

    started = time.monotonic()
    with pytest.raises(verify_ui_payload.VerificationError) as raised:
        asyncio.run(verify_ui_payload._drive_to_target_nodes(connection, _RUN_ID))

    assert time.monotonic() - started < 5
    message = str(raised.value)
    assert "ended 'failed'" in message
    assert "['analyse', 'validate']" in message
    assert _REASON in message


def test_target_nodes_completing_still_pass() -> None:
    connection = _ScriptedConnection(
        [
            {"type": "node_run_state_changed", "run_id": _RUN_ID, "short_id": "analyse", "status": "completed"},
            {"type": "node_run_state_changed", "run_id": _RUN_ID, "short_id": "validate", "status": "completed"},
        ]
    )

    asyncio.run(verify_ui_payload._drive_to_target_nodes(connection, _RUN_ID))
