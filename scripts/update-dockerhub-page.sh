#!/bin/bash
# Copy README.md to the Docker Hub page and set its short description.
# DOCKERHUB_TOKEN must have Read, Write & Delete access; pushing images needs less.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=scripts/common.sh
source scripts/common.sh

# Docker Hub limits: 100 bytes for this text and 25,000 for the README
readonly SHORT_DESCRIPTION="Unofficial DCS SimpleRadio Standalone (SRS) server for Linux, updated with each SRS release"

[ -n "${DOCKERHUB_USERNAME:-}" ] || die "DOCKERHUB_USERNAME is not set"
[ -n "${DOCKERHUB_TOKEN:-}" ] || die "DOCKERHUB_TOKEN is not set"
[ "$(wc -c < README.md)" -le 25000 ] || die "README.md is over Docker Hub's 25,000 byte limit"

# The credentials go through stdin and a file descriptor to keep them off the command line
session=$(jq -n '{identifier: env.DOCKERHUB_USERNAME, secret: env.DOCKERHUB_TOKEN}' \
    | curl --silent --show-error --fail --max-time 30 \
        -H "Content-Type: application/json" --data @- https://hub.docker.com/v2/auth/token \
    | jq -er .access_token) || die "could not sign in to Docker Hub"

status=$(jq -n --arg short "$SHORT_DESCRIPTION" --rawfile full README.md \
        '{description: $short, full_description: $full}' \
    | curl --silent --show-error --max-time 30 --output /dev/null --write-out '%{http_code}' \
        -X PATCH -H "Content-Type: application/json" \
        -H @<(echo "Authorization: Bearer $session") \
        --data @- "https://hub.docker.com/v2/repositories/$IMAGE") || die "could not reach Docker Hub"

case "$status" in
    200) log "Updated https://hub.docker.com/r/$IMAGE" ;;
    401|403) die "Docker Hub refused the update (HTTP $status): DOCKERHUB_TOKEN needs Read, Write & Delete access" ;;
    *) die "Docker Hub answered HTTP $status" ;;
esac
