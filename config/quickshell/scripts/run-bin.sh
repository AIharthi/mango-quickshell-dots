#!/usr/bin/env bash
set -euo pipefail

BIN="${1:-}"
if [[ -z "$BIN" || "$BIN" == */* ]]; then
    echo "Usage: run-bin.sh <binary-name> [args...]" >&2
    exit 2
fi
shift

CONFIG_BASE="${XDG_CONFIG_HOME:-$HOME/.config}"
USER_BIN="${CONFIG_BASE}/quickshell/bin/${BIN}"

if [[ -f "$USER_BIN" && -x "$USER_BIN" ]]; then
    exec "$USER_BIN" "$@"
fi

if found="$(command -v "$BIN" 2>/dev/null || true)" && [[ -n "$found" && -f "$found" && -x "$found" ]]; then
    exec "$found" "$@"
fi

for cand in \
    "/run/current-system/sw/bin/${BIN}" \
    "${HOME}/.nix-profile/bin/${BIN}" \
    "${USER:+/etc/profiles/per-user/${USER}/bin/${BIN}}" \
    "/usr/local/bin/${BIN}"; do
    if [[ -n "$cand" && -f "$cand" && -x "$cand" ]]; then
        exec "$cand" "$@"
    fi
done

echo "run-bin.sh: binary '$BIN' not found in ${USER_BIN}, PATH, or Nix profile paths" >&2
exit 127
