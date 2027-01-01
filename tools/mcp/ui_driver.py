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

"""Drive and observe a running Flutter app through the Dart SDK MCP server.

The transport is `dart mcp-server` (declared in the repository's `.mcp.json`),
spoken over stdio. The app is reached through the Dart Tooling Daemon: the
server discovers running DTD instances, connects to one, and every subsequent
widget-inspector or flutter-driver call is routed to the app behind it.

Two things about the driver are worth knowing before writing steps against it:

- Finders operate on the **on-stage** element tree. A widget the inspector
  shows but that sits behind an `Offstage` boundary cannot be found or tapped;
  `visible_keys()` reports what is actually reachable.
- A finder that matches nothing does not fail fast. The driver waits for the
  next frame to re-test, and an idle desktop app produces no frames, so it
  blocks until its timeout. Every command here therefore carries an explicit
  timeout and turns the timeout into a raised error, never a silent pass.

Usage:
    python3 tools/mcp/ui_driver.py keys
    python3 tools/mcp/ui_driver.py tree [--full]
    python3 tools/mcp/ui_driver.py tap --key workbench-rail-projects
    python3 tools/mcp/ui_driver.py wait-for --type Scaffold
    python3 tools/mcp/ui_driver.py text --in-key pipeline-overview-available-header
    python3 tools/mcp/ui_driver.py enter-text --key search-field --text hello
    python3 tools/mcp/ui_driver.py screenshot --output .temp/mcp/shot.png
    python3 tools/mcp/ui_driver.py pan --key editor-node-<uuid> --dx 0 --dy -300
    python3 tools/mcp/ui_driver.py scroll-into-view --key available-<pipeline-id> [--within-key LIST_KEY]

`scroll-into-view` also reaches rows of a lazily-built list that are not
mounted yet (see `McpUiDriver.scroll_into_view`); a key that matches nothing
still fails with a bounded, explicit error.
"""

from __future__ import annotations

import argparse
import base64
import json
import re
import subprocess
import sys
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
MCP_CONFIG = REPO_ROOT / ".mcp.json"
MCP_SERVER_NAME = "dart"
PROTOCOL_VERSION = "2024-11-05"
DEFAULT_COMMAND_TIMEOUT_MS = 10000
JSONRPC_METHOD_NOT_FOUND = -32601

WIDGET_KEY_PATTERN = re.compile(r"-\[<'([^']+)'>\]")

# scroll_into_view tuning. The step stays below one viewport so no row can be
# skipped past the list's cache extent between two probes.
MOUNT_PROBE_TIMEOUT_MS = 500
SCROLL_STEP_PX = 300
MAX_SCROLL_PASSES = 60
LAZY_SCROLLABLE_TYPES = frozenset(
    {"ListView", "ReorderableListView", "GridView", "CustomScrollView", "SingleChildScrollView"}
)
DTD_URI_PATTERN = re.compile(r"ws://\S+")


class UiDriverError(Exception):
    """Raised when an MCP call or a driver command fails."""


def load_server_command() -> list[str]:
    """Read the MCP server invocation for `dart` out of the repository config."""
    config = json.loads(MCP_CONFIG.read_text(encoding="utf-8"))
    servers = config.get("mcpServers", {})
    if MCP_SERVER_NAME not in servers:
        raise UiDriverError(f"No '{MCP_SERVER_NAME}' MCP server declared in {MCP_CONFIG}.")
    server = servers[MCP_SERVER_NAME]
    return [server["command"], *server.get("args", [])]


def by_key(key: str) -> dict:
    """Build a finder matching a widget by its string `ValueKey`."""
    return {"finderType": "ByValueKey", "keyValueString": key, "keyValueType": "String"}


def by_type(widget_type: str) -> dict:
    """Build a finder matching a widget by its runtime type name."""
    return {"finderType": "ByType", "type": widget_type}


def by_text(text: str) -> dict:
    """Build a finder matching a widget by its rendered text."""
    return {"finderType": "ByText", "text": text}


def by_tooltip(message: str) -> dict:
    """Build a finder matching a widget by its tooltip message."""
    return {"finderType": "ByTooltipMessage", "text": message}


