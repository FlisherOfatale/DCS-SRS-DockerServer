#!/bin/bash
# Find the current SRS releases and trigger a build for each image missing from Docker Hub.
# Without PAT_REPO_DISPATCH and GITHUB_REPOSITORY it only prints what it would trigger.
# FORCE_REBUILD=true rebuilds the latest stable images even if they exist.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=scripts/common.sh
source scripts/common.sh

# Returns 0 if the tag exists and 1 if Docker Hub says it doesn't.
# Any other answer stops the script, so that an outage is not taken for a missing tag.
dockerhub_tag_exists() {
    local status
    status=$(curl --silent --show-error --location --retry 4 --retry-all-errors --max-time 30 \
        --output /dev/null --write-out '%{http_code}' \
        "https://hub.docker.com/v2/repositories/${IMAGE}/tags/$1/") || die "could not reach Docker Hub"
    case "$status" in
        200) return 0 ;;
        404) return 1 ;;
        *) die "Docker Hub answered HTTP $status for tag $1" ;;
    esac
}

trigger_build() {
    local event="$1" srs_tag="$2" tag_latest="$3" payload
    if [ -z "${PAT_REPO_DISPATCH:-}" ] || [ -z "${GITHUB_REPOSITORY:-}" ]; then
        log "  [dry run] would trigger $event for $srs_tag (latest: $tag_latest)"
        return 0
    fi
    payload=$(jq -n --arg event "$event" --arg tag "$srs_tag" --arg latest "$tag_latest" \
        '{event_type: $event, client_payload: {srs_tag: $tag, tag_latest: $latest}}')
    curl --silent --show-error --fail-with-body --max-time 30 -X POST \
        -H "Accept: application/vnd.github+json" \
        -H "Authorization: Bearer $PAT_REPO_DISPATCH" \
        "https://api.github.com/repos/$GITHUB_REPOSITORY/dispatches" -d "$payload" >&2 \
        || die "could not trigger $event (has PAT_REPO_DISPATCH expired?)"
    log "  triggered $event for $srs_tag (latest: $tag_latest)"
}

# check_image DOCKER_TAG EVENT SRS_TAG TAG_LATEST FORCE
check_image() {
    if [ "$5" = true ]; then
        log "$1: rebuild requested"
    elif dockerhub_tag_exists "$1"; then
        log "$1: already published"
        return 0
    else
        log "$1: missing"
    fi
    trigger_build "$2" "$3" "$4"
}

check_release() {
    check_image "ciribob-$1" ciribob-binary-to-dockerhub "$1" "$2" "$3"
    check_image "$1" clean-build-to-dockerhub "$1" "$2" "$3"
}

if [ -n "${GITHUB_ACTIONS:-}" ] && [ -z "${PAT_REPO_DISPATCH:-}" ]; then
    die "the PAT_REPO_DISPATCH secret is not set"
fi

stable=$(latest_stable_tag) || die "could not get the latest stable SRS release"
newest=$(srs_api "releases?per_page=1" | jq -er '.[0].tag_name') || die "could not get the newest SRS release"
validate_srs_tag "$newest" || exit 1

log "Latest stable SRS release: $stable"
check_release "$stable" true "${FORCE_REBUILD:-false}"

# A newer pre-release gets its own tags but never becomes 'latest'
if [ "$newest" != "$stable" ] && [ "$(printf '%s\n' "$stable" "$newest" | sort -V | tail -1)" = "$newest" ]; then
    log "Newer pre-release: $newest"
    check_release "$newest" false false
fi
