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
"""Start and stop a no-auth server from the installed, published platform package.

The integration tests connect to this server. It is the `artalized-server` console script of
the `artalized` distribution that tools/platform_pin.py check-installed verified, run with an
isolated state directory under .temp/platform-server/ and no sign-in, so it needs no platform
checkout and no credentials. The chosen port is written to .artalized/dev.json, which the
integration tests' live_server.dart reads.

Usage:
    python3 tools/platform_server.py start [--port 8765] [--server-bin artalized-server]
    python3 tools/platform_server.py stop
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import platform_pin  # noqa: E402 - sibling module, path inserted just above

REPO_ROOT = platform_pin.REPO_ROOT
STATE_DIR = REPO_ROOT / ".temp" / "platform-server"
PID_FILE = STATE_DIR / "server.pid"
LOG_FILE = STATE_DIR / "server.log"
DEV_JSON = REPO_ROOT / ".artalized" / "dev.json"
# The server's own config anchor. An installed server that finds no dev.json under its config
# directory walks up to the nearest .artalized/ (this checkout's) and, on that first start, picks a
# random port that wins over --port; seeding its own dev.json pins the port and keeps it out of
# the checkout.
SERVER_DEV_JSON = STATE_DIR / ".artalized" / "dev.json"
STARTUP_TIMEOUT_SECONDS = 60.0


class ServerError(Exception):
    """The server could not be started or stopped."""


def _port_in_use(port: int) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        return probe.connect_ex(("127.0.0.1", port)) == 0


def _healthy(url: str) -> bool:
    try:
        with urllib.request.urlopen(f"{url}/health", timeout=2) as response:
            return response.status == 200
    except (urllib.error.URLError, OSError):
        return False


def write_server_config(port: int) -> None:
    """Seed the server's dev.json with the port, state database and workspace it must use."""
    SERVER_DEV_JSON.parent.mkdir(parents=True, exist_ok=True)
    config = {
        "port": port,
        "state_db_path": str(STATE_DIR / "state.db"),
        "workspace_path": str(STATE_DIR / "workspace"),
    }
    SERVER_DEV_JSON.write_text(json.dumps(config, indent=2) + "\n", encoding="utf-8")


def start(port: int, server_bin: str) -> str:
    """Launch the installed server in the background and wait until it serves the pinned major."""
    executable = shutil.which(server_bin)
    if executable is None:
        raise ServerError(f"{server_bin} not found on PATH -- install the pinned platform package first")
    if _port_in_use(port):
        raise ServerError(f"port {port} is already in use; pass --port with a free one")
    write_server_config(port)
    command = [
        executable,
        "--no-auth",
        "--host", "127.0.0.1",
        "--port", str(port),
        "--config-dir", str(STATE_DIR),
        "--db", str(STATE_DIR / "state.db"),
    ]
    with LOG_FILE.open("w", encoding="utf-8") as log:
        process = subprocess.Popen(command, cwd=STATE_DIR, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
    PID_FILE.write_text(str(process.pid), encoding="utf-8")
    url = f"http://127.0.0.1:{port}"
    deadline = time.monotonic() + STARTUP_TIMEOUT_SECONDS
    while not _healthy(url):
        if process.poll() is not None or time.monotonic() > deadline:
            stop()
            raise ServerError(f"the server did not become healthy at {url}; see {LOG_FILE}")
        time.sleep(0.5)
    DEV_JSON.parent.mkdir(parents=True, exist_ok=True)
    DEV_JSON.write_text(json.dumps({"port": port}) + "\n", encoding="utf-8")
    return platform_pin.check_server(platform_pin.load_pin(), url)


def stop() -> str:
    """Stop a server this script started; a no-op when none is recorded."""
    if not PID_FILE.is_file():
        return "no platform server recorded"
    pid = int(PID_FILE.read_text(encoding="utf-8").strip())
    try:
        os.killpg(pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    PID_FILE.unlink()
    DEV_JSON.unlink(missing_ok=True)
    return f"stopped platform server (pid {pid})"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    start_parser = commands.add_parser("start")
    start_parser.add_argument("--port", type=int, default=8765)
    start_parser.add_argument("--server-bin", default="artalized-server")
    commands.add_parser("stop")
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    try:
        print(start(args.port, args.server_bin) if args.command == "start" else stop())
    except (ServerError, platform_pin.PinError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
