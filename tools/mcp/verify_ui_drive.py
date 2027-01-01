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

"""End-to-end check that the MCP channel can drive the live Flutter app.

Exercises the full loop on Linux, headless and unattended: launch the app,
connect over MCP, read the rendered state, act on it, assert what each action
produced, read rendered text back, then disconnect and tear the app down.
Exits 0 when every step passes and non-zero otherwise, so it works as a CI gate.

The assertions are deliberately state-based, never pixel-based. Each tap is
preceded by an assertion that its expected result is *not* already on stage, so
a tap that silently did nothing fails the run instead of passing it.

Two targets, with different assertions, because the two app variants reach a
rendered state by different routes:

- `demo` (default) is hermetic — fake auth, fake services — so the run taps the
  login button and navigates two screens deep.
- `server` talks to a real Artalized server, where the login button starts an
  interactive OAuth round trip that cannot complete unattended. It is therefore
  never tapped; the run instead asserts the screen the server itself put the app
  on via its anonymous (no-auth) session. It needs a reachable server running in
  no-auth mode, and skips gracefully when there is none — the same convention the
  real-server cases in `integration_test/scenario_*_test.dart` follow.

Usage:
    python3 tools/mcp/verify_ui_drive.py [--target demo|server] [--keep-app]
"""

from __future__ import annotations

import argparse
import json
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import app_launcher
from ui_driver import (
    McpUiDriver,
    UiDriverError,
    by_descendant,
    by_key,
    by_text,
    by_type,
)

LOGIN_BUTTON_KEY = "login-button"
OVERVIEW_RAIL_KEY = "workbench-rail-overview"
AVAILABLE_LIST_KEY = "pipeline-overview-available-list"

NO_PROJECT_SHELL_KEY = "workbench-no-project"
OVERVIEW_RAIL_TEXT = "Overview"
CONNECTION_BANNER_KEY = "connection-status-banner"
CONNECTION_STATUS_TEXT_KEY = "connection-status-text"

NAVIGATION_TIMEOUT_MS = 15000
PROBE_TIMEOUT_MS = 2000

# REQ-BUG-007: the demo project lists far more pipelines than fit on screen at
# the launcher's window size. `FIRST_ROW_KEY` is the first row of the manual
# order (always mounted); `OFFSCREEN_ROW_KEY` is a row near the end, beyond both
# the viewport and the list's cache extent, so it is genuinely unmounted until
# the driver scrolls. `_verify_offscreen_row_reachable` fails loudly if the
# fixture ever shrinks enough to make that row mounted.
FIRST_ROW_KEY = "available-demo-pipeline"
OFFSCREEN_ROW_KEY = "available-demo-acme-integration"
MISSING_ROW_KEY = "available-does-not-exist"
VISIBLE_SCROLL_MAX_MS = 2000
MISSING_SCROLL_MAX_MS = 20000

DEFAULT_SERVER_URL = "http://localhost:8765"
SERVER_PROBE_TIMEOUT_SECONDS = 3.0
NO_AUTH_MODE = "none"
START_NO_AUTH_SERVER_HINT = "'python3 tools/platform_server.py start' (installed platform package)"


class VerificationError(Exception):
    """Raised when a verification step does not observe what it required."""


def _report(step: str, detail: str = "") -> None:
    """Print one passed step in a stable, greppable format."""
    print(f"  PASS  {step}{f' — {detail}' if detail else ''}")


def resolve_server_url() -> str:
    """Return the server URL the `server` target's app will talk to.

    Mirrors the app's own `discoverServerUrl()`: walk up from the working
    directory `flutter run` is given (the repository root) looking for `.artalized/dev.json`,
    and fall back to the same default the app falls back to. Resolving it the
    same way is what makes the reachability probe below speak about the server
    the app will actually reach rather than a guess.
    """
    for directory in [app_launcher.UI_DIR, *app_launcher.UI_DIR.parents]:
        candidate = directory / ".artalized" / "dev.json"
        if not candidate.exists():
            continue
        try:
            port = json.loads(candidate.read_text(encoding="utf-8")).get("port")
        except (json.JSONDecodeError, OSError):
            continue
        if isinstance(port, int):
            return f"http://127.0.0.1:{port}"
    return DEFAULT_SERVER_URL


