#!/usr/bin/env bash
set -euo pipefail

# Sync active Quickshell / Matugen palette & wallpaper into SDDM Aurora Island theme.

MODE="${1:-sync}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QUICKSHELL_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell"
COLORS_JSON="${QUICKSHELL_DIR}/colors.json"
STATE_JSON="${QUICKSHELL_DIR}/theme-state.json"
PREFS_JSON="${QUICKSHELL_DIR}/shell-prefs.json"
SDDM_THEME_NAME="aurora-island"
SDDM_DIR="/usr/share/sddm/themes/aurora-island"
SDDM_DROPIN="/etc/sddm.conf.d/99-aurora-shell.conf"
if [[ ! -d "$SDDM_DIR" && -d "/usr/share/sddm/themes/mango-island" ]]; then
    SDDM_THEME_NAME="mango-island"
    SDDM_DIR="/usr/share/sddm/themes/mango-island"
    SDDM_DROPIN="/etc/sddm.conf.d/99-mango-island.conf"
elif [[ ! -d "$SDDM_DIR" && -d "/run/current-system/sw/share/sddm/themes/aurora-island" ]]; then
    SDDM_THEME_NAME="aurora-island"
    SDDM_DIR="/run/current-system/sw/share/sddm/themes/aurora-island"
    SDDM_DROPIN="/etc/sddm.conf.d/99-aurora-shell.conf"
fi
SDDM_CONF="${SDDM_DIR}/theme.conf"

if [[ -x "${SCRIPT_DIR}/run-bin.sh" ]]; then
    if [[ "$MODE" == "--status" ]]; then
        if "${SCRIPT_DIR}/run-bin.sh" aurora-backend sddm status 2>/dev/null; then
            exit 0
        fi
    elif [[ "$MODE" == "--force" ]]; then
        if "${SCRIPT_DIR}/run-bin.sh" aurora-backend sddm sync --force 2>/dev/null; then
            exit 0
        fi
    else
        if "${SCRIPT_DIR}/run-bin.sh" aurora-backend sddm sync 2>/dev/null; then
            exit 0
        fi
    fi
fi

if [[ "$MODE" == "--status" ]]; then
    python3 - "$SDDM_DIR" "$SDDM_CONF" "$SDDM_DROPIN" "$SDDM_THEME_NAME" <<'PY'
import json, os, sys
sddm_dir, sddm_conf, dropin, theme_name = sys.argv[1:5]
installed = os.path.isdir(sddm_dir) and os.path.isfile(os.path.join(sddm_dir, "Main.qml"))
real_dir = os.path.realpath(sddm_dir) if os.path.exists(sddm_dir) else sddm_dir
nix_store = sddm_dir.startswith("/run/current-system/") or real_dir.startswith("/nix/store/") or os.path.isfile("/etc/NIXOS")
writable = installed and (not nix_store) and (os.access(sddm_dir, os.W_OK) or (os.path.exists(sddm_conf) and os.access(sddm_conf, os.W_OK)))
active = False
for p in (dropin, "/etc/sddm.conf.d/99-aurora-shell.conf", "/etc/sddm.conf.d/99-mango-island.conf", "/etc/sddm.conf.d/mango.conf", "/etc/sddm.conf"):
    if os.path.isfile(p):
        try:
            txt = open(p, encoding="utf-8", errors="ignore").read()
            if f"Current={theme_name}" in txt or "Current=aurora-island" in txt or "Current=mango-island" in txt:
                active = True
                break
        except Exception:
            pass
print(json.dumps({
    "installed": installed,
    "writable": writable,
    "active": active,
    "theme": theme_name,
    "nixStore": nix_store,
}))
PY
    exit 0
fi

if [[ -f /etc/NIXOS ]]; then
    echo "NixOS detected (/etc/NIXOS): configure services.displayManager.sddm.theme = \"aurora-island\" declaratively instead of runtime sync." >&2
    exit 0
fi

