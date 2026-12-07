#!/usr/bin/env bash
set -euo pipefail

# Regenerates all 9 Aurora Shell showcase screenshots in docs/assets/.
# Switches cleanly to an empty MangoWC workspace tag, captures each surface,
# and always restores the user's original tag, bar UI style, and visual mode.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ASSETS_DIR="$SCRIPT_DIR/assets"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
QS_DIR="$CONFIG_DIR/quickshell"
BACKEND_BIN="$QS_DIR/bin/aurora-backend"
if [[ ! -x "$BACKEND_BIN" ]]; then
    BACKEND_BIN="$(command -v aurora-backend 2>/dev/null || true)"
fi

if [[ -z "${WAYLAND_DISPLAY:-}" ]]; then
    echo "ERROR: WAYLAND_DISPLAY is not set. Run inside an active MangoWC session." >&2
    exit 1
fi

for cmd in mmsg qs grim python3; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "ERROR: Required tool '$cmd' is not installed or not in PATH." >&2
        exit 1
    fi
done

mkdir -p "$ASSETS_DIR"

read -r ORIG_TAG EMPTY_TAG < <(
    mmsg get all-tags 2>/dev/null | python3 -c '
import json, sys
raw = sys.stdin.read().strip()
orig = 1
empty = 9
try:
    data = json.loads(raw)
    mons = data.get("all_tags") or []
    if mons:
        tags = mons[0].get("tags") or []
        for t in tags:
            if t.get("is_active"):
                orig = int(t.get("index", 1))
                break
        empties = [int(t.get("index", 9)) for t in tags if int(t.get("client_count", 0)) == 0]
        if empties:
            empty = max(empties)
except Exception:
    pass
print(f"{orig} {empty}")
'
)

ORIG_MODE="$(
    python3 -c '
import json, os, sys
p = sys.argv[1]
mode = "default"
try:
    with open(p, encoding="utf-8") as f:
        mode = str(json.load(f).get("mode", "default") or "default")
except Exception:
    pass
print(mode)
' "$QS_DIR/shell-mode.json"
)"

ORIG_BAR="$(
    python3 -c '
import json, os, sys
p = sys.argv[1]
bar = "apple"
try:
    with open(p, encoding="utf-8") as f:
        bar = str(json.load(f).get("barUiStyle", "apple") or "apple")
except Exception:
    pass
print(bar)
' "$QS_DIR/shell-prefs.json"
)"

DEMO_PID=""

close_all_surfaces() {
    qs ipc call aurora collapse >/dev/null 2>&1 || true
    qs ipc call aurora closeSettings >/dev/null 2>&1 || true
    qs ipc call aurora closeFiles >/dev/null 2>&1 || true
    qs ipc call aurora closeStore >/dev/null 2>&1 || true
    qs ipc call aurora closeCaptureHub >/dev/null 2>&1 || true
}

cleanup() {
    if [[ -n "$DEMO_PID" ]] && kill -0 "$DEMO_PID" 2>/dev/null; then
        kill "$DEMO_PID" 2>/dev/null || true
        wait "$DEMO_PID" 2>/dev/null || true
        DEMO_PID=""
    fi
    close_all_surfaces
    qs ipc call aurora setBarUiStyle "$ORIG_BAR" >/dev/null 2>&1 || true
    qs ipc call aurora setShellMode "$ORIG_MODE" >/dev/null 2>&1 || true
    mmsg dispatch "view,${ORIG_TAG},0" >/dev/null 2>&1 || true
}

trap cleanup EXIT INT TERM

echo "==> Original state: tag=$ORIG_TAG, bar=$ORIG_BAR, mode=$ORIG_MODE (capturing on tag $EMPTY_TAG)"
mmsg dispatch "view,${EMPTY_TAG},0" >/dev/null 2>&1
sleep 0.35
close_all_surfaces
sleep 0.35

capture_shot() {
    local filename="$1"
    local settle="$2"
    sleep "$settle"
    grim "$ASSETS_DIR/$filename"
    echo "  [+] Captured docs/assets/$filename"
}

# 1. Default Mode (Dynamic Island Hub)
echo "==> Capturing showcase-default.png..."
qs ipc call aurora setShellMode default >/dev/null
qs ipc call aurora setBarUiStyle apple >/dev/null
sleep 0.75
qs ipc call aurora toggleDashboard >/dev/null
capture_shot "showcase-default.png" 0.85
close_all_surfaces
sleep 0.35

