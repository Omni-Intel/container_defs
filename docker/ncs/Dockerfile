ARG BASE_IMAGE=debian:13-slim

FROM ${BASE_IMAGE} AS base

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG NCS_VERSION
ARG NCS_REGION=cn
ARG APT_MIRROR=""
ARG NCS_TOOLCHAIN_BUNDLE_ID=""
ARG NCS_USER=ncs
ARG NCS_UID=1000
ARG NCS_GID=1000
ARG NRFUTIL_URL="https://files.nordicsemi.com/artifactory/swtools/external/nrfutil/executables/x86_64-unknown-linux-gnu/nrfutil"
ARG NRFUTIL_SHA256=""
ARG RUN_SMOKE_TEST=1
ARG SMOKE_TEST_BOARD="nrf52840dk/nrf52840"

LABEL org.opencontainers.image.title="nRF Connect SDK Toolchain" \
      org.opencontainers.image.description="Debian 13 Slim based nRF Connect SDK (${NCS_VERSION}) toolchain image for headless firmware builds and CI/CD" \
      org.opencontainers.image.version="${NCS_VERSION}" \
      org.opencontainers.image.base.name="${BASE_IMAGE}"

ENV TZ=Asia/Shanghai \
    DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    NCS_VERSION="${NCS_VERSION}" \
    NCS_DIR="/opt/ncs" \
    NCS_ROOT="/opt/ncs/${NCS_VERSION}" \
    ZEPHYR_BASE="/opt/ncs/${NCS_VERSION}/zephyr" \
    BASH_ENV="/opt/ncs/env.sh" \
    ENV="/opt/ncs/env.sh" \
    CCACHE_DIR="/home/${NCS_USER}/.cache/ccache" \
    PATH="/opt/ncs/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# 1. Validate required build arguments and target architecture.
RUN set -eux; \
    if [ -z "${NCS_VERSION}" ]; then \
        echo "ERROR: Build arg NCS_VERSION is required (e.g. --build-arg NCS_VERSION=v3.4.1)." >&2; \
        exit 1; \
    fi; \
    case "${NCS_VERSION}" in \
        v[0-9]*.[0-9]*.[0-9]*) ;; \
        *) \
            echo "ERROR: NCS_VERSION must include the official leading 'v' prefix (e.g. v3.4.1), got: '${NCS_VERSION}'." >&2; \
            exit 1; \
            ;; \
    esac; \
    arch="$(uname -m)"; \
    if [ "${arch}" != "x86_64" ]; then \
        echo "ERROR: Unsupported architecture '${arch}'. Build with --platform linux/amd64." >&2; \
        exit 1; \
    fi

# 2. Configure Debian 13 APT mirror (aligned with docker/debian/13/Dockerfile.13-slim-localization)
#    and install minimal required runtime/build support packages.
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    set -eux; \
    rm -f /etc/apt/apt.conf.d/docker-clean; \
    mirror="${APT_MIRROR}"; \
    if [ -z "${mirror}" ] && [ "${NCS_REGION}" = "cn" ]; then \
        mirror="https://mirrors.tuna.tsinghua.edu.cn/debian"; \
    fi; \
    if [ -n "${mirror}" ] && [ -f /etc/apt/sources.list.d/debian.sources ] && ! grep -qF "${mirror}" /etc/apt/sources.list.d/debian.sources; then \
        apt-get update -qq; \
        apt-get install -qq -y --no-install-recommends apt-transport-https ca-certificates; \
        cp /etc/apt/sources.list.d/debian.sources /etc/apt/sources.list.d/debian.sources.bak; \
        printf '%s\n' \
            'Types: deb' \
            "URIs: ${mirror}" \
            'Suites: trixie trixie-updates trixie-backports' \
            'Components: main contrib non-free non-free-firmware' \
            'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
            '' \
            'Types: deb' \
            'URIs: https://security.debian.org/debian-security' \
            'Suites: trixie-security' \
            'Components: main contrib non-free non-free-firmware' \
            'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
            > /etc/apt/sources.list.d/debian.sources; \
    fi; \
    apt-get update -qq; \
    apt-get install -qq -y --no-install-recommends \
        bash \
        bzip2 \
        ca-certificates \
        ccache \
        curl \
        diffutils \
        file \
        findutils \
        git \
        git-lfs \
        gzip \
        patch \
        procps \
        tar \
        unzip \
        xz-utils \
    ; \
    git lfs install --system; \
    git config --system --add safe.directory '*'

