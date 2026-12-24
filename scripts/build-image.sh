#!/bin/bash
# Build, test and optionally publish an SRS server image. See usage() below.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=scripts/common.sh
source scripts/common.sh

usage() {
    cat <<'USAGE'
Usage: scripts/build-image.sh source|binary [TAG] [--publish] [--latest]

  source      Compile SRS from source         (tags: X.X.X.X, latest)
  binary      Package ciribob's Linux binary  (tags: ciribob-X.X.X.X, ciribob-latest)
  TAG         SRS release, e.g. 2.3.2.2 (default: latest stable release)
  --publish   Push to Docker Hub once the image passes its startup test
  --latest    Also apply the 'latest' or 'ciribob-latest' tag
USAGE
}

# Clone SRS and set BUILD_ARGS to the SDK that its global.json asks for
prepare_source() {
    rm -rf external-repo
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$SRS_TAG" \
        "https://github.com/${SRS_REPO}.git" external-repo

    local sdk
    sdk=$(jq -er .sdk.version external-repo/global.json) || die "no SDK version in the SRS global.json"
    [[ "$sdk" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected SDK version '$sdk'"
    # Some releases ask for a version that was never published (such as 10.0.0) and
    # allow a newer one, so fall back to the newest SDK of the same major.minor.
    if ! docker manifest inspect "mcr.microsoft.com/dotnet/sdk:$sdk" >/dev/null; then
        log "No image for .NET SDK $sdk, using ${sdk%.*}"
        sdk=${sdk%.*}
    fi
    log "Using .NET SDK $sdk"
    BUILD_ARGS=(--build-arg "SDK_VERSION=$sdk")
}

# Download the Linux server attached to the SRS release
prepare_binary() {
    local asset url
    # ciribob has published this file under both names
    asset=$(srs_api "releases/tags/$SRS_TAG" | jq -er '
        [.assets[].name] as $names
        | first(("SRS-Server-Commandline-Linux", "SRS-Server-Commandline")
                | select(. as $n | $names | index($n)))') \
        || die "release $SRS_TAG has no Linux server binary"
    url="https://github.com/${SRS_REPO}/releases/download/${SRS_TAG}/${asset}"
    log "Downloading $url"
    mkdir -p install-build
    curl --silent --show-error --fail --location --retry 4 --retry-all-errors --max-time 300 \
        "$url" -o install-build/SRS-Server-Commandline-Linux
}

# Start the image and wait until it accepts a connection.
# SRS first looks for a UPnP router for about 10 seconds, so its TCP port opens late.
smoke_test() {
    local container ip state result=1
    log "Testing that the image starts..."
    container=$(docker run --detach "$1")
    for _ in {1..60}; do
        state=$(docker inspect --format '{{.State.Running}}' "$container")
        [ "$state" = true ] || break
        # Use the container's own address: Docker answers on published ports even if SRS doesn't.
        ip=$(docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$container")
        if timeout 1 bash -c "exec 3<>/dev/tcp/$ip/5002" 2>/dev/null; then
            result=0
            break
        fi
        sleep 1
    done
    [ "$result" -eq 0 ] || docker logs "$container" >&2
    docker rm --force "$container" >/dev/null
    return "$result"
}

VARIANT=""
SRS_TAG=""
PUBLISH=false
LATEST=false
for arg in "$@"; do
    case "$arg" in
        --publish) PUBLISH=true ;;
        --latest) LATEST=true ;;
        -h|--help) usage; exit 0 ;;
        source|binary) VARIANT="$arg" ;;
        "") ;; # an optional workflow input that was left empty
        *)
            [ -z "$SRS_TAG" ] || die "unexpected argument '$arg'"
            validate_srs_tag "$arg" || exit 1
            SRS_TAG="$arg"
            ;;
    esac
done
[ -n "$VARIANT" ] || { usage >&2; exit 1; }
if [ -z "$SRS_TAG" ]; then
    SRS_TAG=$(latest_stable_tag) || die "could not get the latest SRS release"
fi

BUILD_ARGS=()
if [ "$VARIANT" = source ]; then
    dockerfile=Dockerfile
    prefix=""
else
    dockerfile=Dockerfile-Ciribob
    prefix="ciribob-"
fi
tags=("$IMAGE:$prefix$SRS_TAG")
if [ "$LATEST" = true ]; then
    tags+=("$IMAGE:${prefix}latest")
fi

log "Building ${tags[*]} (publish: $PUBLISH)"
"prepare_$VARIANT"
docker build --pull "${BUILD_ARGS[@]}" "${tags[@]/#/--tag=}" --file "$dockerfile" .
smoke_test "${tags[0]}" || die "the image did not start, nothing was published"
log "The image starts correctly"

if [ "$PUBLISH" = true ]; then
    for tag in "${tags[@]}"; do
        docker push "$tag"
    done
    log "Published ${tags[*]}"
fi
