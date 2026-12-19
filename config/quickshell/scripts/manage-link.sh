#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="${SCRIPT_DIR}/$(basename "${BASH_SOURCE[0]}")"
RUN_BIN="${SCRIPT_DIR}/run-bin.sh"
UID_CUR="$(id -u)"

PRIVILEGED=0
if [[ "${1:-}" == "--privileged" ]]; then
    PRIVILEGED=1
    shift
fi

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

validate_port() {
    local p="${1:-}"
    [[ "$p" =~ ^[0-9]+$ ]] && (( p >= 1024 && p <= 65535 ))
}

open_firewall_ports() {
    local qs_port="${1:-48721}"
    local ctrl_port="${2:-48722}"
    local udp_port="${3:-48723}"
    if ! validate_port "$qs_port" || ! validate_port "$ctrl_port" || ! validate_port "$udp_port"; then
        echo '{"ok":false,"error":"Invalid port number (expected 1024..65535)"}'
        exit 1
    fi
    if [[ -f /etc/NIXOS ]]; then
        echo '{"ok":false,"error":"NixOS manages firewall declaratively: set programs.aurora-shell.link.openFirewall = true; in flake.nix"}'
        exit 1
    fi
    if [[ "$EUID" -ne 0 ]]; then
        if [[ "$PRIVILEGED" -eq 1 ]]; then
            echo '{"ok":false,"error":"Root privileges required"}'
            exit 1
        fi
        if command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
            exec sudo -n "$SCRIPT_PATH" --privileged open-firewall "$qs_port" "$ctrl_port" "$udp_port"
        elif command -v pkexec >/dev/null 2>&1; then
            exec pkexec "$SCRIPT_PATH" --privileged open-firewall "$qs_port" "$ctrl_port" "$udp_port"
        elif command -v sudo >/dev/null 2>&1; then
            exec sudo "$SCRIPT_PATH" --privileged open-firewall "$qs_port" "$ctrl_port" "$udp_port"
        else
            echo '{"ok":false,"error":"Neither sudo nor pkexec is available for firewall setup"}'
            exit 1
        fi
    fi

    if command -v ufw >/dev/null 2>&1 && { systemctl is-active --quiet ufw 2>/dev/null || grep -qs '^ENABLED=yes' /etc/ufw/ufw.conf 2>/dev/null; }; then
        ufw allow "${qs_port}/tcp" comment "Aurora Link Quick Share" >/dev/null
        ufw allow "${ctrl_port}/tcp" comment "Aurora Link Wi-Fi Audio Control" >/dev/null
        ufw allow "${udp_port}/udp" comment "Aurora Link Wi-Fi Audio Stream" >/dev/null
        ufw allow 5353/udp comment "Aurora Link mDNS" >/dev/null
        ufw reload >/dev/null 2>&1 || true
        printf '{"ok":true,"backend":"ufw","message":"Opened UFW firewall ports %s/tcp, %s/tcp, %s/udp, and 5353/udp"}\n' \
            "$qs_port" "$ctrl_port" "$udp_port"
        exit 0
    elif command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
        firewall-cmd --permanent --add-port="${qs_port}/tcp" --add-port="${ctrl_port}/tcp" --add-port="${udp_port}/udp" --add-service=mdns >/dev/null
        firewall-cmd --reload >/dev/null
        printf '{"ok":true,"backend":"firewalld","message":"Opened firewalld ports %s/tcp, %s/tcp, %s/udp, and mDNS"}\n' \
            "$qs_port" "$ctrl_port" "$udp_port"
        exit 0
    else
        echo '{"ok":true,"backend":"none","message":"No active UFW or firewalld firewall detected"}'
        exit 0
    fi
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
        "$RUN_BIN" aurora-link stop >/dev/null 2>&1 || true
        sleep 0.25
        pkill -u "$UID_CUR" -f 'aurora-link daemon' >/dev/null 2>&1 || true
        sleep 0.2
        if BIN="$(find_link_bin)"; then
            "$BIN" daemon </dev/null >/dev/null 2>&1 &
            sleep 0.35
        fi
        exec "$RUN_BIN" aurora-link status
        ;;
    open-firewall)
        open_firewall_ports "$@"
        ;;
    *)
        exec "$RUN_BIN" aurora-link "$CMD" "$@"
        ;;
esac
