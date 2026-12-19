#!/usr/bin/env bash
set -euo pipefail

# Aurora Shell (MangoWC + Quickshell) Dotfiles Uninstaller

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
FONT_DIR="$DATA_DIR/fonts"

WITH_SESSION=0
WITH_SDDM=0
WITH_POWERD=0
RESTORE_BACKUP=0
BACKUP_PATH=""
KEEP_FONTS=0
DRY_RUN=0
ASSUME_YES=0

DIRS=(mango quickshell matugen foot fastfetch xdg-desktop-portal zsh)

usage() {
    cat <<'EOF'
Usage: ./uninstall.sh [OPTIONS]

Options:
  --dry-run             Print planned removals/restores without modifying files
  --with-session        Also remove /usr/local/bin/mango-session and
                        /usr/share/wayland-sessions/mango.desktop (requires sudo/root)
  --with-sddm           Also remove /usr/share/sddm/themes/{aurora-island,mango-island} and
                        /etc/sddm.conf.d/{99-aurora-shell,99-mango-island}.conf (requires sudo/root)
  --with-powerd         Also stop/disable and remove aurora-powerd system service (requires sudo/root)
  --restore-backup      Restore the latest ~/.config-backup-{aurora,mango}-* backup after removal
  --backup <dir>        Restore a specific backup directory (implies --restore-backup)
  --keep-fonts          Do not remove bundled fonts from ~/.local/share/fonts
  -y, --yes             Skip confirmation prompt
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --with-session)
            WITH_SESSION=1
            shift
            ;;
        --with-sddm)
            WITH_SDDM=1
            shift
            ;;
        --with-powerd)
            WITH_POWERD=1
            shift
            ;;
        --restore-backup)
            RESTORE_BACKUP=1
            shift
            ;;
        --backup)
            RESTORE_BACKUP=1
            BACKUP_PATH="${2:?Missing directory path for --backup}"
            shift 2
            ;;
        --keep-fonts)
            KEEP_FONTS=1
            shift
            ;;
        -y|--yes)
            ASSUME_YES=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

run_cmd() {
    if [[ "$DRY_RUN" -eq 1 ]]; then
        printf '  [dry-run] %s\n' "$*"
    else
        "$@"
    fi
}

find_latest_backup() {
    local latest=""
    local candidate
    shopt -s nullglob
    for candidate in "$HOME"/.config-backup-aurora-* "$HOME"/.config-backup-mango-*; do
        [[ -d "$candidate" ]] || continue
        if [[ -z "$latest" || "$candidate" -nt "$latest" ]]; then
            latest="$candidate"
        fi
    done
    shopt -u nullglob
    printf '%s\n' "$latest"
}

if [[ "$RESTORE_BACKUP" -eq 1 && -z "$BACKUP_PATH" ]]; then
    BACKUP_PATH="$(find_latest_backup)"
    if [[ -z "$BACKUP_PATH" ]]; then
        echo "ERROR: --restore-backup requested, but no $HOME/.config-backup-{aurora,mango}-* directory was found." >&2
        exit 1
    fi
fi

if [[ -n "$BACKUP_PATH" && ! -d "$BACKUP_PATH" ]]; then
    echo "ERROR: Backup directory does not exist: $BACKUP_PATH" >&2
    exit 1
fi

echo "==> Planned uninstall summary:"
for d in "${DIRS[@]}"; do
    if [[ -e "$CONFIG_DIR/$d" ]]; then
        echo "  Remove config: $CONFIG_DIR/$d"
    fi
done
if [[ -f "$CONFIG_DIR/mango/local.conf" ]]; then
    echo "  NOTE: Personal overrides exist at $CONFIG_DIR/mango/local.conf (will be removed with $CONFIG_DIR/mango)."
fi
if [[ -e "$CONFIG_DIR/starship.toml" ]]; then
    echo "  Remove config: $CONFIG_DIR/starship.toml"
fi
if [[ -f "$HOME/.zshenv" ]] && grep -qF "# >>> aurora-zsh >>>" "$HOME/.zshenv" 2>/dev/null; then
    echo "  Strip aurora-zsh block from $HOME/.zshenv"
fi
if [[ "$KEEP_FONTS" -eq 0 ]]; then
    for fd in IBMPlexSans IBMPlexMono JetBrainsMono SymbolsNerdFont; do
        if [[ -e "$FONT_DIR/$fd" ]]; then
            echo "  Remove fonts:  $FONT_DIR/$fd"
        fi
    done