def probe_connection_auth_mode(url: str) -> str | None:
    """Return the server's connection authentication mode, or None if unreachable.

    Liveness alone is the wrong gate here: every server answers `/health`
    whatever its authentication mode, so an ordinary OAuth or dev-identities
    server would pass a liveness probe and then strand the app on the login
    screen. The server serves its mode unauthenticated in the discovery
    document at `/api` (`authentication.connection`), so the prerequisite is
    decidable before the app is built and launched.

    A server that answers nothing usable — unreachable, non-200, or a document
    without a string mode — is reported as None, which the caller treats the
    same way as no server at all: a skip, never a failure.
    """
    try:
        with urllib.request.urlopen(
            f"{url}/api", timeout=SERVER_PROBE_TIMEOUT_SECONDS
        ) as response:
            if response.status != 200:
                return None
            document = json.loads(response.read().decode("utf-8"))
    except (urllib.error.URLError, OSError, ValueError):
        return None
    if not isinstance(document, dict):
        return None
    authentication = document.get("authentication")
    if not isinstance(authentication, dict):
        return None
    mode = authentication.get("connection")
    return mode if isinstance(mode, str) else None


def _tap_and_expect(
    driver: McpUiDriver,
    tap_key: str,
    expected_key: str,
    step: str,
) -> None:
    """Tap a widget after proving the expected result is not already there."""
    driver.wait_for_absent(by_key(expected_key))
    driver.tap(by_key(tap_key))
    driver.wait_for(by_key(expected_key), timeout_ms=NAVIGATION_TIMEOUT_MS)
    _report(step, f"tapped '{tap_key}' and '{expected_key}' rendered")


def _verify_rendered_text(driver: McpUiDriver, header_key: str, expected: str) -> None:
    """Read text back out of the app and require the expected value."""
    rendered = driver.get_text(by_descendant(by_key(header_key), by_type("Text")))
    if rendered != expected:
        raise VerificationError(
            f"Expected the section header to render '{expected}', "
            f"but the app returned '{rendered}'."
        )
    _report("rendered text read back", f"'{rendered}'")


def _verify_rail_label(driver: McpUiDriver, expected: str) -> None:
    """Read a destination label back out of the workbench rail."""
    rendered = driver.get_text(
        by_descendant(by_type("NavigationRail"), by_text(expected))
    )
    if rendered != expected:
        raise VerificationError(
            f"Expected the workbench rail to render '{expected}', "
            f"but the app returned '{rendered}'."
        )
    _report("rendered text read back", f"'{rendered}'")


def _timed_scroll_into_view(driver: McpUiDriver, key: str) -> float:
    """Run `scroll_into_view` with no scrollable hint; return elapsed milliseconds."""
    started = time.monotonic()
    driver.scroll_into_view(by_key(key))
    return (time.monotonic() - started) * 1000


