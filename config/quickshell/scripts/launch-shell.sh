#!/usr/bin/env bash
set -euo pipefail

# Scoped low-RAM runtime tuning for Quickshell (user-overridable via env).
export QT_QUICK_CONTROLS_STYLE="${QT_QUICK_CONTROLS_STYLE:-Basic}"
export QT_WAYLAND_DISABLE_WINDOWDECORATION="${QT_WAYLAND_DISABLE_WINDOWDECORATION:-1}"
export QSG_RENDER_LOOP="${QSG_RENDER_LOOP:-basic}"
export MALLOC_ARENA_MAX="${MALLOC_ARENA_MAX:-2}"
export MALLOC_MMAP_THRESHOLD_="${MALLOC_MMAP_THRESHOLD_:-65536}"
export MALLOC_TRIM_THRESHOLD_="${MALLOC_TRIM_THRESHOLD_:-65536}"

if [[ "${1:-}" == "--restart" ]]; then
    UID_CUR="$(id -u)"
    sleep 0.25
    pkill -u "$UID_CUR" -x qs >/dev/null 2>&1 || true
    pkill -u "$UID_CUR" -x quickshell >/dev/null 2>&1 || true
    sleep 0.3
    SELF="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/$(basename -- "${BASH_SOURCE[0]}")"
    if command -v mmsg >/dev/null 2>&1 && [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
        mmsg dispatch spawn,"$SELF" >/dev/null 2>&1 && exit 0
    fi
    nohup "$SELF" </dev/null >/dev/null 2>&1 &
    exit 0
fi

command -v qs >/dev/null 2>&1 || exit 1
exec qs -d "$@"
