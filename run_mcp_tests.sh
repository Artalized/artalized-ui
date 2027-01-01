#!/usr/bin/env bash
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
#
# MCP-driven runtime UI verification runner — the third UI test surface,
# alongside run_integration_tests.sh (compiled regression suite) and
# run_scenario_tests.sh (scenario-driven e2e). It launches the driver-enabled
# app headless, drives it over MCP, and asserts the rendered result.
#
# This is a thin sibling-facing entry point; the check itself lives in
# tools/mcp/verify_ui_drive.py. See doc/test.md for how the three relate.
#
# "MCP" here means the Flutter CLIENT's MCP channel (dart mcp-server driving the
# running app). It is unrelated to the Artalized SERVER's MCP tool surface, which
# is covered by the platform repository's own server tests.
#
#
# --target demo (the default) is hermetic and needs nothing running.
# --target server asserts the real-server variant and needs a reachable server
# running in no-auth mode ('python3 tools/platform_server.py start'); when the
# reachable server is absent or authenticates connections, it skips and exits 0,
# matching the scenario_*_test.dart convention.
#
# Usage:
#   ./run_mcp_tests.sh [--target demo|server] [--keep-app]

set -eu

cd "$(dirname "${BASH_SOURCE[0]}")"

exec python3 tools/mcp/verify_ui_drive.py "$@"
