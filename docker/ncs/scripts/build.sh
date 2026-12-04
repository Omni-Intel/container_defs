#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTEXT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

IMAGE_NAME="${IMAGE_NAME:-ncs}"
BASE_IMAGE="${BASE_IMAGE:-debian:13-slim}"
REGISTRY_REPO="${REGISTRY_REPO:-172.16.4.2:5000/toolchain/ncs}"
NCS_VERSION=""
NCS_REGION="${NCS_REGION:-cn}"
APT_MIRROR="${APT_MIRROR:-}"
NCS_TOOLCHAIN_BUNDLE_ID="${NCS_TOOLCHAIN_BUNDLE_ID:-}"
NCS_UID="${NCS_UID:-1000}"
NCS_GID="${NCS_GID:-1000}"
RUN_SMOKE_TEST="${RUN_SMOKE_TEST:-1}"
SMOKE_TEST_BOARD="${SMOKE_TEST_BOARD:-nrf52840dk/nrf52840}"
TAG_REGISTRY=0
EXTRA_BUILD_ARGS=()

usage() {
    cat <<'EOF'
Usage: scripts/build.sh <NCS_VERSION> [options]

Build a single-version Debian 13 Slim nRF Connect SDK Docker image (linux/amd64).
This script NEVER pushes images automatically.

Arguments:
  <NCS_VERSION>                  Official NCS version tag with leading 'v' (e.g. v3.4.1)

Options:
  --base-image <IMAGE>           Base image (default: debian:13-slim; e.g. debian:13-slim-localization)
  --region <REGION>              Nordic download region (default: cn; use 'global' or '' for default)
  --apt-mirror <URL>             Override Debian APT mirror URL (default: TUNA when region=cn)
  --bundle-id <BUNDLE_ID>        Pin/verify official Toolchain Bundle ID
  --uid <UID>                    Non-root user UID inside image (default: 1000)
  --gid <GID>                    Non-root user GID inside image (default: 1000)
  --image <NAME>                 Local image repository name (default: ncs)
  --registry-tag                 Also tag as 172.16.4.2:5000/toolchain/ncs:<NCS_VERSION>
  --smoke-board <BOARD>          Board target for build-time smoke test (default: nrf52840dk/nrf52840)
  --no-smoke-test                Skip build-time Hello World smoke test
  --no-cache                     Pass --no-cache to docker build
  -h, --help                     Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --base-image)
            BASE_IMAGE="${2:?--base-image requires a value}"
            shift 2
            ;;
        --region)
            NCS_REGION="${2:?--region requires a value}"
            shift 2
            ;;
        --apt-mirror)
            APT_MIRROR="${2:?--apt-mirror requires a value}"
            shift 2
            ;;
        --bundle-id)
            NCS_TOOLCHAIN_BUNDLE_ID="${2:?--bundle-id requires a value}"
            shift 2
            ;;
        --uid)
            NCS_UID="${2:?--uid requires a value}"
            shift 2
            ;;
        --gid)
            NCS_GID="${2:?--gid requires a value}"
            shift 2
            ;;
        --image)
            IMAGE_NAME="${2:?--image requires a value}"
            shift 2
            ;;
        --registry-tag)
            TAG_REGISTRY=1
            shift
            ;;
        --smoke-board)
            SMOKE_TEST_BOARD="${2:?--smoke-board requires a value}"
            shift 2
            ;;
        --no-smoke-test)
            RUN_SMOKE_TEST=0
            shift
            ;;
        --no-cache)
            EXTRA_BUILD_ARGS+=(--no-cache)
            shift
            ;;
        -*)
            echo "ERROR: Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
        *)
            if [ -n "${NCS_VERSION}" ]; then
                echo "ERROR: Unexpected positional argument: $1" >&2
                usage >&2
                exit 1
            fi
            NCS_VERSION="$1"
            shift
            ;;
    esac
done

if [ -z "${NCS_VERSION}" ]; then
    echo "ERROR: NCS_VERSION is required (e.g. ./scripts/build.sh v3.4.1)." >&2
    usage >&2
    exit 1
fi

if [[ ! "${NCS_VERSION}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+([-.][A-Za-z0-9.]+)?$ ]]; then
    echo "ERROR: NCS_VERSION must include leading 'v' (e.g. v3.4.1), got: '${NCS_VERSION}'." >&2
    exit 1
fi

LOCAL_TAG="${IMAGE_NAME}:${NCS_VERSION}"
REGISTRY_TAG="${REGISTRY_REPO}:${NCS_VERSION}"

BUILD_CMD=(
    docker build
    --platform linux/amd64
    --build-arg "BASE_IMAGE=${BASE_IMAGE}"
    --build-arg "NCS_VERSION=${NCS_VERSION}"
    --build-arg "NCS_REGION=${NCS_REGION}"
    --build-arg "APT_MIRROR=${APT_MIRROR}"
    --build-arg "NCS_TOOLCHAIN_BUNDLE_ID=${NCS_TOOLCHAIN_BUNDLE_ID}"
    --build-arg "NCS_UID=${NCS_UID}"
    --build-arg "NCS_GID=${NCS_GID}"
    --build-arg "RUN_SMOKE_TEST=${RUN_SMOKE_TEST}"
    --build-arg "SMOKE_TEST_BOARD=${SMOKE_TEST_BOARD}"
    -t "${LOCAL_TAG}"
)

if [ "${TAG_REGISTRY}" -eq 1 ]; then
    BUILD_CMD+=(-t "${REGISTRY_TAG}")
fi

# Forward standard proxy variables if present in caller environment (not persisted in image).
for proxy_var in HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy; do
    if [ -n "${!proxy_var:-}" ]; then
        BUILD_CMD+=(--build-arg "${proxy_var}=${!proxy_var}")
    fi
done

if [ "${#EXTRA_BUILD_ARGS[@]}" -gt 0 ]; then
    BUILD_CMD+=("${EXTRA_BUILD_ARGS[@]}")
fi

BUILD_CMD+=("${CONTEXT_DIR}")

echo "Building ${LOCAL_TAG} (linux/amd64, region=${NCS_REGION:-global})..."
export DOCKER_BUILDKIT=1
start_ts="$(date +%s)"
"${BUILD_CMD[@]}"
end_ts="$(date +%s)"
elapsed="$((end_ts - start_ts))"

image_id="$(docker image inspect --format '{{.Id}}' "${LOCAL_TAG}")"
image_size="$(docker image inspect --format '{{.Size}}' "${LOCAL_TAG}")"

echo ""
echo "Build succeeded in ${elapsed}s."
echo "  Image:      ${LOCAL_TAG}"
echo "  Image ID:   ${image_id}"
echo "  Size bytes: ${image_size}"
echo ""
echo "To tag and push to internal registry (manual step only):"
echo "  docker tag ${LOCAL_TAG} ${REGISTRY_TAG}"
echo "  docker push ${REGISTRY_TAG}"
