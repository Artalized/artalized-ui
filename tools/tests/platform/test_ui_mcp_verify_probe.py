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

"""The MCP UI verification runner's prerequisite probe reads the real discovery document.

`tools/mcp/verify_ui_drive.py --target server` may only run against a server in
no-auth mode: any other mode strands the app on the login screen, which the
runner must report as a skip rather than a failure. It decides that from the
server's own pre-authentication discovery document, so these tests serve the
document the installed, pinned platform package actually produces over loopback HTTP and assert
the runner's verdict against it. A change to the document's shape breaks the
runner here rather than in an unattended CI run.
"""

import importlib.util
import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

from artalized_server.public_api import ConnectionAuthMode, discovery_document

VERIFIER_PATH = Path(__file__).resolve().parents[2] / "mcp" / "verify_ui_drive.py"


def _load_verifier():
    """Import `tools/mcp/verify_ui_drive.py` by path; it is a script, not a package."""
    sys.path.insert(0, str(VERIFIER_PATH.parent))
    spec = importlib.util.spec_from_file_location("verify_ui_drive", VERIFIER_PATH)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture(scope="module")
def verifier():
    return _load_verifier()


class _DiscoveryServer:
    """A loopback HTTP server answering `/api` (and `/health`) like the real one."""

    def __init__(self, payload: object | None, status: int = 200):
        body = b"" if payload is None else json.dumps(payload).encode("utf-8")

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):  # noqa: N802 - BaseHTTPRequestHandler's naming
                if self.path == "/health":
                    self.send_response(200)
                    self.end_headers()
                    self.wfile.write(b"ok")
                    return
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self._server.server_port}"

    def __enter__(self):
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)
        self._thread.start()
        return self

    def __exit__(self, *exc_info):
        self._server.shutdown()
        self._server.server_close()
        self._thread.join(timeout=5)


@pytest.mark.parametrize("mode", list(ConnectionAuthMode))
def test_probe_reads_every_connection_auth_mode(verifier, mode):
    with _DiscoveryServer(discovery_document(mode)) as server:
        assert verifier.probe_connection_auth_mode(server.url) == mode.value


def test_no_auth_mode_matches_the_runners_expected_literal(verifier):
    assert verifier.NO_AUTH_MODE == ConnectionAuthMode.NONE.value


def test_probe_reports_none_when_no_server_listens(verifier):
    with _DiscoveryServer(discovery_document(ConnectionAuthMode.NONE)) as server:
        url = server.url
    assert verifier.probe_connection_auth_mode(url) is None


@pytest.mark.parametrize(
    "payload",
    [
        {},
        {"authentication": "none"},
        {"authentication": {"addon": "bearer"}},
        {"authentication": {"connection": 7}},
        ["not-a-document"],
    ],
    ids=["empty", "auth-not-a-map", "no-connection", "connection-not-a-string", "list"],
)
def test_probe_reports_none_for_an_unusable_document(verifier, payload):
    with _DiscoveryServer(payload) as server:
        assert verifier.probe_connection_auth_mode(server.url) is None


def test_probe_reports_none_on_a_non_ok_status(verifier):
    with _DiscoveryServer({"authentication": {"connection": "none"}}, status=404) as s:
        assert verifier.probe_connection_auth_mode(s.url) is None


@pytest.mark.parametrize(
    "mode", [ConnectionAuthMode.DEV_IDENTITIES, ConnectionAuthMode.GOOGLE_OAUTH]
)
def test_authenticating_server_skips_without_launching_the_app(verifier, monkeypatch, capsys, mode):
    """An auth-enabled server is a missing prerequisite, not a verification failure."""
    with _DiscoveryServer(discovery_document(mode)) as server:
        monkeypatch.setattr(verifier, "resolve_server_url", lambda: server.url)
        monkeypatch.setattr(
            verifier.app_launcher,
            "launch",
            lambda *args, **kwargs: pytest.fail("the app must not be launched"),
        )
        assert verifier.verify("server", keep_app=False) is False
    output = capsys.readouterr().out
    assert "SKIP" in output
    assert mode.value in output


def test_unreachable_server_skips(verifier, monkeypatch, capsys):
    with _DiscoveryServer(discovery_document(ConnectionAuthMode.NONE)) as server:
        url = server.url
    monkeypatch.setattr(verifier, "resolve_server_url", lambda: url)
    monkeypatch.setattr(
        verifier.app_launcher,
        "launch",
        lambda *args, **kwargs: pytest.fail("the app must not be launched"),
    )
    assert verifier.verify("server", keep_app=False) is False
    assert "no Artalized server reachable" in capsys.readouterr().out
