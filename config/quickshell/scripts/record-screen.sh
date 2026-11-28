#!/usr/bin/env bash
set -euo pipefail

# Wayland Screen Recorder (wf-recorder / wl-screenrec / gpu-screen-recorder + SnipOverlay + Dynamic Island pill sync)

CMD="${1:-status}"
shift || true

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/quickshell"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-$CACHE_DIR}"
mkdir -p "$RUNTIME_DIR"
chmod 700 "$RUNTIME_DIR" 2>/dev/null || true
STATE_FILE="${RUNTIME_DIR}/aurora-recording.json"
LOG_FILE="${RUNTIME_DIR}/aurora-recorder.log"
QUICKSHELL_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell"
BACKEND_BIN="${QUICKSHELL_DIR}/bin/aurora-backend"
PREFS_JSON="${QUICKSHELL_DIR}/shell-prefs.json"
COLORS_JSON="${QUICKSHELL_DIR}/colors.json"

notify_user() {
    local summary="$1"
    local body="$2"
    if command -v notify-send >/dev/null 2>&1; then
        if [[ ( -z "${DBUS_SESSION_BUS_ADDRESS:-}" || "${DBUS_SESSION_BUS_ADDRESS:-}" == "disabled:" ) && -S "${RUNTIME_DIR}/bus" ]]; then
            export DBUS_SESSION_BUS_ADDRESS="unix:path=${RUNTIME_DIR}/bus"
        fi
        notify-send -a "Screen Recorder" "$summary" "$body" -t 4500 >/dev/null 2>&1 || true
    fi
}

sync_shell() {
    if command -v qs >/dev/null 2>&1 && (pgrep -x qs >/dev/null 2>&1 || pgrep -x quickshell >/dev/null 2>&1); then
        qs ipc call island syncRecordingState >/dev/null 2>&1 || true
    fi
}

read_recording_dir() {
    local default_dir="$HOME/Videos/Recordings"
    if [[ -x "$BACKEND_BIN" ]]; then
        local rdir=""
        IFS=$'\t' read -r _ _ _ _ _ _ rdir < <("$BACKEND_BIN" captures prefs --tsv 2>/dev/null || true)
        if [[ -n "$rdir" ]]; then
            printf '%s\n' "$rdir"
            return 0
        fi
    fi
    if [[ -f "$PREFS_JSON" ]] && command -v python3 >/dev/null 2>&1; then
        python3 - "$PREFS_JSON" "$default_dir" <<'PY' 2>/dev/null || printf '%s\n' "$default_dir"
import json, os, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        d = json.load(f)
    rdir = os.path.expanduser(str(d.get("recordingDir", sys.argv[2])).strip() or sys.argv[2])
    print(rdir)
except Exception:
    print(sys.argv[2])
PY
    else
        printf '%s\n' "$default_dir"
    fi
}

normalize_even_geom() {
    local raw="$1"
    if [[ "$raw" =~ ^(-?[0-9]+),(-?[0-9]+)[[:space:]]+([0-9]+)x([0-9]+)$ ]]; then
        local x="${BASH_REMATCH[1]}"
        local y="${BASH_REMATCH[2]}"
        local w="${BASH_REMATCH[3]}"
        local h="${BASH_REMATCH[4]}"
        w=$(( w - (w % 2) ))
        h=$(( h - (h % 2) ))
        (( w < 16 )) && w=16
        (( h < 16 )) && h=16
        printf '%s,%s %sx%s\n' "$x" "$y" "$w" "$h"
        return 0
    fi
    return 1
}

is_recording_active() {
    if [[ -x "$BACKEND_BIN" ]]; then
        local st=""
        st=$("$BACKEND_BIN" captures rec-state status 2>/dev/null || true)
        [[ "$st" == *'"active":true'* ]] && return 0
        return 1
    fi
    [[ -f "$STATE_FILE" ]] || return 1
    local pid
    pid=$(python3 - "$STATE_FILE" <<'PY' 2>/dev/null || echo ""
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        print(int(json.load(f).get("pid", 0)))
except Exception:
    pass
PY
)
    if [[ -n "$pid" && "$pid" -gt 1 ]] && kill -0 "$pid" 2>/dev/null; then
        return 0
    fi
    rm -f "$STATE_FILE"
    return 1
}

