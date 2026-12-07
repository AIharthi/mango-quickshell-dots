#!/usr/bin/env bash
set -euo pipefail

ROLE="${1:-}"
shift || true
CONFIG_BASE="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_BASE="${XDG_DATA_HOME:-$HOME/.local/share}"
PREFS_FILE="${CONFIG_BASE}/quickshell/shell-prefs.json"

if [[ -z "$ROLE" ]]; then
    echo "Usage: launch-app.sh <terminal|browser|editor|files|terminal-exec> [cmd...]" >&2
    exit 1
fi

exec python3 - "$ROLE" "$PREFS_FILE" "$DATA_BASE" "$@" <<'PY'
import json
import os
import shlex
import shutil
import sys

role = sys.argv[1]
prefs_path = sys.argv[2]
data_base = sys.argv[3]
extra_args = sys.argv[4:]

ROLE_MAP = {
    "terminal": ("defaultTerminal", ["foot", "kitty", "alacritty", "wezterm", "ghostty", "konsole", "gnome-terminal", "xfce4-terminal", "xterm"]),
    "browser": ("defaultBrowser", ["helium", "firefox", "librewolf", "chromium", "google-chrome", "brave", "vivaldi", "qutebrowser", "falkon"]),
    "editor": ("defaultEditor", ["zedit", "zed", "code", "codium", "neovide", "kate", "mousepad", "gedit"]),
    "files": ("defaultFileManager", ["thunar", "dolphin", "nautilus", "nemo", "pcmanfm-qt", "pcmanfm", "caja"]),
}

def desktop_search_dirs():
    dirs = []
    seen = set()
    def add_dir(p):
        if p and p not in seen:
            seen.add(p)
            dirs.append(p)
    add_dir(os.path.join(data_base, "applications"))
    for entry in (os.environ.get("XDG_DATA_DIRS") or "").split(":"):
        if entry:
            add_dir(os.path.join(entry, "applications"))
    add_dir("/run/current-system/sw/share/applications")
    add_dir(os.path.expanduser("~/.nix-profile/share/applications"))
    user = os.environ.get("USER", "")
    if user and "/" not in user:
        add_dir(f"/etc/profiles/per-user/{user}/share/applications")
    add_dir("/usr/local/share/applications")
    add_dir("/usr/share/applications")
    add_dir("/var/lib/flatpak/exports/share/applications")
    add_dir(os.path.join(data_base, "flatpak/exports/share/applications"))
    return dirs


def find_desktop_file(desktop_id):
    for base in desktop_search_dirs():
        p = os.path.join(base, desktop_id)
        if os.path.isfile(p):
            return p
    return None


def resolve_desktop_exec_parts(desktop_id):
    path = find_desktop_file(desktop_id)
    if not path:
        return None
    try:
        in_entry = False
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            for raw in f:
                line = raw.strip()
                if line.startswith("["):
                    in_entry = (line == "[Desktop Entry]")
                    continue
                if in_entry and line.startswith("Exec="):
                    val = line[5:].strip()
                    parts = [p for p in shlex.split(val) if p not in ("%u", "%U", "%f", "%F", "%i", "%c", "%k")]
                    return parts or None
    except OSError:
        pass
    return None


def exec_in_terminal(exe, parts, target_args):
    base = os.path.basename(exe)
    if base in ("kitty", "gnome-terminal"):
        os.execvp(exe, [*parts, "--", *target_args])
    elif base == "wezterm":
        os.execvp(exe, [*parts, "start", "--", *target_args])
    elif base in ("xfce4-terminal", "tilix"):
        os.execvp(exe, [*parts, "-x", *target_args])
    else:
        os.execvp(exe, [*parts, "-e", *target_args])


if role == "terminal-exec":
    if not extra_args:
        sys.exit("Usage: launch-app.sh terminal-exec <cmd...>")
    pref_key, fallbacks = ROLE_MAP["terminal"]
    candidates = []
    if os.path.exists(prefs_path):
        try:
            with open(prefs_path, "r", encoding="utf-8") as f:
                val = str(json.load(f).get(pref_key, "")).strip()
            if val:
                candidates.append(val)
        except Exception:
            pass
    for fb in fallbacks:
        if fb not in candidates:
            candidates.append(fb)
    for cand in candidates:
        parts = None
        if cand.endswith(".desktop"):
            parts = resolve_desktop_exec_parts(cand)
        if not parts:
            try:
                parts = shlex.split(cand)
            except ValueError:
                continue
        if not parts:
            continue
        exe = parts[0]
        if shutil.which(exe) or (os.path.isabs(exe) and os.access(exe, os.X_OK)):
            exec_in_terminal(exe, parts, extra_args)
    sys.stderr.write("No terminal emulator found for terminal-exec\n")
    sys.exit(1)

if role not in ROLE_MAP:
    sys.stderr.write(f"Unknown app role: {role}\n")
    sys.exit(1)

pref_key, fallbacks = ROLE_MAP[role]
candidates = []

if os.path.exists(prefs_path):
    try:
        with open(prefs_path, "r", encoding="utf-8") as f:
            data = json.load(f)
        val = str(data.get(pref_key, "")).strip()
        if val:
            candidates.append(val)
    except Exception:
        pass

for fb in fallbacks:
    if fb not in candidates:
        candidates.append(fb)

for cmd in candidates:
    if cmd.endswith(".desktop"):
        desktop_path = find_desktop_file(cmd)
        if desktop_path and shutil.which("gio"):
            os.execvp("gio", ["gio", "launch", desktop_path, *extra_args])
        if shutil.which("gtk-launch"):
            os.execvp("gtk-launch", ["gtk-launch", cmd, *extra_args])
        continue
    try:
        parts = shlex.split(cmd)
    except ValueError:
        continue
    if not parts:
        continue
    exe = parts[0]
    if shutil.which(exe) or (os.path.isabs(exe) and os.access(exe, os.X_OK)):
        os.execvp(exe, [*parts, *extra_args])

# Final fallback for editor/files inside an available terminal
if role in ("editor", "files"):
    term_candidates = ["foot", "kitty", "alacritty", "wezterm", "ghostty", "xfce4-terminal", "xterm"]
    term = next((t for t in term_candidates if shutil.which(t)), None)
    if term:
        if role == "editor":
            for ed in ("nvim", "vim", "nano"):
                if shutil.which(ed):
                    exec_in_terminal(term, [term], [ed, *extra_args])
        else:
            for fm in ("yazi", "ranger", "lf", "mc"):
                if shutil.which(fm):
                    exec_in_terminal(term, [term], [fm, *extra_args])

sys.stderr.write(f"No available application found for role: {role}\n")
sys.exit(1)
PY
