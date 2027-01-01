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
# Install (or remove) the opt-in pre-push git hook that runs scripts/check.sh before every push.
# Nothing installs it automatically: a clone runs no hook until its owner runs this script.
#
# The hook passes ARTALIZED_PRE_PUSH_CHECK_ARGS to check.sh, so
# `ARTALIZED_PRE_PUSH_CHECK_ARGS=--no-integration git push` runs the quick checks only, and
# `git push --no-verify` skips the hook for one push. A pre-push hook this script did not write
# is never overwritten or removed.
#
# Usage:
#   scripts/install-hooks.sh [--uninstall]

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MARKER="# Installed by scripts/install-hooks.sh (artalized-client pre-push check)."

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

hook_path() {
    local hooks_dir
    hooks_dir="$(git -C "${REPO_ROOT}" rev-parse --git-path hooks)"
    case "${hooks_dir}" in
        /*) echo "${hooks_dir}/pre-push" ;;
        *) echo "${REPO_ROOT}/${hooks_dir}/pre-push" ;;
    esac
}

is_ours() {
    grep -qxF "${MARKER}" "$1"
}

install_hook() {
    local hook="$1"
    if [ -e "${hook}" ] && ! is_ours "${hook}"; then
        fail "${hook} exists and was not installed by this script; merge it by hand or remove it first"
    fi
    mkdir -p "$(dirname "${hook}")"
    cat >"${hook}" <<HOOK
#!/usr/bin/env bash
${MARKER}
# Runs the client's local checks before every push. Skip one push with: git push --no-verify
# Remove with: scripts/install-hooks.sh --uninstall
# shellcheck disable=SC2086 # word splitting of the optional arguments is intended
exec "\$(git rev-parse --show-toplevel)/scripts/check.sh" \${ARTALIZED_PRE_PUSH_CHECK_ARGS:-} </dev/null
HOOK
    chmod +x "${hook}"
    echo "Installed the pre-push hook at ${hook}: every push runs scripts/check.sh."
}

uninstall_hook() {
    local hook="$1"
    if [ ! -e "${hook}" ]; then
        echo "No pre-push hook installed."
        return
    fi
    is_ours "${hook}" || fail "${hook} was not installed by this script; leaving it in place"
    rm -f "${hook}"
    echo "Removed the pre-push hook at ${hook}."
}

main() {
    local hook
    hook="$(hook_path)"
    case "${1:-}" in
        "") install_hook "${hook}" ;;
        --uninstall) uninstall_hook "${hook}" ;;
        -h | --help) sed -n '/^# Usage:/,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' ;;
        *) fail "unknown argument $1 -- usage: scripts/install-hooks.sh [--uninstall]" ;;
    esac
}

main "$@"