# 3. Create non-root user and workspace/SDK directories, handling existing UID/GID cleanly.
RUN set -eux; \
    existing_group="$(getent group "${NCS_GID}" | cut -d: -f1 || true)"; \
    if [ -n "${existing_group}" ]; then \
        if [ "${existing_group}" != "${NCS_USER}" ]; then \
            groupmod -n "${NCS_USER}" "${existing_group}"; \
        fi; \
    elif ! getent group "${NCS_USER}" >/dev/null 2>&1; then \
        groupadd --gid "${NCS_GID}" "${NCS_USER}"; \
    fi; \
    existing_user="$(getent passwd "${NCS_UID}" | cut -d: -f1 || true)"; \
    if [ -n "${existing_user}" ]; then \
        if [ "${existing_user}" != "${NCS_USER}" ]; then \
            usermod -l "${NCS_USER}" -d "/home/${NCS_USER}" -m -g "${NCS_GID}" -s /bin/bash "${existing_user}"; \
        else \
            usermod -g "${NCS_GID}" -s /bin/bash "${NCS_USER}"; \
        fi; \
    else \
        useradd --uid "${NCS_UID}" --gid "${NCS_GID}" --create-home --home-dir "/home/${NCS_USER}" --shell /bin/bash "${NCS_USER}"; \
    fi; \
    mkdir -p /opt/ncs /opt/ncs/tools /opt/ncs/bin /workspace "/home/${NCS_USER}/.cache/ccache"; \
    chown -R "${NCS_UID}:${NCS_GID}" /workspace "/home/${NCS_USER}"

# ============================================================================
# Installer stage: download official nrfutil, NCS SDK, and matching toolchain,
# export official environment, and partition /opt/ncs into balanced layers
# so registry push/pull never hits single-blob commit timeouts.
# ============================================================================
FROM base AS installer

ARG NCS_VERSION
ARG NCS_REGION=cn
ARG NCS_TOOLCHAIN_BUNDLE_ID=""
ARG NRFUTIL_URL="https://files.nordicsemi.com/artifactory/swtools/external/nrfutil/executables/x86_64-unknown-linux-gnu/nrfutil"
ARG NRFUTIL_SHA256=""

