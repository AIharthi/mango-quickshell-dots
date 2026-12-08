#!/usr/bin/env bash
set -euo pipefail

# Wayland Screenshot & Color Picker Suite (grim + slurp + wl-copy + SnipOverlay + Dynamic Island notification)

MODE="--area"
GEOM=""
OUTPUT_NAME=""
FREEZE_FILE=""
FREEZE_NORM=""
CLEANUP_FREEZE=0
COPY_ONLY=0
EDIT_AFTER=0
RAW_SLURP=0
DELAY_OVERRIDE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --area|--full|--window|--color)
            MODE="$1"
            shift
            ;;
        --edit)
            EDIT_AFTER=1
            shift
            ;;
        --geom)
            if [[ $# -lt 2 ]]; then echo "Missing value for --geom" >&2; exit 1; fi
            GEOM="${2}"
            shift 2
            ;;
        --output)
            if [[ $# -lt 2 ]]; then echo "Missing value for --output" >&2; exit 1; fi
            OUTPUT_NAME="${2}"
            shift 2
            ;;
        --freeze-file)
            if [[ $# -lt 2 ]]; then echo "Missing value for --freeze-file" >&2; exit 1; fi
            FREEZE_FILE="${2}"
            shift 2
            ;;
        --freeze-norm)
            if [[ $# -lt 2 ]]; then echo "Missing value for --freeze-norm" >&2; exit 1; fi
            FREEZE_NORM="${2}"
            shift 2
            ;;
        --cleanup-freeze)
            CLEANUP_FREEZE=1
            shift
            ;;
        --copy-only)
            COPY_ONLY=1
            shift
            ;;
        --delay)
            if [[ $# -lt 2 ]]; then echo "Missing value for --delay" >&2; exit 1; fi
            DELAY_OVERRIDE="${2}"
            shift 2
            ;;
        --raw-slurp)
            RAW_SLURP=1
            shift
            ;;
        *)
            shift
            ;;
    esac
done

[[ "$EDIT_AFTER" -eq 1 ]] && COPY_ONLY=0

SCREENSHOT_DIR="$HOME/Pictures/Screenshots"
COPY_CLIP=1
SEND_NOTIFY=1
DELAY_SEC=0
QUICKSHELL_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell"
BACKEND_BIN=""
for _cand in \
    "${QUICKSHELL_DIR}/bin/aurora-backend" \
    "$(command -v aurora-backend 2>/dev/null || true)" \
    "/run/current-system/sw/bin/aurora-backend" \
    "${HOME}/.nix-profile/bin/aurora-backend" \
    "${USER:+/etc/profiles/per-user/${USER}/bin/aurora-backend}" \
    "/usr/local/bin/aurora-backend"; do
    if [[ -n "$_cand" && -f "$_cand" && -x "$_cand" ]]; then
        BACKEND_BIN="$_cand"
        break
    fi
done
COLORS_JSON="${QUICKSHELL_DIR}/colors.json"
PREFS_JSON="${QUICKSHELL_DIR}/shell-prefs.json"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
SEL_BORDER="#cba6f7ff"
SEL_FILL="#cba6f724"
TMP_SHOT=""

cleanup_files() {
    if [[ "$CLEANUP_FREEZE" -eq 1 && -n "$FREEZE_FILE" && -f "$FREEZE_FILE" ]]; then
        rm -f -- "$FREEZE_FILE" 2>/dev/null || true
    fi
    if [[ -n "$TMP_SHOT" && -f "$TMP_SHOT" ]]; then
        rm -f -- "$TMP_SHOT" 2>/dev/null || true
    fi
}
trap cleanup_files EXIT

notify_msg() {
    local summary="$1"
    local body="$2"
    local icon_arg="${3:-}"
    if [[ "$SEND_NOTIFY" -eq 1 ]] && command -v notify-send >/dev/null 2>&1; then
        if [[ ( -z "${DBUS_SESSION_BUS_ADDRESS:-}" || "${DBUS_SESSION_BUS_ADDRESS:-}" == "disabled:" ) && -S "${RUNTIME_DIR}/bus" ]]; then
            export DBUS_SESSION_BUS_ADDRESS="unix:path=${RUNTIME_DIR}/bus"
        fi
        if [[ -n "$icon_arg" ]]; then
            notify-send -a "Screenshot" -i "$icon_arg" "$summary" "$body" -t 4000 >/dev/null 2>&1 || true
        else
            notify-send -a "Screenshot" "$summary" "$body" -t 4000 >/dev/null 2>&1 || true
        fi
    fi
}

# Delegate interactive area screenshot to Quickshell SnipOverlay when available
if [[ "$MODE" == "--area" && "$RAW_SLURP" -eq 0 && "$EDIT_AFTER" -eq 0 && -z "$GEOM" && -z "$FREEZE_FILE" && -z "$OUTPUT_NAME" ]]; then
    UID_CUR=$(id -u)
    if command -v qs >/dev/null 2>&1 && (pgrep -u "$UID_CUR" -x qs >/dev/null 2>&1 || pgrep -u "$UID_CUR" -x quickshell >/dev/null 2>&1); then
        if qs ipc call aurora openSnip photo area >/dev/null 2>&1; then
            exit 0
        fi
    fi
fi

if [[ -n "$BACKEND_BIN" && -x "$BACKEND_BIN" ]]; then
    mapfile -t _cap_prefs < <(
        "$BACKEND_BIN" captures prefs --tsv 2>/dev/null | tr '\t' '\n' || printf '%s\n1\n1\n0\n#cba6f7ff\n#cba6f724\n\n' "$HOME/Pictures/Screenshots"
    )
    [[ -n "${_cap_prefs[0]:-}" ]] && SCREENSHOT_DIR="${_cap_prefs[0]}"
    [[ -n "${_cap_prefs[1]:-}" ]] && COPY_CLIP="${_cap_prefs[1]}"
    [[ -n "${_cap_prefs[2]:-}" ]] && SEND_NOTIFY="${_cap_prefs[2]}"
    [[ -n "${_cap_prefs[3]:-}" ]] && DELAY_SEC="${_cap_prefs[3]}"
    [[ -n "${_cap_prefs[4]:-}" ]] && SEL_BORDER="${_cap_prefs[4]}"
    [[ -n "${_cap_prefs[5]:-}" ]] && SEL_FILL="${_cap_prefs[5]}"
else
    if [[ -f "$PREFS_JSON" ]] && command -v python3 >/dev/null 2>&1; then
        mapfile -t _cap_prefs < <(
            python3 - "$PREFS_JSON" <<'PY' 2>/dev/null || printf '%s\n1\n1\n0\n' "$HOME/Pictures/Screenshots"
import json, os, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        d = json.load(f)
    sdir = os.path.expanduser(str(d.get("screenshotDir", "~/Pictures/Screenshots")).strip() or "~/Pictures/Screenshots")
    clip = 1 if d.get("screenshotCopyClipboard", True) else 0
    notf = 1 if d.get("screenshotNotify", True) else 0
    dly = max(0, min(10, int(d.get("screenshotDelay", 0))))
    print(f"{sdir}\n{clip}\n{notf}\n{dly}")
except Exception:
    print(f"{os.path.expanduser('~/Pictures/Screenshots')}\n1\n1\n0")
PY
        )
        [[ -n "${_cap_prefs[0]:-}" ]] && SCREENSHOT_DIR="${_cap_prefs[0]}"
        [[ -n "${_cap_prefs[1]:-}" ]] && COPY_CLIP="${_cap_prefs[1]}"
        [[ -n "${_cap_prefs[2]:-}" ]] && SEND_NOTIFY="${_cap_prefs[2]}"
        [[ -n "${_cap_prefs[3]:-}" ]] && DELAY_SEC="${_cap_prefs[3]}"
    fi

    if [[ -f "$COLORS_JSON" ]] && command -v python3 >/dev/null 2>&1; then
        mapfile -t _cap_cols < <(
            python3 - "$COLORS_JSON" <<'PY' 2>/dev/null || printf '#cba6f7ff\n#cba6f722\n'
import json, re, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        p = str(json.load(f).get("primary", "#cba6f7")).strip().lstrip("#")
    if re.fullmatch(r"[0-9a-fA-F]{6}", p):
        print(f"#{p}ff\n#{p}24")
    else:
        print("#cba6f7ff\n#cba6f722")
except Exception:
    print("#cba6f7ff\n#cba6f722")
PY
        )
        [[ -n "${_cap_cols[0]:-}" ]] && SEL_BORDER="${_cap_cols[0]}"
        [[ -n "${_cap_cols[1]:-}" ]] && SEL_FILL="${_cap_cols[1]}"
    fi
fi

if [[ -n "$DELAY_OVERRIDE" && "$DELAY_OVERRIDE" =~ ^[0-9]+$ ]]; then
    DELAY_SEC=$(( 10#$DELAY_OVERRIDE > 10 ? 10 : 10#$DELAY_OVERRIDE ))
fi

# Eyedropper Color Picker mode
if [[ "$MODE" == "--color" ]]; then
    PICKED=""
    if command -v hyprpicker >/dev/null 2>&1; then
        PICKED=$(hyprpicker -a 2>/dev/null || true)
    elif command -v grim >/dev/null 2>&1 && command -v slurp >/dev/null 2>&1; then
        PT=$(slurp -p -b "#00000044" -c "$SEL_BORDER" 2>/dev/null) || exit 0
        [[ -n "$PT" ]] || exit 0
        if [[ -n "$BACKEND_BIN" && -x "$BACKEND_BIN" ]]; then
            PICKED=$(grim -g "$PT" -t ppm - 2>/dev/null | "$BACKEND_BIN" captures ppm-hex --raw 2>/dev/null || true)
        else
            PICKED=$(grim -g "$PT" -t ppm - 2>/dev/null | python3 -c '
import sys
data = sys.stdin.buffer.read()
i = 0
tokens = []
n = len(data)
while i < n and len(tokens) < 4:
    while i < n and data[i] in b" \t\r\n":
        i += 1
    if i < n and data[i] == ord("#"):
        while i < n and data[i] != ord("\n"):
            i += 1
        continue
    start = i
    while i < n and data[i] not in b" \t\r\n#":
        i += 1
    if i > start:
        tokens.append(data[start:i].decode("ascii", errors="ignore"))
if len(tokens) >= 4 and tokens[0] == "P6" and i < n:
    if data[i] in b" \t\r\n":
        i += 1
    rgb = data[i:i + 3]
    if len(rgb) == 3:
        print(f"#{rgb[0]:02x}{rgb[1]:02x}{rgb[2]:02x}")
' 2>/dev/null || true)
        fi
    else
        notify_msg "Color Picker Failed" "Install hyprpicker or grim + slurp."
        exit 1
    fi

    if [[ -n "$PICKED" ]]; then
        if command -v wl-copy >/dev/null 2>&1; then
            printf '%s' "$PICKED" | wl-copy -n --type text/plain
        fi
        notify_msg "Color Picked" "${PICKED} copied to clipboard"
    fi
    exit 0
fi

if ! command -v grim >/dev/null 2>&1; then
    echo "Error: 'grim' is required for screenshots." >&2
    notify_msg "Screenshot Failed" "'grim' is not installed"
    exit 1
fi

TIMESTAMP=$(date +"%Y-%m-%d_%H-%M-%S")
FILENAME="Screenshot_${TIMESTAMP}.png"

if [[ "$COPY_ONLY" -eq 1 ]]; then
    mkdir -p "$RUNTIME_DIR"
    TMP_SHOT=$(mktemp "${RUNTIME_DIR}/aurora-shot-XXXXXX.png")
    FILEPATH="$TMP_SHOT"
else
    mkdir -p "$SCREENSHOT_DIR"
    FILEPATH="${SCREENSHOT_DIR}/${FILENAME}"
fi

crop_freeze_image() {
    local src="$1"
    local norm="$2"
    local dst="$3"
    [[ -f "$src" ]] || return 1

    if [[ -z "$norm" ]]; then
        cp -f -- "$src" "$dst"
        return $?
    fi

    local sx sy sw sh pw ph
    IFS=':' read -r sx sy sw sh pw ph <<< "$norm"
    local num_re='^-?[0-9]+([.][0-9]+)?$'
    local pos_re='^[0-9]+([.][0-9]+)?$'
    [[ "$sx" =~ $num_re && "$sy" =~ $num_re && "$sw" =~ $pos_re && "$sh" =~ $pos_re && "$pw" =~ $pos_re && "$ph" =~ $pos_re ]] || return 1

    if command -v python3 >/dev/null 2>&1; then
        if python3 - "$src" "$dst" "$sx" "$sy" "$sw" "$sh" "$pw" "$ph" <<'PY' 2>/dev/null
import sys
from PIL import Image

src, dst = sys.argv[1], sys.argv[2]
sx, sy, sw, sh, pw, ph = (float(v) for v in sys.argv[3:9])
if pw <= 0 or ph <= 0 or sw <= 0 or sh <= 0:
    raise ValueError("invalid crop dims")
with Image.open(src) as im:
    iw, ih = im.size
    x0 = max(0, min(iw - 1, int(round(sx * iw / pw))))
    y0 = max(0, min(ih - 1, int(round(sy * ih / ph))))
    x1 = max(x0 + 1, min(iw, int(round((sx + sw) * iw / pw))))
    y1 = max(y0 + 1, min(ih, int(round((sy + sh) * ih / ph))))
    im.crop((x0, y0, x1, y1)).save(dst, format="PNG", compress_level=6)
PY
        then
            return 0
        fi
    fi

    if command -v ffmpeg >/dev/null 2>&1; then
        if ffmpeg -y -loglevel error -i "$src" \
            -vf "crop=w=max(1\,round(${sw}*iw/${pw})):h=max(1\,round(${sh}*ih/${ph})):x=min(iw-1\,max(0\,round(${sx}*iw/${pw}))):y=min(ih-1\,max(0\,round(${sy}*ih/${ph})))" \
            -frames:v 1 "$dst" >/dev/null 2>&1; then
            return 0
        fi
    fi

    return 1
}

select_area_and_capture() {
    if ! command -v slurp >/dev/null 2>&1; then
        echo "Error: 'slurp' is required for area screenshots." >&2
        notify_msg "Screenshot Failed" "'slurp' is not installed"
        exit 1
    fi

    local win_boxes=""
    if [[ -n "$BACKEND_BIN" && -x "$BACKEND_BIN" ]]; then
        win_boxes=$("$BACKEND_BIN" captures windows 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    for w in d.get("windows", []):
        x, y, wi, h = int(w.get("x", 0)), int(w.get("y", 0)), int(w.get("width", 0)), int(w.get("height", 0))
        print(f"{x},{y} {wi}x{h}")
except Exception:
    pass
' 2>/dev/null || true)
    fi

    local geom=""
    if [[ -n "$win_boxes" ]]; then
        geom=$(printf '%s\n' "$win_boxes" | slurp -d -F monospace -b "#00000077" -c "$SEL_BORDER" -s "$SEL_FILL" -B "#00000000" -w 2 2>/dev/null) || exit 0
    else
        geom=$(slurp -d -F monospace -b "#00000077" -c "$SEL_BORDER" -s "$SEL_FILL" -w 2 2>/dev/null) || exit 0
    fi
    [[ -n "$geom" ]] || exit 0
    [[ "$DELAY_SEC" -gt 0 ]] && sleep "$DELAY_SEC"
    grim -g "$geom" "$FILEPATH"
}

if [[ -n "$FREEZE_FILE" && -f "$FREEZE_FILE" ]]; then
    if ! crop_freeze_image "$FREEZE_FILE" "$FREEZE_NORM" "$FILEPATH"; then
        if [[ -n "$GEOM" ]]; then
            grim -g "$GEOM" "$FILEPATH"
        elif [[ -n "$OUTPUT_NAME" ]]; then
            grim -o "$OUTPUT_NAME" "$FILEPATH"
        else
            grim "$FILEPATH"
        fi
    fi
    TITLE=$([[ "$MODE" == "--full" ]] && echo "Fullscreen Screenshot" || ([[ "$MODE" == "--window" ]] && echo "Window Screenshot" || echo "Area Screenshot"))
elif [[ -n "$GEOM" ]]; then
    [[ "$DELAY_SEC" -gt 0 ]] && sleep "$DELAY_SEC"
    grim -g "$GEOM" "$FILEPATH"
    TITLE=$([[ "$MODE" == "--window" ]] && echo "Window Screenshot" || echo "Area Screenshot")
elif [[ -n "$OUTPUT_NAME" ]]; then
    [[ "$DELAY_SEC" -gt 0 ]] && sleep "$DELAY_SEC"
    grim -o "$OUTPUT_NAME" "$FILEPATH"
    TITLE="Fullscreen Screenshot"
elif [[ "$MODE" == "--full" ]]; then
    [[ "$DELAY_SEC" -gt 0 ]] && sleep "$DELAY_SEC"
    grim "$FILEPATH"
    TITLE="Fullscreen Screenshot"
elif [[ "$MODE" == "--window" ]]; then
    WIN_GEOM=""
    if [[ -x "$BACKEND_BIN" ]]; then
        WIN_GEOM=$("$BACKEND_BIN" captures window-geom 2>/dev/null || true)
    elif command -v mmsg >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
        WIN_GEOM=$(mmsg get focusing-client 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.loads(sys.stdin.read())
    w = int(d.get("width", 0))
    h = int(d.get("height", 0))
    x = int(d.get("x", 0))
    y = int(d.get("y", 0))
    if w > 0 and h > 0 and not d.get("error"):
        print(f"{x},{y} {w}x{h}")
except Exception:
    pass
' 2>/dev/null || true)
    fi
    if [[ -n "$WIN_GEOM" ]]; then
        [[ "$DELAY_SEC" -gt 0 ]] && sleep "$DELAY_SEC"
        grim -g "$WIN_GEOM" "$FILEPATH"
        TITLE="Window Screenshot"
    else
        select_area_and_capture
        TITLE="Area Screenshot"
    fi
else
    select_area_and_capture
    TITLE="Area Screenshot"
fi

if [[ "$EDIT_AFTER" -eq 1 && -f "$FILEPATH" ]]; then
    TITLE="Annotated Screenshot"
    if command -v satty >/dev/null 2>&1; then
        satty --filename "$FILEPATH" --output-filename "$FILEPATH" >/dev/null 2>&1 &
        exit 0
    elif command -v swappy >/dev/null 2>&1; then
        swappy -f "$FILEPATH" -o "$FILEPATH" >/dev/null 2>&1 &
        exit 0
    fi
fi

if [[ -f "$FILEPATH" ]]; then
    if [[ "$COPY_ONLY" -eq 1 ]]; then
        if command -v wl-copy >/dev/null 2>&1; then
            wl-copy --type image/png < "$FILEPATH"
            notify_msg "Screenshot Copied" "Copied selection directly to clipboard"
        else
            notify_msg "Copy Failed" "'wl-copy' is not installed"
        fi
        exit 0
    fi

    if [[ "$COPY_CLIP" -eq 1 ]] && command -v wl-copy >/dev/null 2>&1; then
        wl-copy --type image/png < "$FILEPATH"
    fi

    local_msg="Saved to ${SCREENSHOT_DIR}/${FILENAME}"
    [[ "$COPY_CLIP" -eq 1 ]] && local_msg="${local_msg} and copied to clipboard"
    notify_msg "$TITLE Captured" "$local_msg" "$FILEPATH"
fi
