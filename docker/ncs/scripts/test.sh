#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:-}"
BOARD="${2:-nrf52840dk/nrf52840}"

if [ -z "${IMAGE}" ]; then
    echo "Usage: scripts/test.sh <IMAGE_REF> [BOARD_TARGET]" >&2
    echo "Example: scripts/test.sh ncs:v3.4.1 nrf52840dk/nrf52840" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
CCACHE_VOL="ncs-test-ccache-$$"
EXEC_CID=""

cleanup() {
    if [ -n "${EXEC_CID}" ]; then
        docker rm -f "${EXEC_CID}" >/dev/null 2>&1 || true
    fi
    docker volume rm -f "${CCACHE_VOL}" >/dev/null 2>&1 || true
    rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

section() {
    echo ""
    echo "============================================================"
    echo "[TEST] $1"
    echo "============================================================"
}

# 1. Image metadata, OCI labels, user & workdir checks
section "1. OCI Labels, Non-root User & Workdir"
oci_title="$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.title"}}' "${IMAGE}")"
oci_desc="$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.description"}}' "${IMAGE}")"
oci_ver="$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' "${IMAGE}")"
echo "OCI title:       ${oci_title}"
echo "OCI description: ${oci_desc}"
echo "OCI version:     ${oci_ver}"
test -n "${oci_title}"
test -n "${oci_desc}"
test -n "${oci_ver}"

docker run --rm "${IMAGE}" bash -ec '
    test "$(id -u)" -ne 0
    test "$(pwd)" = "/workspace"
    test "${NCS_VERSION}" = "'"${oci_ver}"'"
    test ! -w "${NCS_ROOT}/nrf/VERSION"
    echo "User: $(id)"
    echo "Workdir: $(pwd)"
'