def _verify_offscreen_row_reachable(driver: McpUiDriver) -> None:
    """Scroll to a row the lazily-built Available pipelines list has not mounted.

    Crosses the seam REQ-BUG-007 broke: the real driver command against the real
    `ListView.builder`. Without the driver-side scroll loop the off-screen step
    times out. Also pins the already-visible fast path and the bounded failure
    for a key that matches no row.
    """
    try:
        driver.wait_for(by_key(OFFSCREEN_ROW_KEY), timeout_ms=PROBE_TIMEOUT_MS)
    except UiDriverError:
        pass
    else:
        raise VerificationError(
            f"'{OFFSCREEN_ROW_KEY}' is already mounted, so this check would pass "
            "without scrolling: the fixture no longer exceeds the viewport plus "
            "cache extent. Pick a later row."
        )

    elapsed_ms = _timed_scroll_into_view(driver, OFFSCREEN_ROW_KEY)
    driver.wait_for(by_key(OFFSCREEN_ROW_KEY), timeout_ms=PROBE_TIMEOUT_MS)
    _report("off-screen row scrolled into view", f"'{OFFSCREEN_ROW_KEY}' in {elapsed_ms:.0f}ms")

    elapsed_ms = _timed_scroll_into_view(driver, OFFSCREEN_ROW_KEY)
    if elapsed_ms > VISIBLE_SCROLL_MAX_MS:
        raise VerificationError(
            f"Scrolling to the already-mounted '{OFFSCREEN_ROW_KEY}' took "
            f"{elapsed_ms:.0f}ms; expected under {VISIBLE_SCROLL_MAX_MS}ms."
        )
    _report("mounted row stays near-instant", f"{elapsed_ms:.0f}ms")

    started = time.monotonic()
    try:
        driver.scroll_into_view(by_key(MISSING_ROW_KEY))
    except UiDriverError:
        elapsed_ms = (time.monotonic() - started) * 1000
    else:
        raise VerificationError(f"scroll-into-view of '{MISSING_ROW_KEY}' returned success.")
    if elapsed_ms > MISSING_SCROLL_MAX_MS:
        raise VerificationError(
            f"The missing-row failure took {elapsed_ms:.0f}ms; expected a bounded "
            f"error under {MISSING_SCROLL_MAX_MS}ms."
        )
    _report("missing row fails explicitly", f"{elapsed_ms:.0f}ms")


def _await_first_of(driver: McpUiDriver, keys: list[str], timeout_ms: int) -> str:
    """Return whichever of `keys` reaches the stage first.

    Each key is probed with a short timeout in turn rather than waited on, so
    one screen that never appears cannot consume the whole budget before the
    screen that did appear is tested.
    """
    deadline = time.monotonic() + timeout_ms / 1000
    while True:
        for key in keys:
            try:
                driver.wait_for(by_key(key), timeout_ms=PROBE_TIMEOUT_MS)
            except UiDriverError:
                continue
            return key
        if time.monotonic() >= deadline:
            raise VerificationError(
                f"None of {keys} rendered within {timeout_ms}ms. The app is on a "
                "screen this check does not recognise; inspect it with "
                "'python3 tools/mcp/ui_driver.py visible-keys'."
            )


