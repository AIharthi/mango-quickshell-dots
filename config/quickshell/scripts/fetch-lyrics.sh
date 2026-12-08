#!/usr/bin/env bash
set -euo pipefail

# Synced Lyrics Fetcher for Aurora Shell 2.1
# Priority:
#   1. Local .lrc sidecar next to local file:// audio track
#   2. Local cache (${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/lyrics)
#   3. LRCLIB public API (unless --offline is passed)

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
if [[ -n "$BACKEND_BIN" ]]; then
    exec "$BACKEND_BIN" lyrics "$@"
fi

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/lyrics"
mkdir -p "$CACHE_DIR"

exec python3 - "$CACHE_DIR" "$@" <<'PY'
import argparse
import hashlib
import json
import os
import re
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

HIT_TTL_SEC = 14 * 86400
MISS_TTL_SEC = 6 * 3600

TIME_TAG_RE = re.compile(r"\[(?:(\d+):)?(\d{1,3}):(\d{2})(?:[.,:](\d{1,3}))?\]")
OFFSET_RE = re.compile(r"^\[offset:\s*([+-]?\d+)\s*\]$", re.IGNORECASE)
META_TAG_RE = re.compile(r"^\[[a-zA-Z]{1,12}:.*\]$")
CLEAN_TITLE_RE = re.compile(
    r"\s*[\[(](?:official\s+(?:music\s+)?(?:video|audio|lyric\s*video|visualizer)|"
    r"lyrics?|hd|4k|remastered(?:\s+\d{4})?|explicit|clean)[\])]\s*$",
    re.IGNORECASE,
)


def empty_payload(source="none"):
    return {
        "found": False,
        "synced": False,
        "source": source,
        "lines": [],
        "plain": "",
    }


def atomic_write_json(path, payload):
    parent = os.path.dirname(path)
    os.makedirs(parent, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=parent, prefix=".tmp_lyrics_", text=True)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(payload, f, ensure_ascii=False)
            f.write("\n")
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except Exception:
        if os.path.exists(tmp):
            os.unlink(tmp)


def read_json(path):
    if not os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else None
    except Exception:
        return None


def parse_lrc(raw_text):
    if not raw_text:
        return []
    offset_ms = 0
    raw_entries = []
    for raw_line in raw_text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        off_m = OFFSET_RE.match(line)
        if off_m:
            try:
                offset_ms = int(off_m.group(1))
            except ValueError:
                pass
            continue
        tags = list(TIME_TAG_RE.finditer(line))
        if not tags:
            if META_TAG_RE.match(line):
                continue
            continue
        # Strip all timestamp tags from the line to extract lyric text
        lyric_text = TIME_TAG_RE.sub("", line).strip()
        # Collapse inline enhanced LRC word tags (<mm:ss.xx>) if present
        lyric_text = re.sub(r"<\d{1,3}:\d{2}(?:[.,:]\d{1,3})?>", "", lyric_text).strip()
        if not lyric_text:
            continue
        for m in tags:
            hrs = int(m.group(1) or 0)
            mins = int(m.group(2) or 0)
            secs = int(m.group(3) or 0)
            frac_s = m.group(4) or "0"
            if len(frac_s) == 1:
                frac = int(frac_s) * 0.1
            elif len(frac_s) == 2:
                frac = int(frac_s) * 0.01
            else:
                frac = int(frac_s[:3]) * 0.001
            t_sec = hrs * 3600.0 + mins * 60.0 + secs + frac
            raw_entries.append((t_sec, lyric_text))

    shift_sec = offset_ms / 1000.0
    lines = []
    for t_sec, lyric_text in raw_entries:
        adjusted = max(0.0, t_sec - shift_sec)
        lines.append({"t": round(adjusted, 3), "text": lyric_text})
    lines.sort(key=lambda item: item["t"])
    return lines