fi
if [[ "$WITH_SESSION" -eq 1 ]]; then
    echo "  Remove system: /usr/local/bin/mango-session, /usr/share/wayland-sessions/mango.desktop"
fi
if [[ "$WITH_SDDM" -eq 1 ]]; then
    echo "  Remove SDDM:   /usr/share/sddm/themes/{aurora-island,mango-island}, /etc/sddm.conf.d/{99-aurora-shell,99-mango-island}.conf"
fi
if [[ "$WITH_POWERD" -eq 1 ]]; then
    echo "  Remove powerd: aurora-powerd system service & /usr/local/bin/aurora-powerd"
fi
if [[ "$RESTORE_BACKUP" -eq 1 ]]; then
    echo "  Restore from:  $BACKUP_PATH"
fi

if [[ "$DRY_RUN" -eq 0 && "$ASSUME_YES" -eq 0 ]]; then
    if [[ -t 0 ]]; then
        printf 'Proceed with uninstall? [y/N] '
        IFS= read -r reply
        if [[ ! "$reply" =~ ^[Yy]$ ]]; then
            echo "Aborted."
            exit 0
        fi
    else
        echo "ERROR: Non-interactive shell requires --yes (or use --dry-run to preview)." >&2
        exit 1
    fi
fi

echo "==> Removing dotfiles from $CONFIG_DIR"
for d in "${DIRS[@]}"; do
    if [[ -e "$CONFIG_DIR/$d" || -L "$CONFIG_DIR/$d" ]]; then
        run_cmd rm -rf "$CONFIG_DIR/$d"
    fi
done
if [[ -e "$CONFIG_DIR/starship.toml" || -L "$CONFIG_DIR/starship.toml" ]]; then
    run_cmd rm -f "$CONFIG_DIR/starship.toml"
fi
if [[ "$DRY_RUN" -eq 0 ]]; then
    pkill -u "$(id -u)" -f 'aurora-link daemon' >/dev/null 2>&1 || true
fi
for bin_name in aurora-fm aurora-editor aurora-player aurora-link; do
    if [[ -e "$HOME/.local/bin/$bin_name" || -L "$HOME/.local/bin/$bin_name" ]]; then
        run_cmd rm -f "$HOME/.local/bin/$bin_name"
    fi
done
for app_name in aurora-files aurora-editor aurora-player; do
    if [[ -e "$DATA_DIR/applications/${app_name}.desktop" || -L "$DATA_DIR/applications/${app_name}.desktop" ]]; then
        run_cmd rm -f "$DATA_DIR/applications/${app_name}.desktop"
    fi
done
if [[ -f "$HOME/.zshenv" ]] && grep -qF "# >>> aurora-zsh >>>" "$HOME/.zshenv" 2>/dev/null; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] strip # >>> aurora-zsh >>> block from $HOME/.zshenv"
    elif command -v python3 >/dev/null 2>&1; then
        python3 - "$HOME/.zshenv" <<'PY'
import os, re, sys, tempfile
p = sys.argv[1]
raw = open(p, "r", encoding="utf-8", errors="ignore").read()
cleaned = re.sub(r"# >>> aurora-zsh >>>.*?# <<< aurora-zsh <<<\r?\n?", "", raw, flags=re.S)
if not cleaned.strip():
    os.unlink(p)
else:
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(p) or ".", prefix=".tmp_zshenv_", text=True)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(cleaned)
    os.chmod(tmp, 0o644)
    os.replace(tmp, p)
PY
    fi
fi

if [[ "$KEEP_FONTS" -eq 0 ]]; then
    echo "==> Removing bundled fonts from $FONT_DIR"
    removed_fonts=0
    for fd in IBMPlexSans IBMPlexMono JetBrainsMono SymbolsNerdFont; do
        if [[ -e "$FONT_DIR/$fd" || -L "$FONT_DIR/$fd" ]]; then
            run_cmd rm -rf "$FONT_DIR/$fd"
            removed_fonts=1
        fi
    done
    if [[ "$removed_fonts" -eq 1 ]]; then
        if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] fc-cache -f $FONT_DIR"
        elif command -v fc-cache >/dev/null 2>&1; then
            fc-cache -f "$FONT_DIR" >/dev/null 2>&1 || true
        fi
    fi
fi

if [[ ( "$WITH_SESSION" -eq 1 || "$WITH_SDDM" -eq 1 || "$WITH_POWERD" -eq 1 ) && -f /etc/NIXOS ]]; then
    echo "NOTE: NixOS detected (/etc/NIXOS): system files (Wayland session, SDDM theme, aurora-powerd) are managed declaratively."
    echo "      Remove programs.aurora-shell.enable / programs.aurora-shell.powerd.enable / programs.aurora-shell.sddm.enable from your NixOS configuration and run 'sudo nixos-rebuild switch'."
