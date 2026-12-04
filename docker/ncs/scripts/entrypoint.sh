#!/usr/bin/env bash
set -euo pipefail

if [ -r /opt/ncs/env.sh ]; then
    # shellcheck disable=SC1091
    . /opt/ncs/env.sh
fi

# Ensure CCache degrades gracefully if cache directory is unavailable or read-only.
if [ -n "${CCACHE_DIR:-}" ] && [ "${CCACHE_DISABLE:-0}" != "1" ]; then
    if ! mkdir -p "${CCACHE_DIR}" 2>/dev/null || [ ! -w "${CCACHE_DIR}" ]; then
        export CCACHE_DISABLE=1
    fi
fi

if [ "$#" -eq 0 ]; then
    exec bash
fi

exec "$@"
