#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_BIN="${SCRIPT_DIR}/run-bin.sh"
UID_CUR="$(id -u)"

find_link_bin() {
    local cfg_base="${XDG_CONFIG_HOME:-$HOME/.config}"
    local cand=""
    for cand in \
        "${cfg_base}/quickshell/bin/aurora-link" \
        "$(command -v aurora-link 2>/dev/null || true)" \
        "/run/current-system/sw/bin/aurora-link" \
        "${HOME}/.nix-profile/bin/aurora-link" \
        "${USER:+/etc/profiles/per-user/${USER}/bin/aurora-link}" \
        "/usr/local/bin/aurora-link"; do
        if [[ -n "$cand" && -f "$cand" && -x "$cand" ]]; then
            printf '%s\n' "$cand"
            return 0
        fi
    done
    return 1
}

CMD="${1:-status}"
shift || true

case "$CMD" in
    ensure|start)
        if ! pgrep -u "$UID_CUR" -f 'aurora-link daemon' >/dev/null 2>&1; then
            if BIN="$(find_link_bin)"; then
                "$BIN" daemon </dev/null >/dev/null 2>&1 &
                sleep 0.35
            else
                echo '{"ok":false,"error":"aurora-link binary not found; run ./install.sh"}'
                exit 1
            fi
        fi
        exec "$RUN_BIN" aurora-link status
        ;;
    restart)
        pkill -u "$UID_CUR" -f 'aurora-link daemon' >/dev/null 2>&1 || true
        sleep 0.25
        if BIN="$(find_link_bin)"; then
            "$BIN" daemon </dev/null >/dev/null 2>&1 &
            sleep 0.35
        fi
        exec "$RUN_BIN" aurora-link status
        ;;
    *)
        exec "$RUN_BIN" aurora-link "$CMD" "$@"
        ;;
esac
