#!/bin/sh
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
# Starts the installed Linux client. It is installed as <root>/artalized_ui; install-version.sh
# describes the files around it.
#
# A version that has not reported a start yet is on trial: the client writes the file named by
# ARTALIZED_UI_START_REPORT after its first frame. When it exits or the time runs out before that,
# the launcher goes back to the previous version and names the failed one to it in
# ARTALIZED_UI_FAILED_VERSION. This script decides, because a version that cannot run its own code
# cannot put itself right.
#
# Environment:
#   ARTALIZED_UI_START_TIMEOUT  seconds a new version has to report its start (default: 60)

set -eu

unset ARTALIZED_UI_START_REPORT ARTALIZED_UI_FAILED_VERSION

root="$(dirname "$(readlink -f "$0")")"
start_timeout="${ARTALIZED_UI_START_TIMEOUT:-60}"

# Prints the version a link names, or nothing.
linked_version() {
    target="$(readlink "${root}/$1" || true)"
    echo "${target##*/}"
}

is_on_trial() {
    [ -f "${root}/unproven" ] && [ "$(cat "${root}/unproven")" = "$1" ]
}

# Keeps the started version and one previous version, and takes over its launcher.
accept_version() {
    [ "$(linked_version current)" = "$1" ] || return 0
    rm -f "${root}/unproven"
    previous="$(linked_version previous)"
    for directory in "${root}/versions"/*; do
        case "${directory##*/}" in
            "$1" | "${previous}") ;;
            *) rm -rf "${directory}" ;;
        esac
    done
    rm -rf "${root}"/incoming-*
    # The files of an installation made before there were version directories.
    if [ -f "${root}/lib/libapp.so" ]; then
        rm -rf "${root}/lib" "${root}/data" "${root}/share"
    fi
    if [ -f "${root}/versions/$1/share/artalized-ui/launcher.sh" ]; then
        cp "${root}/versions/$1/share/artalized-ui/launcher.sh" "${root}/launcher.new"
        chmod 755 "${root}/launcher.new"
        mv "${root}/launcher.new" "${root}/artalized_ui"
    fi
}

stop_client() {
    kill "$1" 2>/dev/null || return 0
    sleep 1
    kill -9 "$1" 2>/dev/null || true
}

# Makes the previous version current again, unless another launcher already did.
go_back() {
    if [ "$(linked_version current)" = "$1" ]; then
        rm -f "${root}/current.new"
        ln -s "versions/$2" "${root}/current.new"
        mv -T "${root}/current.new" "${root}/current"
        rm -f "${root}/unproven"
    fi
    rm -rf "${root}/versions/$1"
}

# False without another version, or when a second window of this one has reported its start.
may_go_back() {
    [ "${previous}" != "${current}" ] && [ -x "${root}/versions/${previous}/artalized_ui" ] \
        && { is_on_trial "${current}" || [ ! -x "${client}" ]; }
}

current="$(linked_version current)"
client="${root}/versions/${current}/artalized_ui"
if [ -x "${client}" ] && ! is_on_trial "${current}"; then
    exec "${client}" "$@"
fi

report_directory="$(mktemp -d)"
trap 'rm -rf "${report_directory}"' EXIT
report="${report_directory}/started"
ARTALIZED_UI_START_REPORT="${report}" "${client}" "$@" &
child=$!

# Five looks a second.
looks=$((start_timeout * 5))
while [ ! -e "${report}" ] && [ "${looks}" -gt 0 ] && kill -0 "${child}" 2>/dev/null; do
    sleep 0.2
    looks=$((looks - 1))
done

previous="$(linked_version previous)"
if [ -e "${report}" ]; then
    accept_version "${current}"
elif may_go_back; then
    echo "Artalized ${current} did not start; going back to ${previous}." >&2
    stop_client "${child}"
    go_back "${current}" "${previous}"
    rm -rf "${report_directory}"
    ARTALIZED_UI_FAILED_VERSION="${current}" exec "${root}/versions/${previous}/artalized_ui" "$@"
fi

status=0
wait "${child}" || status=$?
exit "${status}"
