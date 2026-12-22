#!/usr/bin/env bash
set -euo pipefail

# MangoWC Session Autostart (NixOS / Fedora / Arch / Debian / Gentoo - systemd & OpenRC + elogind)

export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"
CONFIG_BASE="${XDG_CONFIG_HOME:-$HOME/.config}"
UID_CUR="$(id -u)"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${UID_CUR}}"
if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" || "${DBUS_SESSION_BUS_ADDRESS:-}" == "disabled:" ]]; then
    if [[ ! -S "${RUNTIME_DIR}/bus" ]] && command -v dbus-daemon >/dev/null 2>&1; then
        dbus-daemon --session --address="unix:path=${RUNTIME_DIR}/bus" --fork >/dev/null 2>&1 || true
    fi
    if [[ -S "${RUNTIME_DIR}/bus" ]]; then
        export DBUS_SESSION_BUS_ADDRESS="unix:path=${RUNTIME_DIR}/bus"
    fi
fi

# Export Wayland display & desktop identity to D-Bus / systemd activation environment
if command -v dbus-update-activation-environment >/dev/null 2>&1; then
    dbus-update-activation-environment --systemd DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY XDG_CURRENT_DESKTOP MANGO_INSTANCE_SIGNATURE >/dev/null 2>&1 \
        || dbus-update-activation-environment DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY XDG_CURRENT_DESKTOP MANGO_INSTANCE_SIGNATURE >/dev/null 2>&1 || true
fi

# Audio (PipeWire + WirePlumber fallback for OpenRC / non-systemd)
if ! pgrep -u "$UID_CUR" -x pipewire >/dev/null 2>&1; then
    if command -v gentoo-pipewire-launcher >/dev/null 2>&1; then
        gentoo-pipewire-launcher restart >/dev/null 2>&1 &
    elif [[ ! -d /run/systemd/system ]] && command -v pipewire >/dev/null 2>&1; then
        pipewire </dev/null >/dev/null 2>&1 &
        if command -v pipewire-pulse >/dev/null 2>&1 && ! pgrep -u "$UID_CUR" -x pipewire-pulse >/dev/null 2>&1; then
            pipewire-pulse </dev/null >/dev/null 2>&1 &
        fi
        if command -v wireplumber >/dev/null 2>&1 && ! pgrep -u "$UID_CUR" -x wireplumber >/dev/null 2>&1; then
            wireplumber </dev/null >/dev/null 2>&1 &
        fi
    fi
fi

# Polkit authentication agent fallback (used when Quickshell is not installed)
if ! command -v qs >/dev/null 2>&1; then
    if ! pgrep -u "$UID_CUR" -f 'polkit-gnome-authentication-agent-1|polkit-kde-authentication-agent-1|lxqt-policykit-agent|mate-polkit|xfce-polkit' >/dev/null 2>&1; then
        for agent in \
            /run/current-system/sw/libexec/polkit-gnome-authentication-agent-1 \
            "${HOME}/.nix-profile/libexec/polkit-gnome-authentication-agent-1" \
            "/etc/profiles/per-user/${USER:-$(id -un)}/libexec/polkit-gnome-authentication-agent-1" \
            /usr/libexec/polkit-gnome-authentication-agent-1 \
            /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1 \
            /usr/lib64/polkit-gnome/polkit-gnome-authentication-agent-1 \
            /usr/libexec/lxqt-policykit-agent \
            /usr/lib/polkit-kde-authentication-agent-1 \
            /usr/lib64/polkit-kde-authentication-agent-1 \
            /usr/libexec/polkit-kde-authentication-agent-1 \
            /usr/libexec/xfce-polkit \
            /usr/lib/mate-polkit/polkit-mate-authentication-agent-1; do
            if [[ -x "$agent" ]]; then
                "$agent" </dev/null >/dev/null 2>&1 &
                break
            fi
        done
    fi
fi

# Secret Service / Keyring daemon (NetworkManager Wi-Fi credentials & app secrets)
if command -v gnome-keyring-daemon >/dev/null 2>&1; then
    if ! pgrep -u "$UID_CUR" -x gnome-keyring-daemon >/dev/null 2>&1; then
        gnome-keyring-daemon --start --components=secrets </dev/null >/dev/null 2>&1 || true
    fi
fi

# Wayland Clipboard History Watcher (Rust aurora-backend)
if ! pgrep -u "$UID_CUR" -f 'aurora-backend clipboard watch|manage-clipboard\.sh watch' >/dev/null 2>&1; then
    if [[ -x "${CONFIG_BASE}/quickshell/scripts/run-bin.sh" ]]; then
        "${CONFIG_BASE}/quickshell/scripts/run-bin.sh" aurora-backend clipboard watch </dev/null >/dev/null 2>&1 &
    elif [[ -x "${CONFIG_BASE}/quickshell/scripts/manage-clipboard.sh" ]]; then
        "${CONFIG_BASE}/quickshell/scripts/manage-clipboard.sh" watch </dev/null >/dev/null 2>&1 &
    fi
fi

# Phone & Link Daemon (Android Quick Share + Wi-Fi Audio Bridge)
if ! pgrep -u "$UID_CUR" -f 'aurora-link daemon' >/dev/null 2>&1; then
    if [[ -x "${CONFIG_BASE}/quickshell/scripts/manage-link.sh" ]]; then
        "${CONFIG_BASE}/quickshell/scripts/manage-link.sh" ensure </dev/null >/dev/null 2>&1 &
    fi
fi

# Wallpaper daemon (prefer already-running daemon, else awww -> swww)
if ! pgrep -u "$UID_CUR" -x awww-daemon >/dev/null 2>&1 && ! pgrep -u "$UID_CUR" -x swww-daemon >/dev/null 2>&1; then
    if command -v awww-daemon >/dev/null 2>&1; then
        awww-daemon </dev/null >/dev/null 2>&1 &
    elif command -v swww-daemon >/dev/null 2>&1; then
        swww-daemon </dev/null >/dev/null 2>&1 &
    fi
fi

# Apply saved visual mode (default | simple | blur)
if [[ -x "${CONFIG_BASE}/quickshell/scripts/apply-mode.sh" ]]; then
    "${CONFIG_BASE}/quickshell/scripts/apply-mode.sh" --init </dev/null >/dev/null 2>&1 || true
fi

# Apply saved wallpaper & synced GTK/MangoWC/Terminal palette
if [[ -x "${CONFIG_BASE}/quickshell/scripts/apply-theme.sh" ]]; then
    "${CONFIG_BASE}/quickshell/scripts/apply-theme.sh" --init </dev/null >/dev/null 2>&1 &
fi

# Launch Quickshell Dynamic Island / Sequoia Shell
if command -v qs >/dev/null 2>&1; then
    if ! pgrep -u "$UID_CUR" -x qs >/dev/null 2>&1 && ! pgrep -u "$UID_CUR" -x quickshell >/dev/null 2>&1; then
        QT_QUICK_CONTROLS_STYLE=Basic qs -d </dev/null >/dev/null 2>&1 &
    fi
fi
