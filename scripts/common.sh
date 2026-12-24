#!/bin/bash
# Shared by the other scripts. Source it, don't run it.

readonly SRS_REPO="ciribob/DCS-SimpleRadioStandalone"
# shellcheck disable=SC2034 # used by the scripts that source this file
readonly IMAGE="${DOCKERHUB_USERNAME:-flisher}/dcs-srs-server"

log() { echo "$*" >&2; }
die() { log "Error: $*"; exit 1; }

# SRS versions have four numeric parts, e.g. 2.3.2.2 or 2.3.10.0
validate_srs_tag() {
    [[ "$1" =~ ^[0-9]{1,5}(\.[0-9]{1,5}){3}$ ]] && return 0
    log "Error: invalid SRS tag '$1' (expected four numbers, e.g. 2.3.2.2)"
    return 1
}

# GET an SRS repository path from the GitHub API.
# A token avoids the low rate limit that anonymous requests share on GitHub's runners.
srs_api() {
    local auth=()
    [ -n "${GITHUB_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
    curl --silent --show-error --fail --location --retry 4 --retry-all-errors --max-time 30 \
        -H "Accept: application/vnd.github+json" "${auth[@]}" \
        "https://api.github.com/repos/${SRS_REPO}/$1"
}

# Newest release that is not a pre-release
latest_stable_tag() {
    local tag
    tag=$(srs_api releases/latest | jq -er .tag_name) || return 1
    validate_srs_tag "$tag" || return 1
    echo "$tag"
}
