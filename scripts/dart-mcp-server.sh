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
# Launch the Dart MCP server with a memory cap where the platform supports one.
#
# Why this wrapper exists: `dart mcp-server` is cheap (~25 MB), but it spawns a
# private `dart language-server` per MCP client, and that analysis server sizes
# its heap against available RAM rather than against the project. Measured on a
# 62 GB machine: 10-14 GB per server, growing ~1.3 GB/min, sharing nothing
# between clients. Each concurrent Claude Code session in this repo starts one,
# so five sessions consumed ~54 GB and the machine OOMed, taking the editor with
# it. The Dart VM offers no way in: `--old_gen_heap_size` works only on the
# command line, `DART_VM_OPTIONS` is ignored, and the LSP is spawned internally
# by an absolute SDK path we do not control.
#
# The lever that does work is the cgroup: a child inherits its parent's cgroup,
# so capping this process also caps the language server it spawns. Verified: a
# grandchild peaked at 512 MB under a 512 MB cap vs 1959 MB uncapped, and still
# ran to completion.
#
# Platforms without systemd (macOS, Windows, containers, no user D-Bus session)
# fall back to running the server uncapped -- identical to the previous
# behaviour, so this wrapper is never worse than not having it.
#
# MemoryHigh alone is not enough on a machine with swap. Reclaim under the soft
# cap does not shrink the Dart heap -- it pages the excess out. Measured after
# six hours with six servers: each sat at exactly 3 GB resident plus 4.5-5.5 GB
# in swap, 32 GB of swap completely full, ~100 MB/s paged in and out without
# pause, load average 22 on an otherwise idle laptop. MemorySwapMax bounds that.
#
# But do not set it tight. With a 1 GB allowance the servers had nowhere to
# reclaim to, so the kernel throttled them instead -- and throttling is memory
# *pressure* (PSI). systemd-oomd watches pressure on the whole user slice, saw
# 50-84% for >20 s while RAM was two-thirds free, and killed cgroups until it
# calmed down: four language servers and then an entire VS Code window with
# 103 processes. The default below sits just above the observed swap plateau,
# so a normal server never throttles and only a true runaway is contained.
#
# Tuning, all optional:
#   DART_MCP_MEMORY_HIGH   soft cap; throttle + reclaim, no kill (default 3G)
#   DART_MCP_MEMORY_MAX    hard backstop; SIGKILLs a true runaway (default 8G)
#   DART_MCP_SWAP_MAX      swap allowance for the scope (default 6G)
#   DART_MCP_NO_CAP=1      skip the cap entirely
#
# Prefer raising MemoryHigh over MemoryMax if analysis feels slow: the Dart VM
# ignores cgroup limits when sizing its heap, so MemoryMax can only kill, while
# MemoryHigh applies back-pressure the VM survives. Lowering the swap allowance
# to stop paging trades it for throttling, which is what makes oomd kill things.
#
# CRITICAL: stdout carries the MCP JSON-RPC stream. Nothing in this script may
# write to it -- hence `--quiet` and the redirects below.

set -euo pipefail

readonly MEMORY_HIGH="${DART_MCP_MEMORY_HIGH:-3G}"
readonly MEMORY_MAX="${DART_MCP_MEMORY_MAX:-8G}"
readonly SWAP_MAX="${DART_MCP_SWAP_MAX:-6G}"

if ! command -v dart >/dev/null 2>&1; then
    echo "dart-mcp-server.sh: 'dart' not found on PATH" >&2
    exit 127
fi

# Cap only when systemd is actually usable: the binary exists, we booted under
# systemd, and a throwaway scope really starts (a user manager without a D-Bus
# session will fail here). Probing beats exec'ing into a launch failure that
# would look to the client like a dead MCP server.
if [[ -z "${DART_MCP_NO_CAP:-}" ]] \
    && command -v systemd-run >/dev/null 2>&1 \
    && [[ -d /run/systemd/system ]] \
    && systemd-run --user --scope --quiet --collect true >/dev/null 2>&1; then
    exec systemd-run --user --scope --quiet --collect \
        --property="MemoryHigh=${MEMORY_HIGH}" \
        --property="MemoryMax=${MEMORY_MAX}" \
        --property="MemorySwapMax=${SWAP_MAX}" \
        --setenv=PATH \
        dart mcp-server "$@"
fi

exec dart mcp-server "$@"