def _drive_demo(driver: McpUiDriver) -> None:
    """Assert the hermetic variant: tap through two screens and read text back.

    Safe to tap the login button here because `buildDemoApp()` wires a fake
    auth client that authenticates in-process.
    """
    driver.wait_for(by_key(LOGIN_BUTTON_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS)
    _report("initial state rendered", f"'{LOGIN_BUTTON_KEY}' is on stage")

    _tap_and_expect(driver, LOGIN_BUTTON_KEY, OVERVIEW_RAIL_KEY, "tap changed rendered state")
    # Sign-in lands on the project overview tab (REQ-UI-111), so the list is
    # normally on stage before this tap; the tap only guarantees it is.
    driver.tap(by_key(OVERVIEW_RAIL_KEY))
    driver.wait_for(by_key(AVAILABLE_LIST_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS)
    _report("pipelines list rendered", f"'{AVAILABLE_LIST_KEY}' is on stage")
    # The list's section header this check used to read was removed by the
    # workbench shell, so read text back out of the first list row instead.
    row_text = driver.get_text(by_descendant(by_key(FIRST_ROW_KEY), by_type("Text")))
    if not row_text:
        raise VerificationError(f"The first row '{FIRST_ROW_KEY}' rendered no text.")
    _report("rendered text read back", f"'{row_text}'")
    _verify_offscreen_row_reachable(driver)


def _drive_server(driver: McpUiDriver) -> None:
    """Assert the real-server variant, without ever tapping the login button.

    Against a real server that button starts a browser OAuth round trip, which
    an unattended headless run cannot finish. What is asserted instead is the
    workbench the server's own no-auth session put the app on (the rail, or the
    no-project workbench when the server lists no project), plus a string read
    back out of it — so this still proves the app rendered real server-backed
    state rather than merely that it booted.
    """
    rendered = _await_first_of(
        driver,
        [OVERVIEW_RAIL_KEY, NO_PROJECT_SHELL_KEY, LOGIN_BUTTON_KEY],
        NAVIGATION_TIMEOUT_MS,
    )
    if rendered == LOGIN_BUTTON_KEY:
        raise VerificationError(
            "The server did not grant an anonymous session, so the app stopped at "
            "the login screen and only interactive OAuth could get past it. Start a "
            f"no-auth server first: {START_NO_AUTH_SERVER_HINT}."
        )
    _report("real-server session established", f"'{rendered}' is on stage")

    # The banner key alone proves nothing about the connection: it is on stage in
    # every status, because the connected case renders an empty SizedBox carrying
    # it. The status *text* key exists only in the non-connected statuses, so
    # requiring the banner to be mounted and its text to be absent is what
    # distinguishes a live connection from 'Disconnected — retrying'.
    driver.wait_for(by_key(CONNECTION_BANNER_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS)
    driver.wait_for_absent(
        by_key(CONNECTION_STATUS_TEXT_KEY), timeout_ms=NAVIGATION_TIMEOUT_MS
    )
    _report(
        "connection reached 'connected'",
        f"'{CONNECTION_BANNER_KEY}' mounted with no '{CONNECTION_STATUS_TEXT_KEY}'",
    )

    if rendered == OVERVIEW_RAIL_KEY:
        _verify_rail_label(driver, OVERVIEW_RAIL_TEXT)


def _drive(driver: McpUiDriver, target: str) -> None:
    """Run the assertions belonging to `target` against a connected app."""
    driver.health()
    _report("driver extension reachable")

    if target == "server":
        _drive_server(driver)
        return
    _drive_demo(driver)


def verify(target: str, keep_app: bool) -> bool:
    """Run the whole launch, connect, drive, assert, disconnect loop.

    Returns False when the run was skipped for a missing prerequisite, which is
    not a failure — a machine with no server running, or one running an
    authenticating server, simply cannot exercise the real-server variant.
    """
    print("MCP-driven UI verification")

    if target == "server":
        server_url = resolve_server_url()
        auth_mode = probe_connection_auth_mode(server_url)
        if auth_mode is None:
            print(
                f"  SKIP  no Artalized server reachable at {server_url}; the "
                "'server' target needs one. Start it with "
                f"{START_NO_AUTH_SERVER_HINT}."
            )
            return False
        if auth_mode != NO_AUTH_MODE:
            print(
                f"  SKIP  the server at {server_url} authenticates connections "
                f"with '{auth_mode}', and only '{NO_AUTH_MODE}' grants the "
                "unattended session this target asserts. Start a no-auth server "
                f"with {START_NO_AUTH_SERVER_HINT}."
            )
            return False
        _report("no-auth server reachable", server_url)

    state = app_launcher.launch(target)
    _report("app launched headless", f"target={target} pid={state['pid']}")

    try:
        with McpUiDriver() as driver:
            _report("connected over MCP", f"dtd={driver.dtd_uri}")
            _drive(driver, target)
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
    return True


def main() -> int:
    """Parse arguments, run the verification, and report the verdict."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--target",
        choices=("demo", "server"),
        default="demo",
        help="app variant to verify: hermetic fakes (default), or a real server "
             "(needs a reachable server running in no-auth mode; skips when the "
             "reachable server is absent or authenticates connections)",
    )
    parser.add_argument(
        "--keep-app",
        action="store_true",
        help="leave the app running after the check, for interactive follow-up",
    )
    args = parser.parse_args()

    try:
        verified = verify(args.target, args.keep_app)
    except (VerificationError, UiDriverError, app_launcher.LaunchError) as error:
        print(f"\nFAILED: {error}", file=sys.stderr)
        return 1

    print(
        "\nMCP-driven UI verification passed."
        if verified
        else "\nMCP-driven UI verification skipped (prerequisite unavailable)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