# 2. Split Islands Mode (3 Pods + Split Control Center)
echo "==> Capturing showcase-split.png..."
qs ipc call aurora setBarUiStyle split >/dev/null
sleep 0.75
qs ipc call aurora toggleDashboard >/dev/null
capture_shot "showcase-split.png" 0.85
close_all_surfaces
sleep 0.35

# 3. Blur Mode (Frosted Glass + Alerts & Calendar)
echo "==> Capturing showcase-blur.png..."
qs ipc call aurora setBarUiStyle apple >/dev/null
qs ipc call aurora setShellMode blur >/dev/null
sleep 0.85
qs ipc call aurora toggleNotifications >/dev/null
capture_shot "showcase-blur.png" 0.85
close_all_surfaces
sleep 0.35

# 4. Sequoia Mode (macOS Menu Bar + Control Center)
echo "==> Capturing showcase-sequoia.png..."
qs ipc call aurora setShellMode default >/dev/null
qs ipc call aurora setBarUiStyle menubar >/dev/null
sleep 0.75
qs ipc call aurora toggleDashboard >/dev/null
capture_shot "showcase-sequoia.png" 0.85
close_all_surfaces
sleep 0.35

# 5. Simple Mode (0px Flat Edge Bar + Backend Telemetry Terminal)
echo "==> Capturing showcase-simple.png..."
qs ipc call aurora setShellMode simple >/dev/null
sleep 0.75

TERM_BIN=""
for candidate in foot kitty alacritty wezterm; do
    if command -v "$candidate" >/dev/null 2>&1; then
        TERM_BIN="$candidate"
        break
    fi
done

if [[ -n "$TERM_BIN" ]]; then
    if [[ -n "$BACKEND_BIN" && -x "$BACKEND_BIN" ]]; then
        DEMO_CMD="printf '\\033[1mAurora Backend\\033[0m\\n'; \"$BACKEND_BIN\" version 2>/dev/null || true; printf '\\n\\033[1mDistro & Packages\\033[0m\\n'; \"$BACKEND_BIN\" distro 2>/dev/null || cat /etc/os-release; printf '\\n\\033[1mAurora Doctor\\033[0m\\n'; \"$BACKEND_BIN\" doctor 2>/dev/null | head -n 20 || true; sleep 8"
    else
        DEMO_CMD="printf '\\033[1mDistro & Packages\\033[0m\\n'; cat /etc/os-release 2>/dev/null || true; sleep 8"
    fi
    if [[ "$TERM_BIN" == "foot" || "$TERM_BIN" == "kitty" ]]; then
        "$TERM_BIN" bash -c "$DEMO_CMD" >/dev/null 2>&1 &
    else
        "$TERM_BIN" -e bash -c "$DEMO_CMD" >/dev/null 2>&1 &
    fi
    DEMO_PID="$!"
    capture_shot "showcase-simple.png" 1.0
    kill "$DEMO_PID" 2>/dev/null || true
    wait "$DEMO_PID" 2>/dev/null || true
    DEMO_PID=""
else
    capture_shot "showcase-simple.png" 0.85
fi
sleep 0.35

# Return to Default + Dynamic Island for modals
qs ipc call aurora setShellMode default >/dev/null
qs ipc call aurora setBarUiStyle apple >/dev/null
sleep 0.75

# 6. Spotlight Multi-Mode Launcher
echo "==> Capturing showcase-launcher.png..."
qs ipc call aurora toggleLauncher >/dev/null
capture_shot "showcase-launcher.png" 0.85
close_all_surfaces
sleep 0.35

# 7. Built-in Settings App (System Doctor & Distro Card)
echo "==> Capturing showcase-settings.png..."
qs ipc call aurora openSettings system >/dev/null
capture_shot "showcase-settings.png" 0.95
close_all_surfaces
sleep 0.35

# 8. Aurora Rust File Manager
echo "==> Capturing showcase-files.png..."
FILES_DIR="$HOME"
if [[ -d "$HOME/Pictures/Wallpapers" ]]; then
    FILES_DIR="$HOME/Pictures/Wallpapers"
fi
qs ipc call aurora openFiles "$FILES_DIR" >/dev/null
capture_shot "showcase-files.png" 1.0
close_all_surfaces
sleep 0.35

# 9. Capture Studio
echo "==> Capturing showcase-studio.png..."
qs ipc call aurora toggleCaptureHub >/dev/null
capture_shot "showcase-studio.png" 0.95
close_all_surfaces
sleep 0.35

echo "==> All 9 showcase screenshots updated in $ASSETS_DIR"