read_status() {
    if [[ -x "$BACKEND_BIN" ]]; then
        exec "$BACKEND_BIN" captures rec-state status
    fi
    if is_recording_active; then
        cat "$STATE_FILE"
    else
        printf '{"active":false,"elapsed":0,"file":""}\n'
    fi
}

stop_recording() {
    local filepath=""
    if [[ -x "$BACKEND_BIN" ]]; then
        filepath=$("$BACKEND_BIN" captures rec-state stop --print-path 2>/dev/null || true)
        sync_shell
        if [[ -n "$filepath" && -f "$filepath" ]]; then
            if command -v wl-copy >/dev/null 2>&1; then
                printf '%s' "$filepath" | wl-copy --type text/plain 2>/dev/null || true
            fi
            notify_user "Recording Saved" "Saved to ${filepath} (path copied to clipboard)"
        else
            notify_user "Recording Stopped" "Screen recording finished."
        fi
        return 0
    fi

    if ! [[ -f "$STATE_FILE" ]]; then
        sync_shell
        exit 0
    fi
    local pid=""
    IFS=$'\t' read -r pid filepath < <(python3 - "$STATE_FILE" <<'PY' 2>/dev/null || printf '\t\n'
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        d = json.load(f)
    print(f"{int(d.get('pid', 0))}\t{d.get('file', '')}")
except Exception:
    print("\t")
PY
)
    if [[ -n "$pid" && "$pid" -gt 1 ]] && kill -0 "$pid" 2>/dev/null; then
        kill -INT "$pid" 2>/dev/null || true
        local tries=0
        while (( tries < 30 )); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.1
            tries=$((tries + 1))
        done
        if kill -0 "$pid" 2>/dev/null; then
            kill -TERM "$pid" 2>/dev/null || true
        fi
    fi
    rm -f "$STATE_FILE"
    sync_shell

    if [[ -n "$filepath" && -f "$filepath" ]]; then
        if command -v wl-copy >/dev/null 2>&1; then
            printf '%s' "$filepath" | wl-copy --type text/plain 2>/dev/null || true
        fi
        notify_user "Recording Saved" "Saved to ${filepath} (path copied to clipboard)"
    else
        notify_user "Recording Stopped" "Screen recording finished."
    fi
}

resolve_audio_device() {
    local want_sys="$1"
    local want_mic="$2"
    command -v pactl >/dev/null 2>&1 || return 0
    if [[ "$want_mic" -eq 1 ]]; then
        local src=""
        src=$(pactl get-default-source 2>/dev/null || true)
        if [[ -n "$src" && "$src" != "@DEFAULT_SOURCE@" ]]; then
            printf '%s\n' "$src"
            return 0
        fi
    fi
    if [[ "$want_sys" -eq 1 ]]; then
        local snk=""
        snk=$(pactl get-default-sink 2>/dev/null || true)
        if [[ -n "$snk" && "$snk" != "@DEFAULT_SINK@" ]]; then
            printf '%s.monitor\n' "$snk"
            return 0
        fi
    fi
}

