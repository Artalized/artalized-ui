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
# Installs a release bundle beside the installed version and makes it the current one. The next
# start is a trial: the launcher (launcher.sh) goes back to the previous version when this one does
# not report a start. Both scripts/install-ui-linux.sh and the client's own updater use this script.
#
# Usage: install-version.sh <root> <bundle> [<running bundle>]
#
# The layout below <root>:
#   artalized_ui         the launcher; the .desktop entry points at it
#   versions/<version>/  one release bundle each, e.g. versions/0.2.0+7
#   current, previous    links to the version to start and the one to go back to
#   unproven             names the version that has not reported a start yet
#
# The previous version is <running bundle> when given, else the installed one. It is copied into
# versions/ when it is not there yet: a client started from an unpacked archive, or an installation
# made before there were version directories, whose files lie in <root> itself.

set -eu

root="$1"
bundle="$2"
running="${3:-}"
data_home="${XDG_DATA_HOME:-${HOME}/.local/share}"

application_id="com.artalized.artalized_ui"
icon="icons/hicolor/256x256/apps/artalized_ui.png"
incoming=""

# Prints a bundle's version with its build number, e.g. 0.2.0+7.
bundle_version() {
    version_file="$1/data/flutter_assets/version.json"
    name="$(sed -n 's/.*"version": *"\([0-9A-Za-z.-]*\)".*/\1/p' "${version_file}" 2>/dev/null)" || name=""
    build="$(sed -n 's/.*"build_number": *"\([0-9]*\)".*/\1/p' "${version_file}" 2>/dev/null)" || build=""
    case "${name}" in
        "" | .*) return 1 ;;
    esac
    echo "${name}${build:++${build}}"
}

# Copies a bundle to versions/<version>. It gets that name only when it is complete.
add_version() {
    mkdir "${incoming}/$2"
    for entry in "$1"/*; do
        case "${entry##*/}" in
            versions | current | previous | unproven | incoming-*) ;;
            *) cp -a "${entry}" "${incoming}/$2/" ;;
        esac
    done
    if [ -e "${root}/versions/$2" ]; then
        mv "${root}/versions/$2" "${incoming}/replaced"
    fi
    mv "${incoming}/$2" "${root}/versions/$2"
}

# Points a link at a version in one step, so there is never a moment without it.
point_link() {
    ln -s "versions/$2" "${incoming}/$1"
    mv -T "${incoming}/$1" "${root}/$1"
}

add_to_menu() {
    desktop_file="${data_home}/applications/${application_id}.desktop"
    mkdir -p "${data_home}/applications" "${data_home}/${icon%/*}"
    cp "${bundle}/share/${icon}" "${data_home}/${icon}"
    {
        grep -v -e '^Exec=' -e '^StartupWMClass=' "${bundle}/share/applications/${application_id}.desktop"
        echo "Exec=\"${root}/artalized_ui\""
        echo "StartupWMClass=${application_id}"
    } > "${incoming}/desktop"
    cp "${incoming}/desktop" "${desktop_file}"
}

new="$(bundle_version "${bundle}")" || {
    echo "error: ${bundle} is not a client release: it does not say which version it is" >&2
    exit 1
}
mkdir -p "${root}/versions"
root="$(readlink -f "${root}")"
incoming="$(mktemp -d "${root}/incoming-XXXXXX")"
trap 'rm -rf "${incoming}"' EXIT

if [ -z "${running}" ]; then
    if [ -d "${root}/current" ]; then
        running="$(readlink -f "${root}/current")"
    elif [ -f "${root}/lib/libapp.so" ]; then
        running="${root}"
    fi
fi
if [ -n "${running}" ]; then
    old="$(bundle_version "${running}")" || old="earlier"
    if [ "${old}" != "${new}" ]; then
        [ -d "${root}/versions/${old}" ] || add_version "${running}" "${old}"
        point_link previous "${old}"
    fi
fi

add_version "${bundle}" "${new}"

# An installed launcher stays: it is replaced only by a version that has started.
if [ ! -d "${root}/current" ] || [ ! -x "${root}/artalized_ui" ]; then
    cp "${bundle}/share/artalized-ui/launcher.sh" "${incoming}/launcher"
    chmod 755 "${incoming}/launcher"
    mv "${incoming}/launcher" "${root}/artalized_ui"
fi

# Written before the switch: until `current` names this version too, it means nothing.
echo "${new}" > "${root}/unproven"
point_link current "${new}"
add_to_menu