[[ -d "$SDDM_DIR" ]] || exit 0
if [[ "$SDDM_DIR" == /run/current-system/* ]] || [[ "$(readlink -f "$SDDM_DIR" 2>/dev/null || echo "$SDDM_DIR")" == /nix/store/* ]]; then
    echo "SDDM theme in $SDDM_DIR is read-only (Nix store); skipping runtime sync." >&2
    exit 0
fi
if [[ ! -w "$SDDM_DIR" ]] && [[ ! -w "$SDDM_CONF" ]]; then
    exit 0
fi
[[ -f "$COLORS_JSON" ]] || exit 0

python3 - "$COLORS_JSON" "$STATE_JSON" "$PREFS_JSON" "$SDDM_DIR" <<'PY'
import hashlib
import json
import os
import shutil
import sys
import tempfile

colors_path, state_path, prefs_path, sddm_dir = sys.argv[1:5]
sddm_conf = os.path.join(sddm_dir, "theme.conf")
sddm_bg = os.path.join(sddm_dir, "background.img")


def read_json(path):
    if not os.path.isfile(path):
        return {}
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def write_text_safe(path, content):
    parent = os.path.dirname(path)
    if os.access(parent, os.W_OK):
        fd, tmp = tempfile.mkstemp(dir=parent, prefix=".tmp_sddm_", text=True)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(content)
            os.chmod(tmp, 0o644)
            os.replace(tmp, path)
        except Exception:
            if os.path.exists(tmp):
                os.unlink(tmp)
            raise
    elif os.path.exists(path) and os.access(path, os.W_OK):
        with open(path, "w", encoding="utf-8") as f:
            f.write(content)


def write_file_copy_safe(src, dst):
    parent = os.path.dirname(dst)
    if os.access(parent, os.W_OK):
        fd, tmp = tempfile.mkstemp(dir=parent, prefix=".tmp_bg_")
        os.close(fd)
        try:
            shutil.copyfile(src, tmp)
            os.chmod(tmp, 0o644)
            os.replace(tmp, dst)
        except Exception:
            if os.path.exists(tmp):
                os.unlink(tmp)
            raise
    elif os.path.exists(dst) and os.access(dst, os.W_OK):
        with open(src, "rb") as fin, open(dst, "wb") as fout:
            shutil.copyfileobj(fin, fout)


colors = read_json(colors_path)
state = read_json(state_path)
prefs = read_json(prefs_path)

wp = os.path.expanduser(str(state.get("wallpaper", "")).strip())
bg_value = ""
if wp and os.path.isfile(wp) and os.access(wp, os.R_OK):
    try:
        src_hash = sha256_file(wp)
        dst_hash = sha256_file(sddm_bg) if os.path.isfile(sddm_bg) and os.path.getsize(sddm_bg) > 0 else ""
        if src_hash != dst_hash:
            write_file_copy_safe(wp, sddm_bg)
        if os.path.isfile(sddm_bg) and os.path.getsize(sddm_bg) > 0:
            bg_value = "background.img"
    except Exception:
        pass
elif os.path.isfile(sddm_bg) and os.path.getsize(sddm_bg) > 0:
    bg_value = "background.img"

font = str(prefs.get("uiFontFamily", "IBM Plex Sans")).strip() or "IBM Plex Sans"
mono_font = str(prefs.get("monoFontFamily", "IBM Plex Mono")).strip() or "IBM Plex Mono"
clock24h = "true" if prefs.get("clock24h", True) else "false"
reduced = "true" if prefs.get("reducedMotion", False) else "false"
is_dark = "true" if colors.get("isDark", True) else "false"
raw_radius_scale = prefs.get("uiRadiusScale")
radius_scale = 1.0 if raw_radius_scale is None else float(raw_radius_scale)
radius = max(0, min(36, int(round(28 * radius_scale))))
layout = str(prefs.get("sddmLayout", "island")).strip().lower()
if layout not in ("island", "split", "minimal"):
    layout = "island"
bg_mode = str(prefs.get("sddmBgMode", "wallpaper")).strip().lower()
if bg_mode not in ("wallpaper", "solid", "custom"):
    bg_mode = "wallpaper"
if bg_mode == "solid":
    bg_value = ""
scrim_op = f"{float(prefs.get('sddmScrimOpacity', 0.68)):.2f}"
card_op = f"{float(prefs.get('sddmCardOpacity', 0.84)):.2f}"
show_clock = "true" if prefs.get("sddmShowClock", True) else "false"
show_date = "true" if prefs.get("sddmShowDate", True) else "false"
show_greeting = "true" if prefs.get("sddmShowGreeting", True) else "false"
custom_greeting = str(prefs.get("sddmCustomGreeting", "")).replace("\n", " ").strip()[:80]

conf_text = "\n".join([
    "[General]",
    f"background={bg_value}",
    f"layout={layout}",
    f"bgMode={bg_mode}",
    f"scrimOpacity={scrim_op}",
    f"cardOpacity={card_op}",
    f"showClock={show_clock}",
    f"showDate={show_date}",
    f"showGreeting={show_greeting}",
    f"customGreeting={custom_greeting}",
    f"font={font}",
    f"monoFont={mono_font}",
    "iconFont=Symbols Nerd Font",
    f"clock24h={clock24h}",
    f"isDark={is_dark}",
    f"reducedMotion={reduced}",
    f"radius={radius}",
    f"primary={colors.get('primary', '#cba6f7')}",
    f"onPrimary={colors.get('onPrimary', '#11111b')}",
    f"secondary={colors.get('secondary', '#89b4fa')}",
    f"surface={colors.get('surface', '#1e1e2e')}",
    f"surfaceLowest={colors.get('surfaceContainerLowest', '#11111b')}",
    f"cardBg={colors.get('surfaceContainerHigh', '#313244')}",
    f"fgSurface={colors.get('onSurface', '#cdd6f4')}",
    f"fgSurfaceVariant={colors.get('onSurfaceVariant', '#a6adc8')}",
    f"outline={colors.get('outline', '#6c7086')}",
    f"outlineVariant={colors.get('outlineVariant', '#313244')}",
    f"error={colors.get('error', '#f38ba8')}",
    f"onError={colors.get('onError', '#11111b')}",
    f"success={colors.get('success', '#a6e3a1')}",
    f"warning={colors.get('warning', '#f9e2af')}",
    "",
])

if os.access(sddm_dir, os.W_OK) or (os.path.exists(sddm_conf) and os.access(sddm_conf, os.W_OK)):
    write_text_safe(sddm_conf, conf_text)
PY