def by_descendant(ancestor: dict, matching: dict, first_match_only: bool = True) -> dict:
    """Build a finder matching a descendant of `ancestor`.

    The usual reason to need this is reading text: `get_text` requires a finder
    resolving to exactly one text-bearing widget, and keys in this app are
    normally attached to the surrounding container rather than to the `Text`.
    """
    return {
        "finderType": "Descendant",
        "of": ancestor,
        "matching": matching,
        "matchRoot": "false",
        "firstMatchOnly": "true" if first_match_only else "false",
    }


class McpUiDriver:
    """An MCP session bound to one running Flutter app.

    Use as a context manager so the DTD connection and the server subprocess
    are always released, including on failure.
    """

    def __init__(self, command_timeout_ms: int = DEFAULT_COMMAND_TIMEOUT_MS) -> None:
        self._command = load_server_command()
        self._command_timeout_ms = command_timeout_ms
        self._process: subprocess.Popen | None = None
        self._request_id = 0
        self._dtd_uri: str | None = None

    def __enter__(self) -> McpUiDriver:
        self.connect()
        return self

    def __exit__(self, *_exception_details: object) -> None:
        self.close()

    @property
    def dtd_uri(self) -> str | None:
        """The DTD instance this session is connected to, if any."""
        return self._dtd_uri

    def connect(self) -> str:
        """Start the MCP server, then connect to the app's DTD instance."""
        self._process = subprocess.Popen(
            self._command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
        )
        # The declared `roots` capability is served by `_handle_server_message`;
        # the two must stay in step, since the server acts on what is declared
        # here by issuing `roots/list` as soon as initialization completes.
        self._request("initialize", {
            "protocolVersion": PROTOCOL_VERSION,
            "capabilities": {"roots": {"listChanged": True}},
            "clientInfo": {"name": "artalized-mcp-ui-driver", "version": "0.1.0"},
        })
        self._notify("notifications/initialized")

        listed = self._tool_text("dtd", {"command": "listDtdUris"})
        match = DTD_URI_PATTERN.search(listed)
        if not match:
            raise UiDriverError(
                "No Dart Tooling Daemon instance found. Launch the app first with "
                "'python3 tools/mcp/app_launcher.py launch'."
            )

        self._dtd_uri = match.group(0)
        connected = self._tool_text("dtd", {"command": "connect", "uri": self._dtd_uri})
        if "Connection succeeded" not in connected:
            raise UiDriverError(f"Could not connect to DTD at {self._dtd_uri}: {connected}")

        self._disable_frame_sync()
        return self._dtd_uri

    def _disable_frame_sync(self) -> None:
        """Turn off the driver's frame-sync gate for the rest of the session.

        With frame sync on, every finder-based command first waits for the app
        to have no transient callbacks pending. A real screen that renders any
        indefinite animation — a progress indicator on a running pipeline, for
        instance — never reaches that state, so every command would block until
        its timeout even though the widget is right there. Frame sync exists
        for `flutter drive` tests that pump their own frames; a live app driven
        from outside does not need it, and the per-command timeouts here still
        bound every wait.
        """
        self.driver("set_frame_sync", {"enabled": "false"})

    def close(self) -> None:
        """Disconnect from DTD and shut the MCP server subprocess down."""
        if self._process is None:
            return
        if self._dtd_uri:
            try:
                self._tool_text("dtd", {"command": "disconnect", "uri": self._dtd_uri})
            except UiDriverError:
                pass
            self._dtd_uri = None
        self._process.terminate()
        try:
            self._process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self._process.kill()
        self._process = None

    def widget_tree(self, summary_only: bool = True) -> str:
        """Return the app's widget tree as raw JSON text.

        `summary_only` restricts the tree to widgets created by project code,
        which is what makes the result readable; the full tree includes every
        framework wrapper.
        """
        return self._tool_text(
            "widget_inspector",
            {"command": "get_widget_tree", "summaryOnly": summary_only},
        )

    def widget_keys(self) -> list[str]:
        """Return every widget key present in the tree, on-stage or not."""
        return sorted(set(WIDGET_KEY_PATTERN.findall(self.widget_tree())))

    def visible_keys(self, timeout_ms: int = 1500) -> list[str]:
        """Return the widget keys the driver can actually reach right now.

        Offstage widgets appear in the widget tree but are not findable, so
        this probes each key and keeps only those that resolve. It is the
        honest answer to "what can I tap on this screen".
        """
        reachable = []
        for key in self.widget_keys():
            try:
                self.wait_for(by_key(key), timeout_ms=timeout_ms)
            except UiDriverError:
                continue
            reachable.append(key)
        return reachable

    def health(self) -> dict:
        """Return the driver extension's health response."""
        return self.driver("get_health")

    def wait_for(self, finder: dict, timeout_ms: int | None = None) -> dict:
        """Wait until a widget matching `finder` is on stage."""
        return self.driver("waitFor", finder, timeout_ms=timeout_ms)

    def wait_for_absent(self, finder: dict, timeout_ms: int | None = None) -> dict:
        """Wait until no widget matching `finder` is on stage."""
        return self.driver("waitForAbsent", finder, timeout_ms=timeout_ms)

    def tap(self, finder: dict, timeout_ms: int | None = None) -> dict:
        """Tap the widget matching `finder`."""
        return self.driver("tap", finder, timeout_ms=timeout_ms)

    def get_text(self, finder: dict, timeout_ms: int | None = None) -> str:
        """Return the rendered text of the widget matching `finder`."""
        result = self.driver("get_text", finder, timeout_ms=timeout_ms)
        return result.get("text", "")

    def enter_text(self, text: str, timeout_ms: int | None = None) -> dict:
        """Type `text` into the currently focused text field."""
        return self.driver("enter_text", {"text": text}, timeout_ms=timeout_ms)

    def scroll_into_view(
        self,
        finder: dict,
        alignment: str = "0.5",
        timeout_ms: int | None = None,
        scrollable: dict | None = None,
    ) -> dict:
        """Scroll until the widget matching `finder` is in view.

        Root cause this method works around: flutter_driver's `scrollIntoView`
        first resolves its finder against the *mounted* elements and only then
        calls `Scrollable.ensureVisible`. A `ListView.builder` or
        `ReorderableListView.builder` never mounts rows beyond the viewport plus
        its cache extent, so for such a row the finder never matches and the
        command waits out its whole timeout. The fix is therefore driver-side
        scrolling (the equivalent of `WidgetTester.scrollUntilVisible`), not a
        `cacheExtent` or `shrinkWrap` change in the app.

        Already-mounted targets take the fast path with no scrolling. Otherwise
        the candidate scrollable (`scrollable`, or every keyed lazy scrollable
        found in the widget tree) is dragged in fixed steps until the target
        mounts, forward first and then back, stopping at each end of the list.
        The whole search is bounded by the command timeout and a pass cap, and a
        target that never mounts raises `UiDriverError` rather than passing.
        """
        if self._is_mounted(finder):
            return self._scroll_mounted_into_view(finder, alignment, timeout_ms)

        deadline = time.monotonic() + (
            timeout_ms if timeout_ms is not None else self._command_timeout_ms
        ) / 1000
        candidates = [scrollable] if scrollable is not None else self._lazy_scrollable_finders()
        if not candidates:
            raise UiDriverError(
                f"Target {finder} is not mounted and no keyed scrollable was found "
                "to scroll; pass the list's key explicitly (--within-key)."
            )

        passes = 0
        for candidate in candidates:
            for direction in (-1, 1):
                reached_target, passes = self._scroll_until_mounted(
                    finder, candidate, direction, deadline, passes
                )
                if reached_target:
                    return self._scroll_mounted_into_view(finder, alignment, timeout_ms)
        raise UiDriverError(
            f"scroll-into-view target {finder} never mounted: scrolled "
            f"{len(candidates)} scrollable(s) {candidates} over {passes} pass(es) "
            "until the end of the list (or the time or pass limit) without "
            "finding it. The widget does not exist in the list."
        )

    def _is_mounted(self, finder: dict) -> bool:
        """Report whether `finder` currently resolves to a mounted widget."""
        try:
            self.wait_for(finder, timeout_ms=MOUNT_PROBE_TIMEOUT_MS)
        except UiDriverError:
            return False
        return True

    def _scroll_mounted_into_view(
        self, finder: dict, alignment: str, timeout_ms: int | None
    ) -> dict:
        """Issue the bare flutter_driver `scrollIntoView` for a mounted widget."""
        return self.driver(
            "scrollIntoView", {**finder, "alignment": alignment}, timeout_ms=timeout_ms
        )

    def _scroll_until_mounted(
        self,
        finder: dict,
        scrollable: dict,
        direction: int,
        deadline: float,
        passes: int,
    ) -> tuple[bool, int]:
        """Drag `scrollable` one direction until `finder` mounts or the list ends.

        `direction` -1 pans content upward (towards later rows). The end of the
        list is detected when a drag leaves the set of mounted widget keys
        unchanged. Returns whether the target mounted and the running pass count.
        """
        while passes < MAX_SCROLL_PASSES and time.monotonic() < deadline:
            keys_before = self.widget_keys()
            self.pan(scrollable, 0, direction * SCROLL_STEP_PX)
            passes += 1
            if self._is_mounted(finder):
                return True, passes
            if self.widget_keys() == keys_before:
                break
        return False, passes

    def _lazy_scrollable_finders(self) -> list[dict]:
        """Return finders for every keyed lazily-building scrollable, in tree order."""
        keys: list[str] = []

        def walk(node: object) -> None:
            if not isinstance(node, dict):
                return
            description = str(node.get("description", ""))
            match = WIDGET_KEY_PATTERN.search(description)
            if match and node.get("widgetRuntimeType") in LAZY_SCROLLABLE_TYPES:
                keys.append(match.group(1))
            for child in node.get("children", []) or []:
                walk(child)

        try:
            walk(json.loads(self.widget_tree()))
        except json.JSONDecodeError as error:
            raise UiDriverError("Widget tree was not valid JSON.") from error
        return [by_key(key) for key in dict.fromkeys(keys)]

    def pan(
        self,
        finder: dict,
        dx: float,
        dy: float,
        duration_ms: int = 300,
        frequency: int = 60,
        timeout_ms: int | None = None,
    ) -> dict:
        """Drag from the widget matching `finder` by (dx, dy) logical pixels.

        This is a raw pointer-drag simulation (down, a sequence of moves, up)
        against whatever is under `finder` — unlike `scroll_into_view`, it
        does not require a `Scrollable` ancestor, so it is the only way to
        pan a custom pannable surface such as the pipeline editor's DAG
        canvas (an `InteractiveViewer`, not a `Scrollable`). Use a finder on
        a stable, currently-reachable widget within the pannable surface
        (e.g. a node already on stage) as the drag's anchor point; `dx`/`dy`
        move the *view*, so a negative `dy` pans content upward into view.
        """
        return self.driver(
            "scroll",
            {
                **finder,
                "dx": str(dx),
                "dy": str(dy),
                "duration": str(duration_ms * 1000),
                "frequency": str(frequency),
            },
            timeout_ms=timeout_ms,
        )

    def screenshot(self, timeout_ms: int | None = None) -> bytes:
        """Capture the app's rendered surface as image bytes.

        Unlike every other driver command, this one comes back as an MCP image
        content block rather than a JSON text block, so it bypasses `driver()`.

        Screenshots are a supporting artifact for a human reading a report;
        they are never the assertion. Assert on the widget tree or on
        `get_text`, which say what actually rendered.
        """
        blocks = self._tool_content("flutter_driver_command", {
            "command": "screenshot",
            "timeout": str(timeout_ms if timeout_ms is not None else self._command_timeout_ms),
        })
        for block in blocks:
            if block.get("type") == "image" and block.get("data"):
                return base64.b64decode(block["data"])
        raise UiDriverError(f"Screenshot response carried no image data: {blocks}")

    def driver(
        self,
        command: str,
        arguments: dict | None = None,
        timeout_ms: int | None = None,
    ) -> dict:
        """Run one raw flutter driver command and return its response payload."""
        payload = {
            "command": command,
            "timeout": str(timeout_ms if timeout_ms is not None else self._command_timeout_ms),
            **(arguments or {}),
        }
        raw = self._tool_text("flutter_driver_command", payload)
        try:
            parsed = json.loads(raw)
        except json.JSONDecodeError as error:
            raise UiDriverError(f"Driver command '{command}' returned non-JSON: {raw}") from error

        if parsed.get("isError"):
            # A driver-side failure reports its message in "error" when the
            # command was rejected, but an exception raised inside the command
            # arrives as a stack trace in "response" instead.
            detail = parsed.get("error") or parsed.get("response")
            raise UiDriverError(
                f"Driver command '{command}' failed: {detail} (arguments: {arguments})"
            )

        response = parsed.get("response", {})
        return response if isinstance(response, dict) else {"response": response}

    def _tool_content(self, tool_name: str, arguments: dict) -> list[dict]:
        """Call an MCP tool and return its raw content blocks."""
        response = self._request("tools/call", {"name": tool_name, "arguments": arguments})
        if "error" in response:
            raise UiDriverError(f"MCP tool '{tool_name}' failed: {response['error']}")
        return response.get("result", {}).get("content", [])

    def _tool_text(self, tool_name: str, arguments: dict) -> str:
        """Call an MCP tool and flatten its text content blocks into one string."""
        blocks = self._tool_content(tool_name, arguments)
        return "\n".join(block.get("text", "") for block in blocks if "text" in block)

    def _request(self, method: str, params: dict) -> dict:
        """Send a JSON-RPC request and return the matching response."""
        self._request_id += 1
        request_id = self._request_id
        self._write({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params})
        return self._read_response(request_id)

    def _notify(self, method: str) -> None:
        """Send a JSON-RPC notification, for which no response is expected."""
        self._write({"jsonrpc": "2.0", "method": method})

    def _write(self, message: dict) -> None:
        """Write one JSON-RPC message to the server's stdin."""
        if self._process is None or self._process.stdin is None:
            raise UiDriverError("MCP server is not running.")
        self._process.stdin.write(json.dumps(message) + "\n")
        self._process.stdin.flush()

    def _read_response(self, request_id: int) -> dict:
        """Read stdout until the response for `request_id` arrives.

        The Dart MCP server interleaves notifications and its own requests with
        responses, and JSON-RPC ids are namespaced per direction: the server
        numbers its requests from an independent counter that overlaps this
        client's. Selecting a message by id alone would therefore hand back a
        server request as if it were the awaited response — surfacing later as
        an empty tool result and a misleading downstream error. Direction is
        instead read off the message shape: only a response carries no `method`.
        """
        if self._process is None or self._process.stdout is None:
            raise UiDriverError("MCP server is not running.")

        while True:
            line = self._process.stdout.readline()
            if not line:
                raise UiDriverError("MCP server closed its output unexpectedly.")
            line = line.strip()
            if not line:
                continue
            try:
                message = json.loads(line)
            except json.JSONDecodeError:
                continue
            if "method" in message:
                self._handle_server_message(message)
                continue
            if message.get("id") == request_id:
                return message

    def _handle_server_message(self, message: dict) -> None:
        """Answer a server-initiated request; drop server notifications.

        A notification carries no id and expects nothing back. A request does,
        and leaving it unanswered strands it on the server for the whole
        session — `dart mcp-server` issues `roots/list` right after
        `notifications/initialized` because this client declares the `roots`
        capability, so this is the normal path rather than an edge case.
        """
        request_id = message.get("id")
        if request_id is None:
            return

        method = message.get("method")
        if method == "roots/list":
            self._write({
                "jsonrpc": "2.0",
                "id": request_id,
                "result": {
                    "roots": [{"uri": REPO_ROOT.as_uri(), "name": REPO_ROOT.name}]
                },
            })
            return

        self._write({
            "jsonrpc": "2.0",
            "id": request_id,
            "error": {
                "code": JSONRPC_METHOD_NOT_FOUND,
                "message": f"Method '{method}' is not implemented by this client.",
            },
        })