RUN set -eux; \
    retry() { \
        local attempts="$1"; shift; \
        local delay="$1"; shift; \
        local n=1; \
        until "$@"; do \
            if [ "${n}" -ge "${attempts}" ]; then \
                echo "ERROR: Command failed after ${attempts} attempts: $*" >&2; \
                return 1; \
            fi; \
            echo "WARN: Attempt ${n}/${attempts} failed, retrying in ${delay}s: $*" >&2; \
            sleep "${delay}"; \
            n=$((n + 1)); \
        done; \
    }; \
    \
    # 4a. Download official nrfutil binary with TLS verification and SHA256 integrity check.
    headers_file="/tmp/nrfutil.headers"; \
    curl --fail --show-error --location \
        --retry 5 --retry-delay 5 --retry-all-errors \
        --dump-header "${headers_file}" \
        --output /opt/ncs/tools/nrfutil \
        "${NRFUTIL_URL}"; \
    header_sha256="$(awk 'BEGIN{IGNORECASE=1} /^X-Checksum-Sha256:/ {gsub(/\r/, "", $2); print tolower($2)}' "${headers_file}" | tail -n 1)"; \
    expected_sha256="${NRFUTIL_SHA256:-${header_sha256}}"; \
    if [ -n "${NRFUTIL_SHA256}" ] && [ -n "${header_sha256}" ] && [ "$(echo "${NRFUTIL_SHA256}" | tr '[:upper:]' '[:lower:]')" != "${header_sha256}" ]; then \
        echo "ERROR: Pinned NRFUTIL_SHA256 (${NRFUTIL_SHA256}) does not match server X-Checksum-Sha256 (${header_sha256})." >&2; \
        exit 1; \
    fi; \
    if [ -n "${expected_sha256}" ]; then \
        echo "${expected_sha256}  /opt/ncs/tools/nrfutil" | sha256sum -c -; \
    else \
        echo "WARN: Server did not provide X-Checksum-Sha256 header and NRFUTIL_SHA256 was not set." >&2; \
    fi; \
    rm -f "${headers_file}"; \
    chmod 0755 /opt/ncs/tools/nrfutil; \
    \
    # 4b. Install sdk-manager and requested NCS version + matching official toolchain.
    export NRFUTIL_HOME="/opt/ncs/nrfutil-home"; \
    mkdir -p "${NRFUTIL_HOME}"; \
    /opt/ncs/tools/nrfutil --version; \
    retry 3 10 /opt/ncs/tools/nrfutil --log-output=stdout install sdk-manager; \
    /opt/ncs/tools/nrfutil --log-output=stdout sdk-manager config install-dir set /opt/ncs; \
    install_args=(sdk-manager install "${NCS_VERSION}" --install-dir /opt/ncs); \
    if [ -n "${NCS_REGION}" ] && [ "${NCS_REGION}" != "global" ]; then \
        install_args+=(--region "${NCS_REGION}"); \
    fi; \
    retry 3 15 /opt/ncs/tools/nrfutil --log-output=stdout "${install_args[@]}"; \
    \
    # 4c. Verify SDK workspace and official Toolchain Bundle ID (never guess paths).
    test -d "/opt/ncs/${NCS_VERSION}/zephyr"; \
    test -d "/opt/ncs/${NCS_VERSION}/nrf"; \
    test -d "/opt/ncs/${NCS_VERSION}/.west"; \
    toolchain_path="$(/opt/ncs/tools/nrfutil sdk-manager toolchain list --install-dir /opt/ncs | awk -v ver="${NCS_VERSION}" '$1 == ver {print $2; exit}')"; \
    if [ -z "${toolchain_path}" ] || [ ! -d "${toolchain_path}" ]; then \
        echo "ERROR: Failed to locate official toolchain directory for NCS ${NCS_VERSION}." >&2; \
        /opt/ncs/tools/nrfutil sdk-manager toolchain list --install-dir /opt/ncs >&2 || true; \
        exit 1; \
    fi; \
    bundle_id="$(basename "${toolchain_path}")"; \
    echo "Discovered official Toolchain Bundle ID: ${bundle_id} (${toolchain_path})"; \
    if [ -n "${NCS_TOOLCHAIN_BUNDLE_ID}" ] && [ "${bundle_id}" != "${NCS_TOOLCHAIN_BUNDLE_ID}" ]; then \
        echo "ERROR: Installed Toolchain Bundle ID '${bundle_id}' does not match pinned NCS_TOOLCHAIN_BUNDLE_ID '${NCS_TOOLCHAIN_BUNDLE_ID}'." >&2; \
        exit 1; \
    fi; \
    ln -sfn "${toolchain_path}" /opt/ncs/toolchain; \
    \
    # 4d. Export official toolchain environment via Nordic CLI and persist to /opt/ncs/env.sh.
    raw_env="/tmp/ncs-toolchain-env.sh"; \
    /opt/ncs/tools/nrfutil --log-output=stdout sdk-manager toolchain env \
        --as-script sh \
        --ncs-version "${NCS_VERSION}" \
        --install-dir /opt/ncs > "${raw_env}"; \
    test -s "${raw_env}"; \
    { \
        echo '#!/usr/bin/env sh'; \
        echo '# Auto-generated from official nrfutil sdk-manager toolchain env'; \
        echo 'if [ "${_NCS_ENV_INITIALIZED:-0}" = "1" ] && [ "${FORCE_NCS_ENV:-0}" != "1" ]; then'; \
        echo '    return 0 2>/dev/null || true'; \
        echo 'fi'; \
        echo '_ncs_restore_u=0'; \
        echo 'case "$-" in'; \
        echo '    *u*) _ncs_restore_u=1; set +u ;;'; \
        echo 'esac'; \
        echo "export NCS_VERSION=\"${NCS_VERSION}\""; \
        echo 'export NCS_DIR="/opt/ncs"'; \
        echo "export NCS_ROOT=\"/opt/ncs/${NCS_VERSION}\""; \
        echo "export ZEPHYR_BASE=\"/opt/ncs/${NCS_VERSION}/zephyr\""; \
        echo "export NCS_TOOLCHAIN_BUNDLE_ID=\"${bundle_id}\""; \
        echo "export NCS_TOOLCHAIN_DIR=\"${toolchain_path}\""; \
        cat "${raw_env}"; \
        echo 'export PATH="${PATH}:/opt/ncs/tools"'; \
        echo 'export CCACHE_DIR="${CCACHE_DIR:-${HOME}/.cache/ccache}"'; \
        echo 'export LANG="${LANG:-C.UTF-8}"'; \
        echo 'export LC_ALL="${LC_ALL:-C.UTF-8}"'; \
        echo 'export _NCS_ENV_INITIALIZED=1'; \
        echo 'if [ "${_ncs_restore_u}" = "1" ]; then'; \
        echo '    set -u'; \
        echo 'fi'; \
        echo 'unset _ncs_restore_u'; \
    } > /opt/ncs/env.sh; \
    rm -f "${raw_env}"; \
    chmod 0644 /opt/ncs/env.sh; \
    \
    # 4e. Generate thin exec wrappers in /opt/ncs/bin for entrypoint-bypassed and docker-exec calls.
    ( \
        . /opt/ncs/env.sh; \
        for tool in west cmake ninja python3 python dtc nrfutil ccache \
            arm-zephyr-eabi-gcc arm-zephyr-eabi-g++ arm-zephyr-eabi-objcopy \
            arm-zephyr-eabi-objdump arm-zephyr-eabi-size arm-zephyr-eabi-gdb; do \
            if command -v "${tool}" >/dev/null 2>&1; then \
                printf '#!/usr/bin/env sh\n. /opt/ncs/env.sh\nexec "%s" "$@"\n' "$(command -v "${tool}")" > "/opt/ncs/bin/${tool}"; \
                chmod 0755 "/opt/ncs/bin/${tool}"; \
            fi; \
        done; \
    ); \
    \
    # 4f. Clean up installer download archives, temporary caches, and logs; lock down permissions.
    rm -rf /opt/ncs/downloads /opt/ncs/tmp /tmp/* "${NRFUTIL_HOME}/logs" "${NRFUTIL_HOME}/tmp" /root/.cache; \
    chown -R root:root /opt/ncs; \
    chmod -R a+rX,go-w /opt/ncs; \
    \
    # 4g. Partition /opt/ncs into 5 balanced staging directories (O(1) mv on same filesystem)
    #     so each pushed Docker layer stays ~0.8-1.2 GB compressed instead of one >4 GB blob.
    shopt -s dotglob nullglob; \
    mkdir -p \
        /stage/l1-meta/opt/ncs \
        "/stage/l2-tc-opt${toolchain_path}" \
        "/stage/l3-tc-usr${toolchain_path}" \
        "/stage/l4-sdk-core/opt/ncs/${NCS_VERSION}" \
        "/stage/l5-sdk-modules/opt/ncs/${NCS_VERSION}"; \
    if [ -d "/opt/ncs/${NCS_VERSION}/modules" ]; then \
        mv "/opt/ncs/${NCS_VERSION}/modules" "/stage/l5-sdk-modules/opt/ncs/${NCS_VERSION}/"; \
    fi; \
    mv "/opt/ncs/${NCS_VERSION}"/* "/stage/l4-sdk-core/opt/ncs/${NCS_VERSION}/"; \
    rmdir "/opt/ncs/${NCS_VERSION}"; \
    if [ -d "${toolchain_path}/opt" ]; then \
        mv "${toolchain_path}/opt" "/stage/l2-tc-opt${toolchain_path}/"; \
    fi; \
    for sub in usr var nrfutil; do \
        if [ -e "${toolchain_path}/${sub}" ]; then \
            mv "${toolchain_path}/${sub}" "/stage/l3-tc-usr${toolchain_path}/"; \
        fi; \
    done; \
    mv /opt/ncs/* /stage/l1-meta/opt/ncs/

# ============================================================================
# Final runtime image: assemble /opt/ncs across balanced layers, hook shells,
# and run build-time smoke test.
# ============================================================================
FROM base AS final

ARG NCS_USER=ncs
ARG NCS_UID=1000
ARG NCS_GID=1000
ARG RUN_SMOKE_TEST=1
ARG SMOKE_TEST_BOARD="nrf52840dk/nrf52840"

COPY --from=installer /stage/l1-meta/opt/ncs /opt/ncs
COPY --from=installer /stage/l2-tc-opt/opt/ncs /opt/ncs
COPY --from=installer /stage/l3-tc-usr/opt/ncs /opt/ncs
COPY --from=installer /stage/l4-sdk-core/opt/ncs /opt/ncs
COPY --from=installer /stage/l5-sdk-modules/opt/ncs /opt/ncs

RUN set -eux; \
    ln -sfn /opt/ncs/env.sh /etc/profile.d/ncs.sh; \
    printf '\n# Load nRF Connect SDK toolchain environment\nif [ -r /opt/ncs/env.sh ]; then\n    . /opt/ncs/env.sh\nfi\n' >> /etc/bash.bashrc; \
    ( \
        . /opt/ncs/env.sh; \
        if command -v git >/dev/null 2>&1; then \
            git config --system --add safe.directory '*' || true; \
        fi; \
    ); \
    if [ "${RUN_SMOKE_TEST}" = "1" ]; then \
        su -s /bin/bash "${NCS_USER}" -c " \
            set -eux; \
            cd /workspace; \
            . /opt/ncs/env.sh; \
            export CCACHE_DISABLE=1; \
            west --version; \
            west topdir; \
            cmake --version; \
            ninja --version; \
            python3 --version; \
            ccache --version; \
            west build -b '${SMOKE_TEST_BOARD}' \"\$ZEPHYR_BASE/samples/hello_world\" -d /tmp/ncs-smoke-test; \
            test -f /tmp/ncs-smoke-test/hello_world/zephyr/zephyr.elf || test -f /tmp/ncs-smoke-test/zephyr/zephyr.elf; \
            test -f /tmp/ncs-smoke-test/hello_world/zephyr/zephyr.hex || test -f /tmp/ncs-smoke-test/zephyr/zephyr.hex; \
            test -f /tmp/ncs-smoke-test/hello_world/zephyr/zephyr.bin || test -f /tmp/ncs-smoke-test/zephyr/zephyr.bin; \
        "; \
        rm -rf /tmp/ncs-smoke-test "/home/${NCS_USER}/.cache/ccache/"*; \
    fi; \
    rm -rf /tmp/*

COPY --chmod=0755 scripts/entrypoint.sh /opt/ncs/entrypoint.sh

WORKDIR /workspace
USER ${NCS_UID}:${NCS_GID}

ENTRYPOINT ["/opt/ncs/entrypoint.sh"]
CMD ["bash"]
