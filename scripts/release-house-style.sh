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
# Publish a version of the house style (house-style/tokens.json and the files generated from it) on
# artalized.com. In order, the script:
#
#   1. refuses a tag that is not vX.Y.Z, an uncommitted tree, and a version already tagged;
#   2. stages the files under dist/house-style/vX.Y.Z/ with tools/house_style.py, which refuses a
#      stale generated file and a changed token without a changelog entry;
#   3. runs scripts/check.sh --no-integration;
#   4. uploads the files to <ARTALIZED_HOUSE_STYLE_DEPLOY_ROOT>/vX.Y.Z/ over SSH/rsync, under another
#      name until they are complete, and never over an existing version;
#   5. fetches every file back over HTTPS and verifies its checksum;
#   6. creates the local annotated tag house-style-vX.Y.Z, which the next release compares with.
#
# --dry-run stops after step 2. It warns about what a real release refuses in step 1, makes no
# network call and creates no tag. No secret is read.
#
# Host and paths come from scripts/release.conf, which an environment variable overrides.
#
# Usage:
#   scripts/release-house-style.sh [--dry-run] vX.Y.Z

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"
DRY_RUN=0
TAG=""

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# What stops a real release only warns in a dry run.
refuse() {
    [ "${DRY_RUN}" -eq 1 ] || fail "$*"
    echo "WARNING: a real release refuses this: $*"
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) DRY_RUN=1 ;;
            -h | --help)
                sed -n '/^# Usage:/,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
                exit 0
                ;;
            -*) fail "unknown option $1" ;;
            *)
                [ -z "${TAG}" ] || fail "one tag only, got ${TAG} and $1"
                TAG="$1"
                ;;
        esac
        shift
    done
    [[ "${TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "tag '${TAG}' is not vX.Y.Z"
}

check_preconditions() {
    if [ -z "${ARTALIZED_DEPLOY_HOST}" ] || [ -z "${ARTALIZED_DEPLOY_USER}" ] || [ -z "${ARTALIZED_HOUSE_STYLE_DEPLOY_ROOT}" ]; then
        refuse "ARTALIZED_DEPLOY_HOST, ARTALIZED_DEPLOY_USER and ARTALIZED_HOUSE_STYLE_DEPLOY_ROOT are not all set"
    fi
    [ -z "$(git status --porcelain)" ] || refuse "uncommitted changes in the working tree"
    ! git rev-parse -q --verify "refs/tags/house-style-${TAG}" >/dev/null || refuse "tag house-style-${TAG} already exists"
}

stage() {
    local release_dir="$1" previous=() last
    rm -rf "${release_dir}"
    mkdir -p "${release_dir}"
    last="$(git tag --list 'house-style-v*' --sort=-version:refname | grep -vx "house-style-${TAG}" | head -1 || true)"
    if [ -n "${last}" ]; then
        git show "${last}:house-style/tokens.json" >"${release_dir}/previous-tokens.json"
        previous=(--previous "${release_dir}/previous-tokens.json")
    fi
    python3 tools/house_style.py package --tag "${TAG}" --output "${release_dir}/stage" "${previous[@]}"
}

upload() {
    local stage_dir="$1" remote="${ARTALIZED_DEPLOY_USER}@${ARTALIZED_DEPLOY_HOST}"
    local target="${ARTALIZED_HOUSE_STYLE_DEPLOY_ROOT}/${TAG}"
    local incoming="${ARTALIZED_HOUSE_STYLE_DEPLOY_ROOT}/.incoming-${TAG}"
    local ssh_options=(-o BatchMode=yes -o StrictHostKeyChecking=yes)
    # The host drops a login that follows quickly on another one, so every step shares one connection.
    ssh_options+=(-o ControlMaster=auto -o "ControlPath=${HOME}/.ssh/artalized-release-%C" -o ControlPersist=60)
    [ -z "${ARTALIZED_DEPLOY_SSH_KEY}" ] || ssh_options+=(-i "${ARTALIZED_DEPLOY_SSH_KEY}" -o IdentitiesOnly=yes)
    [ -z "${ARTALIZED_DEPLOY_KNOWN_HOSTS}" ] || ssh_options+=(-o "UserKnownHostsFile=${ARTALIZED_DEPLOY_KNOWN_HOSTS}")
    ssh "${ssh_options[@]}" "${remote}" "test ! -e '${target}' && mkdir -p '${incoming}'" \
        || fail "cannot prepare ${target}: it is already published, or the host is not reachable"
    rsync -a --checksum --delete -e "ssh $(printf '%q ' "${ssh_options[@]}")" "${stage_dir}/" "${remote}:${incoming}/"
    ssh "${ssh_options[@]}" "${remote}" "test ! -e '${target}' && mv '${incoming}' '${target}'"
}

verify_published() {
    local stage_dir="$1" published="$2" file
    mkdir -p "${published}"
    for file in "${stage_dir}"/*; do
        file="$(basename "${file}")"
        curl -fsS -o "${published}/${file}" "${ARTALIZED_HOUSE_STYLE_BASE_URL}/${TAG}/${file}"
    done
    (cd "${published}" && sha256sum --check --quiet "${stage_dir}/SHA256SUMS")
    cmp "${stage_dir}/SHA256SUMS" "${published}/SHA256SUMS"
}

main() {
    parse_args "$@"
    # shellcheck source=release.conf
    source "${ARTALIZED_RELEASE_CONFIG:-${SCRIPT_DIR}/release.conf}"
    cd "${REPO_ROOT}"
    local release_dir="${REPO_ROOT}/dist/house-style/${TAG}"

    check_preconditions
    stage "${release_dir}"
    echo "Upload plan:"
    echo "  ${release_dir}/stage/ -> ${ARTALIZED_DEPLOY_USER}@${ARTALIZED_DEPLOY_HOST}:${ARTALIZED_HOUSE_STYLE_DEPLOY_ROOT}/${TAG}/"
    echo "  then fetched back from ${ARTALIZED_HOUSE_STYLE_BASE_URL}/${TAG}/"
    if [ "${DRY_RUN}" -eq 1 ]; then
        echo "Dry run: nothing uploaded and no tag created."
        return
    fi

    "${SCRIPT_DIR}/check.sh" --no-integration
    upload "${release_dir}/stage"
    verify_published "${release_dir}/stage" "${release_dir}/published"
    git tag -a "house-style-${TAG}" -m "House style ${TAG}"
    echo "Released the house style ${TAG} and created the local tag house-style-${TAG}; push it."
}

main "$@"
