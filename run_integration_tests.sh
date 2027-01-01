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
# Flutter UI end-to-end (integration_test) runner.
#
# Runs every integration_test/*_test.dart file in its own `flutter test`
# invocation on the Linux desktop, under a headless Xvfb display.
#
# Why this shape (both matter for a green, repeatable run):
#   - Xvfb: the Linux/GTK embedder otherwise leaks stray host key events into
#     the live test window (a synthesized "Alt" KeyUp), which trips Flutter's
#     HardwareKeyboard assertion and flakily fails whatever test is current.
#     A headless display isolates the window from the host.
#   - Per-file invocation: running several files in one `flutter test ... -d
#     linux` call fails to restart the desktop app between files ("Unable to
#     start the app on the device"), cascading the rest to load errors. A fresh
#     invocation per file avoids that and contains any single-file crash.
#   - all_test.dart (the aggregator) is skipped on purpose: it runs every file
#     in one isolate, so one crash cascades. Per-file isolation supersedes it.
#
# Real-server scenarios (those using helpers/server_check.dart) skip gracefully
# when no server is reachable; the rest drive the app against in-process fakes.
#
# Usage:
#   ./run_integration_tests.sh [test_file ...]
#
# With no arguments, runs all integration_test/*_test.dart files (except the
# all_test.dart aggregator). Pass one or more file paths to run only those.

set -u

cd "$(dirname "${BASH_SOURCE[0]}")"

if ! command -v xvfb-run >/dev/null 2>&1; then
    echo "ERROR: xvfb-run not found. Install it (e.g. 'sudo apt-get install xvfb')." >&2
    exit 1
fi

ENV_FILE="${HOME}/.artalized/dev.env.json"
[ -f "$ENV_FILE" ] || ENV_FILE="dev.env.json"
# The file is handed over, not the secret: a command line can be read by other users.
defines=()
[ ! -f "$ENV_FILE" ] || defines=(--dart-define-from-file="$ENV_FILE")

# Build the file list: explicit args, or every *_test.dart minus the aggregator.
files=()
if [ "$#" -gt 0 ]; then
    files=("$@")
else
    for f in integration_test/*_test.dart; do
        [ "$(basename "$f")" = "all_test.dart" ] && continue
        files+=("$f")
    done
fi

failed=()
for f in "${files[@]}"; do
    echo ""
    echo "===== ${f} ====="
    if LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a -s "-screen 0 1280x1024x24" \
        flutter test "$f" -d linux "${defines[@]}"; then
        :
    else
        failed+=("$f")
    fi
done

echo ""
echo "================================================================"
if [ "${#failed[@]}" -eq 0 ]; then
    echo "All ${#files[@]} integration test file(s) passed."
    exit 0
fi
echo "FAILED (${#failed[@]} of ${#files[@]}):"
printf '  %s\n' "${failed[@]}"
exit 1