else
    if [[ "$WITH_SESSION" -eq 1 ]]; then
        echo "==> Removing Wayland session files"
        priv=()
        if [[ "$EUID" -ne 0 ]]; then
            if ! command -v sudo >/dev/null 2>&1; then
                echo "ERROR: 'sudo' is required to remove /usr files when not running as root." >&2
                exit 1
            fi
            priv=(sudo)
        fi
        for sys_file in /usr/local/bin/mango-session /usr/share/wayland-sessions/mango.desktop; do
            if [[ -e "$sys_file" || -L "$sys_file" ]]; then
                run_cmd "${priv[@]}" rm -f "$sys_file"
            fi
        done
    fi

    if [[ "$WITH_SDDM" -eq 1 ]]; then
        echo "==> Removing Aurora Shell SDDM themes"
        priv=()
        if [[ "$EUID" -ne 0 ]]; then
            if ! command -v sudo >/dev/null 2>&1; then
                echo "ERROR: 'sudo' is required to remove /usr/share/sddm files when not running as root." >&2
                exit 1
            fi
            priv=(sudo)
        fi
        for sddm_dir in /usr/share/sddm/themes/aurora-island /usr/share/sddm/themes/mango-island; do
            if [[ -d "$sddm_dir" ]]; then
                run_cmd "${priv[@]}" rm -rf "$sddm_dir"
            fi
        done
        for sddm_conf in /etc/sddm.conf.d/99-aurora-shell.conf /etc/sddm.conf.d/99-mango-island.conf; do
            if [[ -e "$sddm_conf" ]]; then
                run_cmd "${priv[@]}" rm -f "$sddm_conf"
            fi
        done
    fi

    if [[ "$WITH_POWERD" -eq 1 ]]; then
        echo "==> Removing aurora-powerd system service"
        priv=()
        if [[ "$EUID" -ne 0 ]]; then
            if ! command -v sudo >/dev/null 2>&1; then
                echo "ERROR: 'sudo' is required to remove /etc and /usr/local files when not running as root." >&2
                exit 1
            fi
            priv=(sudo)
        fi
        if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
            run_cmd "${priv[@]}" systemctl disable --now aurora-powerd.service || true
            run_cmd "${priv[@]}" rm -f /etc/systemd/system/aurora-powerd.service
            run_cmd "${priv[@]}" systemctl daemon-reload || true
        fi
        if command -v rc-service >/dev/null 2>&1; then
            run_cmd "${priv[@]}" rc-service aurora-powerd stop || true
            if command -v rc-update >/dev/null 2>&1; then
                run_cmd "${priv[@]}" rc-update del aurora-powerd default || true
            fi
            run_cmd "${priv[@]}" rm -f /etc/init.d/aurora-powerd
        fi
        run_cmd "${priv[@]}" rm -f /usr/local/bin/aurora-powerd /run/aurora-powerd.sock
    fi
fi

if [[ "$RESTORE_BACKUP" -eq 1 ]]; then
    echo "==> Restoring backup from $BACKUP_PATH"
    for d in "${DIRS[@]}"; do
        if [[ -e "$BACKUP_PATH/$d" ]]; then
            run_cmd mkdir -p "$CONFIG_DIR"
            run_cmd cp -a "$BACKUP_PATH/$d" "$CONFIG_DIR/$d"
        fi
    done
    if [[ "$WITH_SESSION" -eq 1 && -d "$BACKUP_PATH/system" ]]; then
        if [[ -f /etc/NIXOS ]]; then
            echo "  NOTE: Skipping system session restore on NixOS (managed declaratively)."
        else
            priv=()
            if [[ "$EUID" -ne 0 ]]; then
                priv=(sudo)
            fi
            if [[ -f "$BACKUP_PATH/system/mango-session" ]]; then
                run_cmd "${priv[@]}" install -Dm755 "$BACKUP_PATH/system/mango-session" /usr/local/bin/mango-session
            fi
            if [[ -f "$BACKUP_PATH/system/mango.desktop" ]]; then
                run_cmd "${priv[@]}" install -Dm644 "$BACKUP_PATH/system/mango.desktop" /usr/share/wayland-sessions/mango.desktop
            fi
        fi
    fi
fi

echo ""
if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "Dry run complete. No files were removed or restored."
else
    echo "Uninstall complete."
fi
