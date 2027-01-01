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
# Install the Linux Flutter client for the current user so it appears in the desktop
# environment's all-apps menu. Builds the release bundle from this checkout and installs it
# outside the checkout (a later build overwrites build/) with the bundle's own
# install-version.sh: each version has its own directory, and the icon and per-user .desktop
# entry point at a launcher that goes back to the previous version when a new one does not
# start. An installation made before there were version directories is moved over. The client's
# own updater installs into the same place (linux/launcher/install-version.sh).
#
# Re-run after pulling client changes: the installed copy is a snapshot of the checkout it
# was built from, not a link to it.
#
# The build needs the Google OAuth client secret, or the client's sign-in screen reports a
# misconfigured build. It is read from ~/.artalized/dev.env.json, falling back to
# dev.env.json in this checkout (see dev.env.json.example). The file is
# handed to Flutter with --dart-define-from-file, so the value never appears on a command
# line, and this script never prints it.
#
# Usage:
#   scripts/install-ui-linux.sh                  # build, install, register
#   scripts/install-ui-linux.sh --skip-build     # install the bundle already in build/
#   scripts/install-ui-linux.sh --uninstall      # remove every version, the icon and the entry
#
# Environment:
#   ARTALIZED_UI_PREFIX  where the client is installed (default: ~/.local/opt/artalized-ui)
#   XDG_DATA_HOME        base for the icon and .desktop entry (default: ~/.local/share)

set -euo pipefail

readonly APPLICATION_ID="com.artalized.artalized_ui"
readonly ICON_NAME="artalized_ui"
readonly REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly UI_DIR="${REPO_ROOT}"
readonly BUNDLE_DIR="${UI_DIR}/build/linux/x64/release/bundle"
readonly INSTALL_ROOT="${ARTALIZED_UI_PREFIX:-${HOME}/.local/opt/artalized-ui}"
readonly DATA_HOME="${XDG_DATA_HOME:-${HOME}/.local/share}"
readonly ICON_DIR="${DATA_HOME}/icons/hicolor/256x256/apps"
readonly APPLICATIONS_DIR="${DATA_HOME}/applications"
readonly DESKTOP_FILE="${APPLICATIONS_DIR}/${APPLICATION_ID}.desktop"
readonly ICON_FILE="${ICON_DIR}/${ICON_NAME}.png"
readonly SHARED_ENV_FILE="${HOME}/.artalized/dev.env.json"
readonly CHECKOUT_ENV_FILE="${UI_DIR}/dev.env.json"
readonly PLACEHOLDER_PREFIX="paste-"

fail() {
    echo "error: $*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "$1 is required but not on PATH. $2"
}

# True when the env file exists and holds a real GOOGLE_CLIENT_SECRET, not the example's
# placeholder. The value is only tested here, never printed.
env_file_supplies_secret() {
    local env_file="$1"
    [[ -f "${env_file}" ]] || return 1
    local secret
    secret="$(jq -r '.GOOGLE_CLIENT_SECRET // empty' "${env_file}" 2>/dev/null || true)"
    [[ -n "${secret}" && "${secret}" != "${PLACEHOLDER_PREFIX}"* ]]
}

# Prints the path of the first env file that supplies the secret.
resolve_env_file() {
    local candidate
    for candidate in "${SHARED_ENV_FILE}" "${CHECKOUT_ENV_FILE}"; do
        if env_file_supplies_secret "${candidate}"; then
            echo "${candidate}"
            return 0
        fi
    done
    fail "GOOGLE_CLIENT_SECRET not found. Put it in ${SHARED_ENV_FILE} (shared across worktrees) or ${CHECKOUT_ENV_FILE}; copy dev.env.json.example for the format."
}

build_bundle() {
    require_command flutter "Install the Flutter SDK and put it on PATH."
    require_command jq "It reads the Google client secret from the dev env file."
    local env_file
    env_file="$(resolve_env_file)"
    echo "Building with the Google client secret from ${env_file}."
    (cd "${UI_DIR}" && flutter build linux --release --dart-define-from-file="${env_file}")
}

install_bundle() {
    [[ -x "${BUNDLE_DIR}/${ICON_NAME}" ]] \
        || fail "no release bundle at ${BUNDLE_DIR}; run without --skip-build."
    "${BUNDLE_DIR}/share/artalized-ui/install-version.sh" "${INSTALL_ROOT}" "${BUNDLE_DIR}"
}

refresh_caches() {
    # Both tools are optional: desktops also rescan on their own, only more slowly.
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "${APPLICATIONS_DIR}"
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -f -t "${DATA_HOME}/icons/hicolor" || true
    fi
}

uninstall() {
    rm -rf "${INSTALL_ROOT}"
    rm -f "${DESKTOP_FILE}" "${ICON_FILE}"
    refresh_caches
    echo "Removed the Artalized UI from ${INSTALL_ROOT}, ${DESKTOP_FILE} and ${ICON_FILE}."
}

install_client() {
    local skip_build="$1"
    if [[ "${skip_build}" != "true" ]]; then
        build_bundle
    fi
    install_bundle
    refresh_caches
    echo "Installed the Artalized UI to ${INSTALL_ROOT}."
    echo "Launcher entry: ${DESKTOP_FILE}"
}

main() {
    local skip_build="false"
    local action="install"
    local argument
    for argument in "$@"; do
        case "${argument}" in
            --skip-build) skip_build="true" ;;
            --uninstall) action="uninstall" ;;
            -h|--help) sed -n '15,/^set -/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; return 0 ;;
            *) fail "unknown argument: ${argument}" ;;
        esac
    done

    if [[ "${action}" == "uninstall" ]]; then
        uninstall
    else
        install_client "${skip_build}"
    fi
}

main "$@"