# 2. Toolchain integrity check
section "2. Toolchain Integrity & Version Inspection"
docker run --rm "${IMAGE}" bash -ec '
    set -euo pipefail
    echo "NCS_VERSION=${NCS_VERSION}"
    echo "NCS_ROOT=${NCS_ROOT}"
    echo "NCS_DIR=${NCS_DIR}"
    echo "ZEPHYR_BASE=${ZEPHYR_BASE}"
    echo "ZEPHYR_SDK_INSTALL_DIR=${ZEPHYR_SDK_INSTALL_DIR:-}"
    echo "ZEPHYR_TOOLCHAIN_VARIANT=${ZEPHYR_TOOLCHAIN_VARIANT:-}"
    echo "NCS_TOOLCHAIN_BUNDLE_ID=${NCS_TOOLCHAIN_BUNDLE_ID:-}"

    west_bin="$(command -v west)"
    cmake_bin="$(command -v cmake)"
    ninja_bin="$(command -v ninja)"
    py_bin="$(command -v python3)"
    gcc_bin="$(command -v arm-zephyr-eabi-gcc)"
    ccache_bin="$(command -v ccache)"

    echo "west:    ${west_bin}"
    echo "cmake:   ${cmake_bin}"
    echo "ninja:   ${ninja_bin}"
    echo "python3: ${py_bin}"
    echo "gcc:     ${gcc_bin}"
    echo "ccache:  ${ccache_bin}"

    case "${west_bin}" in /opt/ncs/*) ;; *) echo "ERROR: west not in /opt/ncs"; exit 1 ;; esac
    case "${gcc_bin}" in /opt/ncs/*) ;; *) echo "ERROR: arm-zephyr-eabi-gcc not in /opt/ncs"; exit 1 ;; esac

    west --version
    topdir="$(west topdir)"
    echo "west topdir: ${topdir}"
    test "${topdir}" = "${NCS_ROOT}"
    west_list="$(west list)"
    printf '%s\n' "${west_list}" | head -n 20
    echo "Total west projects: $(printf '%s\n' "${west_list}" | wc -l)"
    cmake --version
    ninja --version
    python3 --version
    ccache --version
    arm-zephyr-eabi-gcc --version | head -n 1

    echo "--- NCS nrf/VERSION ---"
    cat "${NCS_ROOT}/nrf/VERSION"
    echo "--- Zephyr VERSION ---"
    cat "${ZEPHYR_BASE}/VERSION"
    echo "--- Git metadata check ---"
    git -C "${NCS_ROOT}/nrf" rev-parse HEAD
    git -C "${ZEPHYR_BASE}" rev-parse HEAD
    git -C "${NCS_ROOT}/bootloader/mcuboot" rev-parse HEAD
'

# 3. Hello World build (offline with --network none)
section "3. Offline Hello World Build (--network none)"
docker run --rm --network none "${IMAGE}" bash -ec '
    set -euo pipefail
    export CCACHE_DISABLE=1
    west build -b "'"${BOARD}"'" -p always "$ZEPHYR_BASE/samples/hello_world" -d /tmp/build-hello
    elf="$(find /tmp/build-hello -name zephyr.elf | head -n 1)"
    hex="$(find /tmp/build-hello -name zephyr.hex | head -n 1)"
    bin="$(find /tmp/build-hello -name zephyr.bin | head -n 1)"
    test -n "${elf}" && test -f "${elf}"
    test -n "${hex}" && test -f "${hex}"
    test -n "${bin}" && test -f "${bin}"
    ls -lh "${elf}" "${hex}" "${bin}"
'

# 4. ESB PTX & PRX builds (offline with --network none)
section "4. Offline ESB PTX & PRX Builds (--network none)"
docker run --rm --network none "${IMAGE}" bash -ec '
    set -euo pipefail
    export CCACHE_DISABLE=1
    for sample in esb_ptx esb_prx; do
        sample_dir="${NCS_ROOT}/nrf/samples/esb/${sample}"
        test -d "${sample_dir}"
        echo "Building ${sample} from ${sample_dir}..."
        west build -b "'"${BOARD}"'" -p always "${sample_dir}" -d "/tmp/build-${sample}"
        elf="$(find "/tmp/build-${sample}" -name zephyr.elf | head -n 1)"
        hex="$(find "/tmp/build-${sample}" -name zephyr.hex | head -n 1)"
        bin="$(find "/tmp/build-${sample}" -name zephyr.bin | head -n 1)"
        test -n "${elf}" && test -f "${elf}"
        test -n "${hex}" && test -f "${hex}"
        test -n "${bin}" && test -f "${bin}"
        ls -lh "${elf}" "${hex}" "${bin}"
    done
'

# 5. External standalone Zephyr project mounted to /workspace (offline)
section "5. External Project Bind-Mount Build (/workspace, offline)"
EXT_APP="${TMP_DIR}/ext_app"
mkdir -p "${EXT_APP}/src"
cat > "${EXT_APP}/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.20.0)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(ext_smoke_app)
target_sources(app PRIVATE src/main.c)
EOF
cat > "${EXT_APP}/prj.conf" <<'EOF'
CONFIG_SERIAL=y
CONFIG_CONSOLE=y
CONFIG_PRINTK=y
EOF
cat > "${EXT_APP}/app.overlay" <<'EOF'
/ {
    chosen {
        zephyr,console = &uart0;
    };
};
EOF
cat > "${EXT_APP}/src/main.c" <<'EOF'
#include <zephyr/kernel.h>
#include <zephyr/sys/printk.h>

int main(void)
{
    printk("External NCS workspace app OK\n");
    return 0;
}
EOF

MOUNT_SRC="${EXT_APP}"
if command -v cygpath >/dev/null 2>&1; then
    MOUNT_SRC="$(cygpath -w "${EXT_APP}")"
fi

docker run --rm --network none -v "${MOUNT_SRC}:/workspace" "${IMAGE}" \
    west build -b "${BOARD}" -p always -d /workspace/build /workspace

ext_elf="$(find "${EXT_APP}/build" -name zephyr.elf | head -n 1)"
ext_hex="$(find "${EXT_APP}/build" -name zephyr.hex | head -n 1)"
ext_bin="$(find "${EXT_APP}/build" -name zephyr.bin | head -n 1)"
test -n "${ext_elf}" && test -f "${ext_elf}"
test -n "${ext_hex}" && test -f "${ext_hex}"
test -n "${ext_bin}" && test -f "${ext_bin}"
ls -lh "${ext_elf}" "${ext_hex}" "${ext_bin}"
echo "External project artifacts verified under ${EXT_APP}/build"

# 6. Runtime compatibility matrix
section "6. Runtime Compatibility (ENTRYPOINT, Bash, Exec, Override)"
docker run --rm "${IMAGE}" west --version
docker run --rm "${IMAGE}" cmake --version
docker run --rm "${IMAGE}" bash -c 'west topdir && arm-zephyr-eabi-gcc --version | head -n 1'
docker run --rm "${IMAGE}" bash -ic 'west --version && cmake --version'
docker run --rm --entrypoint "" "${IMAGE}" west --version
docker run --rm --entrypoint "" "${IMAGE}" cmake --version
docker run --rm --entrypoint "" "${IMAGE}" bash -c 'west topdir && which arm-zephyr-eabi-gcc'

EXEC_CID="$(docker run -d --entrypoint tail "${IMAGE}" -f /dev/null)"
docker exec "${EXEC_CID}" west --version
docker exec "${EXEC_CID}" cmake --version
docker exec "${EXEC_CID}" bash -c 'west topdir && arm-zephyr-eabi-gcc --version | head -n 1'
docker rm -f "${EXEC_CID}" >/dev/null
EXEC_CID=""

# 7. Persistent CCache verification + read-only fallback
section "7. Persistent CCache Verification & Unavailable-Cache Fallback"
docker volume create "${CCACHE_VOL}" >/dev/null

docker run --rm --network none -v "${CCACHE_VOL}:/home/ncs/.cache/ccache" "${IMAGE}" bash -ec '
    set -euo pipefail
    ccache -z
    west build -b "'"${BOARD}"'" -p always "$ZEPHYR_BASE/samples/hello_world" -d /tmp/ccache-test
    echo "--- CCache stats after run 1 ---"
    ccache -s
'

docker run --rm --network none -v "${CCACHE_VOL}:/home/ncs/.cache/ccache" "${IMAGE}" bash -ec '
    set -euo pipefail
    west build -b "'"${BOARD}"'" -p always "$ZEPHYR_BASE/samples/hello_world" -d /tmp/ccache-test
    echo "--- CCache stats after run 2 ---"
    stats="$(ccache -s)"
    echo "${stats}"
    if ccache --print-stats >/dev/null 2>&1; then
        hits="$(ccache --print-stats | awk "/^(direct_cache_hit|preprocessed_cache_hit)[[:space:]]/ {sum += \$2} END {print sum+0}")"
    else
        hits="$(printf "%s\n" "${stats}" | awk "/cache hit \(direct\)|cache hit \(preprocessed\)|Hits:/ { for (i=1; i<=NF; i++) if (\$i ~ /^[0-9]+$/) { sum += \$i; break } } END { print sum+0 }")"
    fi
    echo "Total cache hits: ${hits}"
    test "${hits}" -ge 50
'

echo "Testing fallback when CCACHE_DIR is unwritable..."
docker run --rm --network none -e CCACHE_DIR=/opt/ncs/nonwritable-ccache "${IMAGE}" bash -ec '
    set -euo pipefail
    west build -b "'"${BOARD}"'" -p always "$ZEPHYR_BASE/samples/hello_world" -d /tmp/ccache-fallback
'

echo ""
echo "============================================================"
echo "ALL TESTS PASSED for ${IMAGE} (${BOARD})"
echo "============================================================"