def try_local_sidecar(url_str):
    if not url_str or not url_str.startswith("file://"):
        return None
    parsed = urllib.parse.urlparse(url_str)
    fs_path = urllib.parse.unquote(parsed.path or "")
    if not fs_path or "\x00" in fs_path:
        return None
    norm = os.path.normpath(fs_path)
    stem, _ = os.path.splitext(norm)
    for ext in (".lrc", ".LRC", ".txt"):
        cand = stem + ext
        if os.path.isfile(cand) and os.path.getsize(cand) <= 524_288:
            try:
                with open(cand, "r", encoding="utf-8", errors="replace") as f:
                    content = f.read()
                if ext.lower() == ".lrc":
                    parsed_lines = parse_lrc(content)
                    if parsed_lines:
                        return {
                            "found": True,
                            "synced": True,
                            "source": "local",
                            "lines": parsed_lines,
                            "plain": "\n".join(x["text"] for x in parsed_lines),
                        }
                plain_clean = content.strip()
                if plain_clean:
                    return {
                        "found": True,
                        "synced": False,
                        "source": "local",
                        "lines": [],
                        "plain": plain_clean,
                    }
            except OSError:
                continue
    return None


def http_get_json(url):
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": "Aurora-Shell/2.1 (https://github.com)",
            "Accept": "application/json",
        },
    )
    with urllib.request.urlopen(req, timeout=4.0) as resp:
        raw = resp.read().decode("utf-8", errors="replace")
    return json.loads(raw)


def normalize_key_part(val):
    return re.sub(r"\s+", " ", (val or "").strip().lower())


def clean_title_for_search(title):
    cleaned = title.strip()
    for _ in range(3):
        nxt = CLEAN_TITLE_RE.sub("", cleaned).strip()
        if nxt == cleaned:
            break
        cleaned = nxt
    return cleaned or title.strip()


def query_lrclib(title, artist, album, duration):
    params = {"track_name": title}
    if artist:
        params["artist_name"] = artist
    if album:
        params["album_name"] = album
    if duration and duration > 5:
        params["duration"] = str(int(round(duration)))

    # 1. Exact get lookup
    transient_err = False
    if artist:
        get_url = "https://lrclib.net/api/get?" + urllib.parse.urlencode(params)
        try:
            item = http_get_json(get_url)
            if isinstance(item, dict) and not item.get("instrumental"):
                synced_raw = item.get("syncedLyrics") or ""
                plain_raw = (item.get("plainLyrics") or "").strip()
                parsed = parse_lrc(synced_raw)
                if parsed:
                    return ({
                        "found": True,
                        "synced": True,
                        "source": "lrclib",
                        "lines": parsed,
                        "plain": plain_raw or "\n".join(x["text"] for x in parsed),
                    }, False)
                if plain_raw:
                    return ({
                        "found": True,
                        "synced": False,
                        "source": "lrclib",
                        "lines": [],
                        "plain": plain_raw,
                    }, False)
        except urllib.error.HTTPError as exc:
            if exc.code not in (400, 404):
                transient_err = True
        except Exception:
            transient_err = True

    # 2. Fuzzy search fallback (strips common YouTube/MPV suffixes like [Official Video])
    search_title = clean_title_for_search(title)
    search_params = {"track_name": search_title}
    if artist:
        search_params["artist_name"] = artist
    search_url = "https://lrclib.net/api/search?" + urllib.parse.urlencode(search_params)
    try:
        results = http_get_json(search_url)
    except urllib.error.HTTPError as exc:
        if exc.code not in (400, 404):
            transient_err = True
        return (None, transient_err)
    except Exception:
        return (None, True)
    if not isinstance(results, list) or not results:
        return (None, transient_err)

    def score_hit(entry):
        if not isinstance(entry, dict) or entry.get("instrumental"):
            return (0, -999999.0)
        has_synced = 2 if entry.get("syncedLyrics") else (1 if entry.get("plainLyrics") else 0)
        if has_synced == 0:
            return (0, -999999.0)
        dur = entry.get("duration")
        if duration and duration > 5 and isinstance(dur, (int, float)):
            diff = abs(float(dur) - float(duration))
            return (has_synced, -diff)
        return (has_synced, 0.0)

    best = max(results, key=score_hit)
    best_tier, _ = score_hit(best)
    if best_tier == 0:
        return (None, False)

    parsed = parse_lrc(best.get("syncedLyrics") or "")
    plain_raw = (best.get("plainLyrics") or "").strip()
    if parsed:
        return ({
            "found": True,
            "synced": True,
            "source": "lrclib",
            "lines": parsed,
            "plain": plain_raw or "\n".join(x["text"] for x in parsed),
        }, False)
    if plain_raw:
        return ({
            "found": True,
            "synced": False,
            "source": "lrclib",
            "lines": [],
            "plain": plain_raw,
        }, False)
    return (None, False)