start_recording() {
    if is_recording_active; then
        echo "Recording is already active." >&2
        exit 0
    fi

    local mode="area"
    local geom=""
    local output_name=""
    local with_audio=0
    local with_mic=0
    local fps=60
    local delay_sec=0
    local raw_slurp=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --full)
                mode="full"
                shift
                ;;
            --area)
                mode="area"
                shift
                ;;
            --window)
                mode="window"
                shift
                ;;
            --geom)
                geom="${2:-}"
                shift 2
                ;;
            --output)
                output_name="${2:-}"
                shift 2
                ;;
            --audio)
                with_audio=1
                shift
                ;;
            --mic)
                with_mic=1
                shift
                ;;
            --fps)
                if [[ "${2:-}" =~ ^[0-9]+$ ]]; then
                    fps=$(( ${2} < 15 ? 15 : (${2} > 120 ? 120 : ${2}) ))
                fi
                shift 2
                ;;
            --delay)
                if [[ "${2:-}" =~ ^[0-9]+$ ]]; then
                    delay_sec=$(( ${2} > 10 ? 10 : ${2} ))
                fi
                shift 2
                ;;
            --raw-slurp)
                raw_slurp=1
                shift
                ;;
            *)
                shift
                ;;
        esac
    done

    # Delegate interactive area recording to Quickshell SnipOverlay when available
    if [[ "$mode" == "area" && "$raw_slurp" -eq 0 && -z "$geom" && -z "$output_name" ]]; then
        if command -v qs >/dev/null 2>&1 && (pgrep -x qs >/dev/null 2>&1 || pgrep -x quickshell >/dev/null 2>&1); then
            if qs ipc call aurora openSnip video area >/dev/null 2>&1; then
                exit 0
            fi
        fi
    fi

    local recorder=""
    if command -v wf-recorder >/dev/null 2>&1; then
        recorder="wf-recorder"
    elif command -v wl-screenrec >/dev/null 2>&1; then
        recorder="wl-screenrec"
    elif command -v gpu-screen-recorder >/dev/null 2>&1; then
        recorder="gpu-screen-recorder"
    else
        notify_user "No Screen Recorder Installed" \
            "Install wf-recorder, wl-screenrec, or gpu-screen-recorder (Arch: pacman -S wf-recorder | Fedora: dnf install wf-recorder | Gentoo: emerge gui-apps/wf-recorder)"
        exit 1
    fi

    if [[ -n "$geom" ]]; then
        geom=$(normalize_even_geom "$geom" || true)
    elif [[ "$mode" == "window" ]]; then
        local win_geom=""
        if [[ -x "$BACKEND_BIN" ]]; then
            win_geom=$("$BACKEND_BIN" captures window-geom 2>/dev/null || true)
        fi
        if [[ -n "$win_geom" ]]; then
            geom=$(normalize_even_geom "$win_geom" || true)
        fi
    elif [[ "$mode" == "area" ]]; then
        if ! command -v slurp >/dev/null 2>&1; then
            notify_user "Recording Failed" "'slurp' is required for area recording."
            exit 1
        fi
        local sel_border="#cba6f7ff"
        local sel_fill="#cba6f724"
        if [[ -x "$BACKEND_BIN" ]]; then
            IFS=$'\t' read -r _ _ _ _ sel_border sel_fill _ < <(
                "$BACKEND_BIN" captures prefs --tsv 2>/dev/null || printf '\t\t\t\t#cba6f7ff\t#cba6f724\t\n'
            )
        elif [[ -f "$COLORS_JSON" ]] && command -v python3 >/dev/null 2>&1; then
            IFS=$'\t' read -r sel_border sel_fill < <(python3 - "$COLORS_JSON" <<'PY' 2>/dev/null || printf '#cba6f7ff\t#cba6f724\n'
import json, re, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        p = str(json.load(f).get("primary", "#cba6f7")).strip().lstrip("#")
    if re.fullmatch(r"[0-9a-fA-F]{6}", p):
        print(f"#{p}ff\t#{p}24")
    else:
        print("#cba6f7ff\t#cba6f724")
except Exception:
    print("#cba6f7ff\t#cba6f724")
PY
)
        fi
        local raw_geom=""
        raw_geom=$(slurp -d -F monospace -b "#00000077" -c "$sel_border" -s "$sel_fill" -w 2 2>/dev/null) || exit 0
        [[ -n "$raw_geom" ]] || exit 0
        geom=$(normalize_even_geom "$raw_geom" || true)
    fi

    [[ "$delay_sec" -gt 0 ]] && sleep "$delay_sec"

    local rec_dir
    rec_dir="$(read_recording_dir)"
    mkdir -p "$rec_dir"
    local ts
    ts=$(date +"%Y-%m-%d_%H-%M-%S")
    local filepath="${rec_dir}/Recording_${ts}.mp4"

    : > "$LOG_FILE"
    chmod 600 "$LOG_FILE" 2>/dev/null || true

    local rec_pid=""
    if [[ "$recorder" == "wf-recorder" ]]; then
        local -a rec_args=(-f "$filepath" -r "$fps")
        if [[ -n "$geom" ]]; then
            rec_args+=(-g "$geom")
        elif [[ -n "$output_name" ]]; then
            rec_args+=(-o "$output_name")
        fi
        if [[ "$with_audio" -eq 1 || "$with_mic" -eq 1 ]]; then
            local adev=""
            adev="$(resolve_audio_device "$with_audio" "$with_mic")"
            if [[ -n "$adev" ]]; then
                rec_args+=("--audio=${adev}")
            else
                rec_args+=(--audio)
            fi
        fi
        wf-recorder "${rec_args[@]}" </dev/null >/dev/null 2>"$LOG_FILE" &
        rec_pid=$!
    elif [[ "$recorder" == "wl-screenrec" ]]; then
        local -a rec_args=(-f "$filepath")
        if [[ -n "$geom" ]]; then
            rec_args+=(-g "$geom")
        elif [[ -n "$output_name" ]]; then
            rec_args+=(-o "$output_name")
        fi
        if [[ "$with_audio" -eq 1 || "$with_mic" -eq 1 ]]; then
            rec_args+=(--audio)
            local adev=""
            adev="$(resolve_audio_device "$with_audio" "$with_mic")"
            [[ -n "$adev" ]] && rec_args+=(--audio-device "$adev")
        fi
        wl-screenrec "${rec_args[@]}" </dev/null >/dev/null 2>"$LOG_FILE" &
        rec_pid=$!
    else
        local -a gsr_args=()
        if [[ -n "$geom" && "$geom" =~ ^(-?[0-9]+),(-?[0-9]+)[[:space:]]+([0-9]+)x([0-9]+)$ ]]; then
            gsr_args+=(-w region -region "${BASH_REMATCH[3]}x${BASH_REMATCH[4]}+${BASH_REMATCH[1]}+${BASH_REMATCH[2]}")
        else
            gsr_args+=(-w "${output_name:-screen}")
        fi
        gsr_args+=(-f "$fps" -o "$filepath")
        if [[ "$with_audio" -eq 1 && "$with_mic" -eq 1 ]]; then
            gsr_args+=(-a "default_output|default_input")
        elif [[ "$with_audio" -eq 1 ]]; then
            gsr_args+=(-a default_output)
        elif [[ "$with_mic" -eq 1 ]]; then
            gsr_args+=(-a default_input)
        fi
        gpu-screen-recorder "${gsr_args[@]}" </dev/null >/dev/null 2>"$LOG_FILE" &
        rec_pid=$!
    fi

    sleep 0.25
    if ! kill -0 "$rec_pid" 2>/dev/null; then
        local err_line=""
        err_line=$(grep -v '^[[:space:]]*$' "$LOG_FILE" 2>/dev/null | tail -n 1 || true)
        notify_user "Recording Failed (${recorder})" "${err_line:-Recorder exited unexpectedly.}"
        exit 1
    fi

    if [[ -x "$BACKEND_BIN" ]]; then
        "$BACKEND_BIN" captures rec-state write "$rec_pid" "$filepath" >/dev/null 2>&1 || true
    else
        local started_at
        started_at=$(date +%s)
        python3 - "$STATE_FILE" "$rec_pid" "$started_at" "$filepath" <<'PY'
import json, os, sys, tempfile
state_path, pid_s, ts_s, fpath = sys.argv[1:5]
parent = os.path.dirname(state_path)
os.makedirs(parent, exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=parent, prefix=".tmp_rec_", text=True)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump({
            "active": True,
            "pid": int(pid_s),
            "startedAt": int(ts_s),
            "file": fpath,
        }, f)
        f.write("\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, state_path)
except Exception:
    if os.path.exists(tmp):
        os.unlink(tmp)
    raise
PY
    fi
    sync_shell
}

case "$CMD" in
    start)
        start_recording "$@"
        ;;
    stop)
        stop_recording
        ;;
    toggle)
        if is_recording_active; then
            stop_recording
        else
            start_recording "$@"
        fi
        ;;
    status)
        read_status
        ;;
    *)
        echo "Usage: record-screen.sh <start|stop|toggle|status> [--area|--full|--window] [--geom X,Y WxH] [--output NAME] [--audio] [--mic] [--fps N] [--delay N]" >&2
        exit 1
        ;;
esac