def _finder_from_arguments(args: argparse.Namespace) -> dict:
    """Build a finder from the mutually exclusive selector arguments."""
    if args.key:
        return by_key(args.key)
    if args.type:
        return by_type(args.type)
    if args.text_finder:
        return by_text(args.text_finder)
    if args.in_key:
        return by_descendant(by_key(args.in_key), by_type("Text"))
    return by_tooltip(args.tooltip)


def _add_finder_arguments(parser: argparse.ArgumentParser) -> None:
    """Attach the mutually exclusive widget-selector arguments to a parser."""
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--key", help="match by string ValueKey")
    group.add_argument("--type", help="match by widget runtime type")
    group.add_argument("--text-finder", metavar="TEXT", help="match by rendered text")
    group.add_argument("--tooltip", help="match by tooltip message")
    group.add_argument(
        "--in-key",
        metavar="KEY",
        help="match the first Text inside the widget carrying this key",
    )


def _build_parser() -> argparse.ArgumentParser:
    """Build the command-line parser for interactive driver use."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--timeout-ms",
        type=int,
        default=DEFAULT_COMMAND_TIMEOUT_MS,
        help="per-command driver timeout in milliseconds",
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    subparsers.add_parser("health", help="check the driver extension is reachable")
    subparsers.add_parser("keys", help="list every widget key in the tree")
    subparsers.add_parser("visible-keys", help="list the widget keys the driver can reach")

    tree_parser = subparsers.add_parser("tree", help="print the widget tree")
    tree_parser.add_argument("--full", action="store_true", help="include framework widgets")

    for name, help_text in (
        ("tap", "tap a widget"),
        ("wait-for", "wait until a widget is on stage"),
        ("wait-for-absent", "wait until a widget is gone"),
        ("text", "read a widget's rendered text"),
        ("scroll-into-view", "scroll a widget into view"),
    ):
        subparser = subparsers.add_parser(name, help=help_text)
        _add_finder_arguments(subparser)
        if name == "scroll-into-view":
            subparser.add_argument(
                "--within-key",
                metavar="KEY",
                help="key of the scrollable to drag when the target is not mounted "
                "yet (default: every keyed lazy list in the widget tree)",
            )

    enter_text_parser = subparsers.add_parser("enter-text", help="type into the focused field")
    enter_text_parser.add_argument("--text", required=True, help="text to type")

    pan_parser = subparsers.add_parser(
        "pan",
        help="drag from a widget by (dx, dy) — for panning a non-Scrollable "
        "surface such as an InteractiveViewer",
    )
    _add_finder_arguments(pan_parser)
    pan_parser.add_argument(
        "--dx", type=float, default=0.0, help="horizontal drag delta in logical pixels"
    )
    pan_parser.add_argument(
        "--dy", type=float, default=0.0, help="vertical drag delta in logical pixels"
    )
    pan_parser.add_argument(
        "--duration-ms", type=int, default=300, help="drag duration in milliseconds"
    )

    screenshot_parser = subparsers.add_parser("screenshot", help="capture a PNG screenshot")
    screenshot_parser.add_argument("--output", required=True, type=Path, help="PNG output path")

    return parser


def _dispatch(driver: McpUiDriver, args: argparse.Namespace) -> str:
    """Run the requested command against a connected driver."""
    if args.command == "health":
        return json.dumps(driver.health())
    if args.command == "keys":
        return "\n".join(driver.widget_keys())
    if args.command == "visible-keys":
        return "\n".join(driver.visible_keys())
    if args.command == "tree":
        return driver.widget_tree(summary_only=not args.full)
    if args.command == "enter-text":
        return json.dumps(driver.enter_text(args.text))
    if args.command == "screenshot":
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_bytes(driver.screenshot())
        return f"Wrote {args.output}"

    finder = _finder_from_arguments(args)
    if args.command == "tap":
        return json.dumps(driver.tap(finder))
    if args.command == "wait-for":
        return json.dumps(driver.wait_for(finder))
    if args.command == "wait-for-absent":
        return json.dumps(driver.wait_for_absent(finder))
    if args.command == "text":
        return driver.get_text(finder)
    if args.command == "pan":
        return json.dumps(
            driver.pan(finder, args.dx, args.dy, duration_ms=args.duration_ms)
        )
    scrollable = by_key(args.within_key) if args.within_key else None
    return json.dumps(driver.scroll_into_view(finder, scrollable=scrollable))


def main() -> int:
    """Parse arguments, run one command against the live app, and report."""
    args = _build_parser().parse_args()
    try:
        with McpUiDriver(command_timeout_ms=args.timeout_ms) as driver:
            print(_dispatch(driver, args))
    except UiDriverError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