def parse_cli_args(argv):
    title = ""
    artist = ""
    album = ""
    duration = 0.0
    url = ""
    offline = False
    i = 0
    n = len(argv)
    while i < n:
        tok = argv[i]
        if tok == "--":
            i += 1
            break
        if tok == "--offline":
            offline = True
            i += 1
        elif tok == "--title" and i + 1 < n:
            title = argv[i + 1]
            i += 2
        elif tok.startswith("--title="):
            title = tok.split("=", 1)[1]
            i += 1
        elif tok == "--artist" and i + 1 < n:
            artist = argv[i + 1]
            i += 2
        elif tok.startswith("--artist="):
            artist = tok.split("=", 1)[1]
            i += 1
        elif tok == "--album" and i + 1 < n:
            album = argv[i + 1]
            i += 2
        elif tok.startswith("--album="):
            album = tok.split("=", 1)[1]
            i += 1
        elif tok == "--duration" and i + 1 < n:
            try:
                duration = float(argv[i + 1])
            except ValueError:
                duration = 0.0
            i += 2
        elif tok.startswith("--duration="):
            try:
                duration = float(tok.split("=", 1)[1])
            except ValueError:
                duration = 0.0
            i += 1
        elif tok == "--url" and i + 1 < n:
            url = argv[i + 1]
            i += 2
        elif tok.startswith("--url="):
            url = tok.split("=", 1)[1]
            i += 1
        else:
            i += 1
    return title, artist, album, duration, url, offline


def main():
    cache_dir = sys.argv[1]
    raw_title, raw_artist, raw_album, duration, url, offline = parse_cli_args(sys.argv[2:])

    title = raw_title.strip()
    artist = raw_artist.strip()
    album = raw_album.strip()

    if not title:
        print(json.dumps(empty_payload("none")))
        return

    # 1. Local .lrc sidecar check (always preferred, offline)
    local = try_local_sidecar(url)
    if local:
        print(json.dumps(local, ensure_ascii=False))
        return

    # 2. Disk cache check
    cache_key = f"{normalize_key_part(artist)}|{normalize_key_part(title)}"
    digest = hashlib.sha256(cache_key.encode("utf-8")).hexdigest()
    cache_path = os.path.join(cache_dir, f"{digest}.json")

    cached = read_json(cache_path)
    if cached:
        ts = float(cached.get("_ts", 0))
        if cached.get("found"):
            ttl = HIT_TTL_SEC
        elif cached.get("_transient"):
            ttl = 120
        else:
            ttl = MISS_TTL_SEC
        if (time.time() - ts) < ttl and (cached.get("found") or not offline):
            out = {
                "found": bool(cached.get("found", False)),
                "synced": bool(cached.get("synced", False)),
                "source": "cache" if cached.get("found") else "none",
                "lines": cached.get("lines") if isinstance(cached.get("lines"), list) else [],
                "plain": str(cached.get("plain") or ""),
            }
            print(json.dumps(out, ensure_ascii=False))
            return

    if offline:
        print(json.dumps(empty_payload("none")))
        return

    # 3. Online lookup via LRCLIB
    fetched, transient_err = query_lrclib(title, artist, album, duration)
    result = fetched if fetched else empty_payload("none")

    cache_record = dict(result)
    cache_record["_ts"] = time.time()
    cache_record["_title"] = title
    cache_record["_artist"] = artist
    if transient_err and not result.get("found"):
        cache_record["_transient"] = True
    atomic_write_json(cache_path, cache_record)

    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
PY
