#!/usr/bin/env bash
set -euo pipefail

# Aurora Shell 2.1 (MangoWC + Quickshell) Dotfiles Installer
# Supports NixOS (Flakes / Home Manager), Arch Linux / CachyOS, Fedora, Debian / Ubuntu, Gentoo, openSUSE, and Void Linux.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
FONT_DIR="$DATA_DIR/fonts"
BACKUP_DIR="$HOME/.config-backup-aurora-$(date +%Y%m%d_%H%M%S)"

INSTALL_SESSION=1
INSTALL_SDDM="auto"
INSTALL_POWERD=1
INSTALL_DAEMONS=1
INSTALL_DEPS=1
DEFAULT_ZSH=0
CHECK_ONLY=0
INTERACTIVE=0
RELOAD_LIVE=0
PROFILE_BAR=""
PROFILE_SURFACE=""
NO_SYSTEM=0
SKIP_BACKUP=0
SKIP_BUILD=0
SKIP_UPSTREAM_BUILD=0
SKIP_FONTS=0
DRY_RUN=0

DIRS=(mango quickshell matugen foot fastfetch xdg-desktop-portal zsh)

usage() {
    cat <<'EOF'
Usage: ./install.sh [OPTIONS]

Options:
  --check               Run read-only preflight check (distro, init, Rust & tools) and exit
  --install-deps        Download & install missing packages automatically (default: enabled)
  --skip-deps           Skip automatic package & Zsh plugin downloads
  --skip-upstream-build Skip compiling upstream Wayland stack when missing from distro repos
  --profile <style>     Pre-configure bar profile: sequoia | split | island | simple
  --interactive, -i     Run guided setup wizard to choose bar style, visual surface & system hooks
  --reload              Reload live MangoWC config and restart qs -d after installing
  --dry-run             Print planned actions without modifying files, building, or running sudo
  --no-system           Skip root/system actions (package managers/daemons/session/sddm/powerd/chsh)
  --skip-build          Skip compiling rust/aurora-{fm,backend,powerd,editor,player,link}
  --skip-fonts          Skip installing bundled fonts into ~/.local/share/fonts
  --skip-daemons        Skip enabling NetworkManager, bluetooth, upower, SDDM, PipeWire & Flathub
  --with-session        Install /usr/local/bin/mango-session and
                        /usr/share/wayland-sessions/mango.desktop (default: enabled)
  --skip-session        Skip Wayland session entry installation
  --with-sddm           Force animated SDDM theme installation (/usr/share/sddm/themes/aurora-island;
                        default: auto when SDDM is detected)
  --skip-sddm           Skip SDDM theme installation
  --with-powerd         Install and start the aurora-powerd system service (default: enabled)
  --skip-powerd         Skip aurora-powerd system service installation
  --default-zsh         Set Zsh as your default login shell instead of Bash (via chsh)
  --no-backup           Overwrite existing updated files without creating a timestamped backup
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --install-deps)
            INSTALL_DEPS=1
            shift
            ;;
        --skip-deps)
            INSTALL_DEPS=0
            shift
            ;;
        --skip-upstream-build|--skip-upstream)
            SKIP_UPSTREAM_BUILD=1
            shift
            ;;
        --profile)
            if [[ $# -lt 2 ]]; then
                echo "Missing value for --profile (sequoia|split|island|simple)" >&2
                exit 1
            fi
            PROFILE_BAR="$2"
            shift 2
            ;;
        --interactive|-i)
            INTERACTIVE=1
            shift
            ;;
        --reload)
            RELOAD_LIVE=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --no-system)
            NO_SYSTEM=1
            shift
            ;;
        --skip-build)
            SKIP_BUILD=1
            shift
            ;;
        --skip-fonts)
            SKIP_FONTS=1
            shift
            ;;
        --skip-daemons)
            INSTALL_DAEMONS=0
            shift
            ;;
        --with-session)
            INSTALL_SESSION=1
            shift
            ;;
        --skip-session)
            INSTALL_SESSION=0
            shift
            ;;
        --with-sddm)
            INSTALL_SDDM="yes"
            shift
            ;;
        --skip-sddm)
            INSTALL_SDDM="no"
            shift
            ;;
        --with-powerd)
            INSTALL_POWERD=1
            shift
            ;;
        --skip-powerd)
            INSTALL_POWERD=0
            shift
            ;;
        --default-zsh)
            DEFAULT_ZSH=1
            shift
            ;;
        --no-backup)
            SKIP_BACKUP=1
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

is_preserved_seed() {
    case "$1" in
        mango/mode.conf|mango/theme.conf|\
        quickshell/colors.json|quickshell/theme-state.json|quickshell/shell-mode.json|\
        quickshell/mode-prefs.json|quickshell/hidden-apps.json|\
        foot/colors.ini|foot/foot.ini|\
        zsh/local.zsh|zsh/prefs.zsh|zsh/theme.zsh)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

refresh_user_path() {
    local u="${SUDO_USER:-${USER:-$(id -un)}}"
    local extra_dirs=(
        "$HOME/.nix-profile/bin"
        "/etc/profiles/per-user/$u/bin"
        "/run/current-system/sw/bin"
        "$HOME/.cargo/bin"
        "$HOME/.local/bin"
    )
    local dir
    for dir in "${extra_dirs[@]}"; do
        if [[ -d "$dir" ]] && [[ ":$PATH:" != *":$dir:"* ]]; then
            PATH="$dir:$PATH"
        fi
    done
    export PATH
}

detect_distro_family() {
    local os_id="" os_like=""
    if [[ -r /etc/os-release ]]; then
        os_id="$(grep -E '^ID=' /etc/os-release 2>/dev/null | head -n1 | cut -d= -f2- | tr -d "\"'" | tr '[:upper:]' '[:lower:]')"
        os_like="$(grep -E '^ID_LIKE=' /etc/os-release 2>/dev/null | head -n1 | cut -d= -f2- | tr -d "\"'" | tr '[:upper:]' '[:lower:]')"
    fi
    if [[ "$os_id" == "nixos" || -f /etc/NIXOS ]]; then
        echo "nixos"
        return 0
    fi
    if [[ "$os_id" == "cachyos" ]] || grep -qs '\[cachyos' /etc/pacman.conf 2>/dev/null; then
        echo "cachyos"
        return 0
    fi
    case " $os_id $os_like " in
        *" gentoo "*|*" funtoo "*)
            echo "gentoo"
            ;;
        *" fedora "*|*" nobara "*|*" ultramarine "*|*" rhel "*|*" centos "*)
            echo "fedora"
            ;;
        *" opensuse "*|*" suse "*|*" opensuse-tumbleweed "*|*" opensuse-leap "*)
            echo "opensuse"
            ;;
        *" void "*)
            echo "void"
            ;;
        *" debian "*|*" ubuntu "*|*" linuxmint "*|*" pop "*|*" elementary "*|*" kali "*|*" zorin "*|*" raspbian "*|*" neon "*)
            echo "debian"
            ;;
        *" arch "*|*" endeavouros "*|*" manjaro "*|*" artix "*)
            echo "arch"
            ;;
        *)
            echo "linux"
            ;;
    esac
}

run_interactive_wizard() {
    if [[ ! -t 0 || "$DRY_RUN" -eq 1 || "$CHECK_ONLY" -eq 1 ]]; then
        return 0
    fi
    echo "==> Interactive Aurora Shell Setup Wizard"
    echo "  Select Top Bar Architecture:"
    echo "    1) Dynamic Island (capsule)"
    echo "    2) Split Islands  (3 floating pods + per-pod hubs)"
    echo "    3) Sequoia Bar    (macOS top menu bar + Control Center)"
    echo "    4) Simple Bar     (flat square edge bar)"
    local bar_choice=""
    read -r -p "  Choice [1-4, Enter=keep current]: " bar_choice || true
    case "$bar_choice" in
        1) PROFILE_BAR="island" ;;
        2) PROFILE_BAR="split" ;;
        3) PROFILE_BAR="sequoia" ;;
        4) PROFILE_BAR="simple" ;;
    esac

    if [[ "$PROFILE_BAR" != "simple" ]]; then
        echo "  Select Visual Surface:"
        echo "    1) Default (balanced opacity)"
        echo "    2) Blur    (frosted glass + glow)"
        echo "    3) OLED    (deep pitch black)"
        local surf_choice=""
        read -r -p "  Choice [1-3, Enter=keep current]: " surf_choice || true
        case "$surf_choice" in
            1) PROFILE_SURFACE="default" ;;
            2) PROFILE_SURFACE="blur" ;;
            3) PROFILE_SURFACE="oled" ;;
        esac
    fi

    if [[ "$NO_SYSTEM" -eq 0 ]]; then
        local ans=""
        read -r -p "  Install Wayland session entry (/usr/share/wayland-sessions)? [Y/n]: " ans || true
        if [[ "$ans" =~ ^[Nn]$ ]]; then INSTALL_SESSION=0; else INSTALL_SESSION=1; fi
        read -r -p "  Install matching aurora-island SDDM login theme (auto if SDDM present)? [Y/n]: " ans || true
        if [[ "$ans" =~ ^[Nn]$ ]]; then INSTALL_SDDM="no"; elif [[ "$ans" =~ ^[Yy]$ ]]; then INSTALL_SDDM="yes"; else INSTALL_SDDM="auto"; fi
        read -r -p "  Install aurora-powerd hardware power daemon? [Y/n]: " ans || true
        if [[ "$ans" =~ ^[Nn]$ ]]; then INSTALL_POWERD=0; else INSTALL_POWERD=1; fi
        read -r -p "  Set Zsh as your default login shell instead of Bash? [y/N]: " ans || true
        [[ "$ans" =~ ^[Yy]$ ]] && DEFAULT_ZSH=1
    fi
}

install_zsh_plugins() {
    if [[ "$INSTALL_DEPS" -eq 0 ]]; then
        return 0
    fi
    local pdir="$DATA_DIR/zsh/plugins"
    local u="${SUDO_USER:-${USER:-$(id -un)}}"
    local specs=(
        "zsh-autosuggestions|https://github.com/zsh-users/zsh-autosuggestions.git"
        "fast-syntax-highlighting|https://github.com/zdharma-continuum/fast-syntax-highlighting.git"
        "zsh-history-substring-search|https://github.com/zsh-users/zsh-history-substring-search.git"
        "fzf-tab|https://github.com/Aloxaf/fzf-tab.git"
    )
    local missing_specs=() missing_names=()
    local spec name url found cand
    for spec in "${specs[@]}"; do
        name="${spec%%|*}"
        found=0
        for cand in \
            "$pdir/$name/$name.plugin.zsh" \
            "$pdir/$name/$name.zsh" \
            "/usr/share/zsh/plugins/$name/$name.plugin.zsh" \
            "/usr/share/zsh/plugins/$name/$name.zsh" \
            "/usr/share/zsh/site-functions/$name/$name.plugin.zsh" \
            "/usr/share/$name/$name.plugin.zsh" \
            "/usr/share/$name/$name.zsh" \
            "$HOME/.nix-profile/share/$name/$name.plugin.zsh" \
            "$HOME/.nix-profile/share/$name/$name.zsh" \
            "$HOME/.nix-profile/share/zsh/site-functions/${name}.plugin.zsh" \
            "/etc/profiles/per-user/$u/share/$name/$name.plugin.zsh" \
            "/etc/profiles/per-user/$u/share/$name/$name.zsh" \
            "/etc/profiles/per-user/$u/share/zsh/site-functions/${name}.plugin.zsh" \
            "/run/current-system/sw/share/$name/$name.plugin.zsh" \
            "/run/current-system/sw/share/$name/$name.zsh" \
            "/run/current-system/sw/share/zsh/site-functions/${name}.plugin.zsh"; do
            if [[ -r "$cand" ]]; then
                found=1
                break
            fi
        done
        if [[ "$name" == "fast-syntax-highlighting" && "$found" -eq 0 ]]; then
            for cand in \
                "/usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.plugin.zsh" \
                "/usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" \
                "$HOME/.nix-profile/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" \
                "/run/current-system/sw/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"; do
                if [[ -r "$cand" ]]; then
                    found=1
                    break
                fi
            done
        fi
        if [[ "$found" -eq 0 ]]; then
            missing_specs+=("$spec")
            missing_names+=("$name")
        fi
    done

    if [[ "${#missing_specs[@]}" -eq 0 ]]; then
        return 0
    fi
    if ! command -v git >/dev/null 2>&1; then
        echo "NOTE: 'git' unavailable; skipping Zsh plugin clone for: ${missing_names[*]}" >&2
        return 0
    fi

    echo "==> Installing missing Aurora Zsh plugins into $pdir"
    run_cmd mkdir -p "$pdir"
    for spec in "${missing_specs[@]}"; do
        name="${spec%%|*}"
        url="${spec#*|}"
        if [[ -d "$pdir/$name/.git" ]]; then
            run_cmd git -C "$pdir/$name" pull --ff-only -q || true
        else
            run_cmd git clone --depth=1 "$url" "$pdir/$name" -q || true
        fi
    done
}

ensure_debian_cli_shims() {
    local batcat_bin="" fdfind_bin=""
    if ! command -v bat >/dev/null 2>&1 && command -v batcat >/dev/null 2>&1; then
        batcat_bin="$(command -v batcat)"
        run_cmd mkdir -p "$HOME/.local/bin"
        run_cmd ln -sfn "$batcat_bin" "$HOME/.local/bin/bat"
    fi
    if ! command -v fd >/dev/null 2>&1 && command -v fdfind >/dev/null 2>&1; then
        fdfind_bin="$(command -v fdfind)"
        run_cmd mkdir -p "$HOME/.local/bin"
        run_cmd ln -sfn "$fdfind_bin" "$HOME/.local/bin/fd"
    fi
}

has_any_browser() {
    local b
    for b in helium firefox firefox-esr librewolf chromium chromium-browser google-chrome google-chrome-stable brave brave-browser vivaldi zen-browser qutebrowser epiphany; do
        if command -v "$b" >/dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}

install_pkg_batch_resilient() {
    local mgr="$1"
    shift
    local pkgs=("$@")
    [[ "${#pkgs[@]}" -eq 0 ]] && return 0

    local priv=()
    if [[ "$EUID" -ne 0 ]]; then
        priv=(sudo)
    fi

    local p
    case "$mgr" in
        pacman)
            if [[ "$DRY_RUN" -eq 1 ]]; then
                run_cmd "${priv[@]}" pacman -S --needed --noconfirm "${pkgs[@]}"
                return 0
            fi
            if ! "${priv[@]}" pacman -S --needed --noconfirm "${pkgs[@]}"; then
                echo "==> Retrying missing pacman packages individually..."
                for p in "${pkgs[@]}"; do
                    "${priv[@]}" pacman -S --needed --noconfirm "$p" >/dev/null 2>&1 \
                        || echo "  NOTE: skipped unavailable pacman package: $p" >&2
                done
            fi
            ;;
        paru|yay)
            if [[ "$DRY_RUN" -eq 1 ]]; then
                run_cmd "$mgr" -S --needed --noconfirm "${pkgs[@]}"
                return 0
            fi
            if ! "$mgr" -S --needed --noconfirm "${pkgs[@]}"; then
                echo "==> Retrying AUR packages individually via $mgr..."
                for p in "${pkgs[@]}"; do
                    "$mgr" -S --needed --noconfirm "$p" >/dev/null 2>&1 \
                        || echo "  NOTE: skipped unavailable AUR package: $p" >&2
                done
            fi
            ;;
        dnf|dnf5)
            local dnf_skip="--skip-broken"
            [[ "$mgr" == "dnf5" ]] && dnf_skip="--skip-unavailable"
            if [[ "$DRY_RUN" -eq 1 ]]; then
                run_cmd "${priv[@]}" "$mgr" install -y "$dnf_skip" "${pkgs[@]}"
                return 0
            fi
            if ! "${priv[@]}" "$mgr" install -y "$dnf_skip" "${pkgs[@]}"; then
                echo "==> Retrying Fedora packages individually via $mgr..."
                for p in "${pkgs[@]}"; do
                    "${priv[@]}" "$mgr" install -y "$p" >/dev/null 2>&1 \
                        || echo "  NOTE: skipped unavailable dnf package: $p" >&2
                done
            fi
            ;;
        apt)
            if [[ "$DRY_RUN" -eq 1 ]]; then
                run_cmd "${priv[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}"
                return 0
            fi
            if ! "${priv[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}"; then
                echo "==> Retrying Debian/Ubuntu APT packages individually..."
                for p in "${pkgs[@]}"; do
                    "${priv[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1 \
                        || echo "  NOTE: skipped unavailable APT package: $p" >&2
                done
            fi
            ;;
        emerge)
            if [[ "$DRY_RUN" -eq 1 ]]; then
                run_cmd "${priv[@]}" emerge --noreplace --autounmask=y --autounmask-write=y --autounmask-continue=y "${pkgs[@]}"
                return 0
            fi
            if ! "${priv[@]}" emerge --noreplace --autounmask=y --autounmask-write=y --autounmask-continue=y "${pkgs[@]}"; then
                echo "==> Retrying Gentoo Portage atoms individually..."
                for p in "${pkgs[@]}"; do
                    "${priv[@]}" emerge --noreplace --autounmask=y --autounmask-write=y --autounmask-continue=y "$p" >/dev/null 2>&1 \
                        || echo "  NOTE: skipped Portage atom: $p" >&2
                done
            fi
            ;;
        zypper)
            if [[ "$DRY_RUN" -eq 1 ]]; then
                run_cmd "${priv[@]}" zypper --non-interactive install --no-recommends "${pkgs[@]}"
                return 0
            fi
            if ! "${priv[@]}" zypper --non-interactive install --no-recommends "${pkgs[@]}"; then
                echo "==> Retrying openSUSE zypper packages individually..."
                for p in "${pkgs[@]}"; do
                    "${priv[@]}" zypper --non-interactive install --no-recommends "$p" >/dev/null 2>&1 \
                        || echo "  NOTE: skipped unavailable zypper package: $p" >&2
                done
            fi
            ;;
        xbps)
            if [[ "$DRY_RUN" -eq 1 ]]; then
                run_cmd "${priv[@]}" xbps-install -Sy "${pkgs[@]}"
                return 0
            fi
            if ! "${priv[@]}" xbps-install -Sy "${pkgs[@]}"; then
                echo "==> Retrying Void xbps packages individually..."
                for p in "${pkgs[@]}"; do
                    "${priv[@]}" xbps-install -Sy "$p" >/dev/null 2>&1 \
                        || echo "  NOTE: skipped unavailable xbps package: $p" >&2
                done
            fi
            ;;
    esac
}

build_upstream_wayland_stack() {
    local priv=()
    if [[ "$EUID" -ne 0 ]]; then
        priv=(sudo)
    fi
    if [[ "$NO_SYSTEM" -eq 1 || "$SKIP_UPSTREAM_BUILD" -eq 1 ]]; then
        return 0
    fi

    local need_mango=0 need_qs=0 need_awww=0 need_matugen=0
    command -v mango >/dev/null 2>&1 || need_mango=1
    command -v qs >/dev/null 2>&1 || need_qs=1
    (command -v awww >/dev/null 2>&1 || command -v swww >/dev/null 2>&1) || need_awww=1
    command -v matugen >/dev/null 2>&1 || need_matugen=1

    if [[ "$need_mango" -eq 0 && "$need_qs" -eq 0 && "$need_awww" -eq 0 && "$need_matugen" -eq 0 ]]; then
        return 0
    fi

    if [[ "$need_awww" -eq 1 || "$need_matugen" -eq 1 ]]; then
        ensure_rust_toolchain
        refresh_user_path
    fi

    if [[ "$DRY_RUN" -eq 1 ]]; then
        local missing_up=()
        [[ "$need_mango" -eq 1 ]] && missing_up+=("scenefx+mangowm")
        [[ "$need_qs" -eq 1 ]] && missing_up+=("quickshell")
        [[ "$need_awww" -eq 1 ]] && missing_up+=("awww")
        [[ "$need_matugen" -eq 1 ]] && missing_up+=("matugen")
        echo "  [dry-run] build/install missing upstream stack: ${missing_up[*]}"
        return 0
    fi

    if ! command -v git >/dev/null 2>&1; then
        echo "WARNING: 'git' unavailable; skipping upstream Wayland stack source build." >&2
        return 0
    fi

    if [[ "$need_matugen" -eq 1 ]] && command -v cargo >/dev/null 2>&1; then
        echo "==> Installing matugen via cargo"
        cargo install --locked matugen || true
        if [[ -x "$HOME/.cargo/bin/matugen" && ! -e "$HOME/.local/bin/matugen" ]]; then
            mkdir -p "$HOME/.local/bin"
            ln -sfn "$HOME/.cargo/bin/matugen" "$HOME/.local/bin/matugen"
        fi
        refresh_user_path
    fi

    local work_dir=""
    work_dir="$(mktemp -d)"

    local multiarch="" pc_path="/usr/local/lib/pkgconfig:/usr/local/lib64/pkgconfig:/usr/local/share/pkgconfig"
    if command -v dpkg-architecture >/dev/null 2>&1; then
        multiarch="$(dpkg-architecture -qDEB_HOST_MULTIARCH 2>/dev/null || true)"
    fi
    if [[ -n "$multiarch" ]]; then
        pc_path="/usr/local/lib/${multiarch}/pkgconfig:${pc_path}"
    fi
    local full_pc_path="${pc_path}${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

    if [[ "$need_mango" -eq 1 ]] && command -v meson >/dev/null 2>&1 && command -v ninja >/dev/null 2>&1; then
        echo "==> Building SceneFX + MangoWC from upstream source"
        if git clone --depth=1 https://github.com/wlrfx/scenefx.git "$work_dir/scenefx" \
            && (cd "$work_dir/scenefx" && PKG_CONFIG_PATH="$full_pc_path" meson setup build --prefix=/usr/local && ninja -C build && "${priv[@]}" ninja -C build install); then
            if [[ -n "$multiarch" && -d "/usr/local/lib/${multiarch}" ]]; then
                local ld_conf="/etc/ld.so.conf.d/aurora-local.conf"
                if [[ ! -f "$ld_conf" ]] || ! grep -Fxq "/usr/local/lib/${multiarch}" "$ld_conf" 2>/dev/null; then
                    printf '/usr/local/lib\n/usr/local/lib/%s\n' "$multiarch" | "${priv[@]}" tee "$ld_conf" >/dev/null || true
                fi
            fi
            "${priv[@]}" ldconfig >/dev/null 2>&1 || true
            if git clone --depth=1 https://github.com/mangowm/mango.git "$work_dir/mangowc" \
                && (cd "$work_dir/mangowc" && PKG_CONFIG_PATH="$full_pc_path" meson setup build --prefix=/usr/local && ninja -C build && "${priv[@]}" ninja -C build install); then
                "${priv[@]}" ldconfig >/dev/null 2>&1 || true
            fi
        fi
    fi

    if [[ "$need_qs" -eq 1 ]] && command -v cmake >/dev/null 2>&1 && command -v ninja >/dev/null 2>&1; then
        echo "==> Building Quickshell from upstream source"
        local qs_cmake_args=(-GNinja -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr/local)
        if ! (command -v pkg-config >/dev/null 2>&1 && pkg-config --exists cpptrace 2>/dev/null) && [[ ! -d /usr/include/cpptrace ]]; then
            qs_cmake_args+=(-DCRASH_REPORTER=OFF)
        fi
        if git clone --depth=1 https://git.outfoxxed.me/outfoxxed/quickshell.git "$work_dir/quickshell" \
            && (cd "$work_dir/quickshell" && cmake "${qs_cmake_args[@]}" && cmake --build build && "${priv[@]}" cmake --install build); then
            :
        fi
    fi

    if [[ "$need_awww" -eq 1 ]] && command -v cargo >/dev/null 2>&1; then
        echo "==> Building awww wallpaper daemon from upstream source"
        if git clone --depth=1 https://codeberg.org/LGFae/awww.git "$work_dir/awww" \
            && (cd "$work_dir/awww" && cargo build --release --locked && "${priv[@]}" install -Dm755 target/release/awww /usr/local/bin/awww && "${priv[@]}" install -Dm755 target/release/awww-daemon /usr/local/bin/awww-daemon); then
            :
        fi
    fi

    rm -rf "$work_dir"
    refresh_user_path
}

install_system_deps() {
    if [[ "$INSTALL_DEPS" -eq 0 ]]; then
        return 0
    fi

    local distro priv=()
    distro="$(detect_distro_family)"
    if [[ "$EUID" -ne 0 ]]; then
        priv=(sudo)
    fi

    case "$distro" in
        nixos)
            echo "==> Installing Aurora dependencies for NixOS"
            local has_sys_bundle=0
            if [[ -x "/run/current-system/sw/bin/aurora-backend" ]] \
                && command -v mango >/dev/null 2>&1 \
                && command -v qs >/dev/null 2>&1 \
                && (command -v awww >/dev/null 2>&1 || command -v swww >/dev/null 2>&1) \
                && command -v matugen >/dev/null 2>&1; then
                has_sys_bundle=1
            fi

            if [[ "$has_sys_bundle" -eq 1 ]]; then
                echo "==> Core NixOS system dependencies already provided by system configuration"
            elif command -v nix >/dev/null 2>&1; then
                local profile_json=""
                profile_json="$(nix --extra-experimental-features "nix-command flakes" profile list --json 2>/dev/null || true)"
                if [[ "$profile_json" == *"aurora-deps"* || "$profile_json" == *"aurora-shell-deps"* ]]; then
                    echo "==> Updating existing Nix user profile bundle (aurora-deps)"
                    run_cmd nix --extra-experimental-features "nix-command flakes" profile upgrade aurora-deps \
                        || run_cmd nix --extra-experimental-features "nix-command flakes" profile install --accept-flake-config "$SCRIPT_DIR#aurora-deps" || true
                else
                    echo "==> Installing complete flake bundle ($SCRIPT_DIR#aurora-deps) into Nix user profile (no root required)"
                    if ! run_cmd nix --extra-experimental-features "nix-command flakes" profile install --accept-flake-config "$SCRIPT_DIR#aurora-deps"; then
                        echo "WARNING: Flake install failed; attempting nixpkgs nix-env fallback for core utilities." >&2
                        if command -v nix-env >/dev/null 2>&1; then
                            run_cmd nix-env -iA \
                                nixpkgs.python3 nixpkgs.git nixpkgs.curl nixpkgs.foot \
                                nixpkgs.wlr-randr nixpkgs.grim nixpkgs.slurp nixpkgs.wl-clipboard \
                                nixpkgs.brightnessctl nixpkgs.libnotify nixpkgs.playerctl \
                                nixpkgs.matugen nixpkgs.ffmpeg nixpkgs.mpv nixpkgs.hunspell \
                                nixpkgs.zsh nixpkgs.fzf nixpkgs.zoxide \
                                nixpkgs.eza nixpkgs.bat nixpkgs.fd nixpkgs.ripgrep nixpkgs.fastfetch || true
                        fi
                        echo "  Tip: For declarative NixOS setup, add this repo as a flake input and set programs.aurora-shell.enable = true;"
                    fi
                fi
            elif command -v nix-env >/dev/null 2>&1; then
                run_cmd nix-env -iA \
                    nixpkgs.python3 nixpkgs.git nixpkgs.curl nixpkgs.foot \
                    nixpkgs.wlr-randr nixpkgs.grim nixpkgs.slurp nixpkgs.wl-clipboard \
                    nixpkgs.brightnessctl nixpkgs.libnotify nixpkgs.playerctl \
                    nixpkgs.matugen nixpkgs.ffmpeg nixpkgs.mpv nixpkgs.hunspell \
                    nixpkgs.zsh nixpkgs.fzf nixpkgs.zoxide \
                    nixpkgs.eza nixpkgs.bat nixpkgs.fd nixpkgs.ripgrep nixpkgs.fastfetch || true
            else
                echo "WARNING: 'nix' / 'nix-env' command not found on NixOS." >&2
            fi
            refresh_user_path
            install_zsh_plugins
            return 0
            ;;
        cachyos|arch)
            if [[ "$NO_SYSTEM" -eq 1 ]]; then
                echo "==> Skipping root pacman/AUR dependency installation (--no-system)"
                install_zsh_plugins
                return 0
            fi
            local arch_pkgs=(
                base-devel pkgconf cmake meson ninja
                python git foot curl jq bc socat
                wlr-randr grim slurp wl-clipboard brightnessctl libnotify
                pipewire wireplumber pipewire-pulse pipewire-alsa pipewire-jack playerctl pavucontrol cava
                xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk xdg-user-dirs xdg-utils
                dbus polkit polkit-gnome gnome-keyring udisks2 gvfs rtkit
                adw-gtk-theme papirus-icon-theme qt6ct rust
                pacman-contrib fontconfig sddm networkmanager bluez bluez-utils avahi upower flatpak matugen
                qt6-declarative qt6-wayland qt6-svg qt6-imageformats qt6-multimedia qt6-5compat
                gst-plugins-base gst-plugins-good gst-plugins-bad gst-libav ffmpeg mpv
                hunspell hunspell-en_us
                wlsunset wf-recorder hyprpicker satty swaylock zip unzip p7zip
                ttf-ibm-plex ttf-jetbrains-mono ttf-nerd-fonts-symbols noto-fonts noto-fonts-emoji
                zsh zsh-autosuggestions zsh-syntax-highlighting fzf zoxide eza bat fd ripgrep starship yazi fastfetch
            )
            if ! has_any_browser; then
                arch_pkgs+=(firefox)
            fi
            local repo_arch=() missing_aur=() pkg
            for pkg in "${arch_pkgs[@]}"; do
                case "$pkg" in
                    rust)
                        if pacman -Q rust >/dev/null 2>&1 || pacman -Q rustup >/dev/null 2>&1 || command -v cargo >/dev/null 2>&1; then
                            continue
                        fi
                        ;;
                    matugen)
                        if pacman -Q matugen >/dev/null 2>&1 || pacman -Q matugen-bin >/dev/null 2>&1 || command -v matugen >/dev/null 2>&1; then
                            continue
                        fi
                        ;;
                    *)
                        if pacman -Q "$pkg" >/dev/null 2>&1; then
                            continue
                        fi
                        ;;
                esac
                if [[ "$DRY_RUN" -eq 1 ]] || ! command -v pacman >/dev/null 2>&1 || pacman -Si "$pkg" >/dev/null 2>&1; then
                    repo_arch+=("$pkg")
                else
                    missing_aur+=("$pkg")
                fi
            done
            if [[ "${#repo_arch[@]}" -gt 0 ]]; then
                echo "==> Installing missing $distro packages via pacman: ${repo_arch[*]}"
                install_pkg_batch_resilient pacman "${repo_arch[@]}"
            else
                echo "==> All official Arch/CachyOS dependencies are already installed"
            fi

            if ! pacman -Q mangowm >/dev/null 2>&1 && ! pacman -Q mangowm-git >/dev/null 2>&1 && ! command -v mango >/dev/null 2>&1; then
                if command -v pacman >/dev/null 2>&1 && pacman -Si mangowm >/dev/null 2>&1; then
                    install_pkg_batch_resilient pacman mangowm
                else
                    missing_aur+=("mangowm")
                fi
            fi
            if ! pacman -Q quickshell >/dev/null 2>&1 && ! pacman -Q quickshell-git >/dev/null 2>&1 && ! command -v qs >/dev/null 2>&1; then
                if command -v pacman >/dev/null 2>&1 && pacman -Si quickshell >/dev/null 2>&1; then
                    install_pkg_batch_resilient pacman quickshell
                else
                    missing_aur+=("quickshell")
                fi
            fi
            if ! pacman -Q awww-git >/dev/null 2>&1 && ! pacman -Q awww >/dev/null 2>&1 && ! command -v awww >/dev/null 2>&1 && ! command -v swww >/dev/null 2>&1; then
                missing_aur+=("awww-git")
            fi

            if [[ "${#missing_aur[@]}" -gt 0 ]]; then
                local aur_helper=""
                if command -v paru >/dev/null 2>&1; then
                    aur_helper="paru"
                elif command -v yay >/dev/null 2>&1; then
                    aur_helper="yay"
                fi
                if [[ -z "$aur_helper" && "$EUID" -ne 0 ]]; then
                    echo "==> Bootstrapping paru AUR helper for: ${missing_aur[*]}"
                    run_cmd "${priv[@]}" pacman -S --needed --noconfirm base-devel git || true
                    if [[ "$DRY_RUN" -eq 1 ]]; then
                        echo "  [dry-run] git clone https://aur.archlinux.org/paru-bin.git /tmp/aurora-paru-bin && makepkg -si --noconfirm"
                        aur_helper="paru"
                    else
                        local tmp_aur=""
                        tmp_aur="$(mktemp -d)"
                        if git clone --depth=1 https://aur.archlinux.org/paru-bin.git "$tmp_aur/paru-bin" \
                            && (cd "$tmp_aur/paru-bin" && makepkg -si --noconfirm); then
                            command -v paru >/dev/null 2>&1 && aur_helper="paru"
                        fi
                        rm -rf "$tmp_aur"
                    fi
                fi
                if [[ -n "$aur_helper" ]]; then
                    echo "==> Installing missing AUR packages via $aur_helper: ${missing_aur[*]}"
                    install_pkg_batch_resilient "$aur_helper" "${missing_aur[@]}"
                else
                    echo "NOTE: AUR helper unavailable; missing packages will be built from source if supported: ${missing_aur[*]}" >&2
                fi
            fi
            refresh_user_path
            build_upstream_wayland_stack
            ;;
        fedora)
            if [[ "$NO_SYSTEM" -eq 1 ]]; then
                echo "==> Skipping root dnf dependency installation (--no-system)"
                install_zsh_plugins
                return 0
            fi
            local dnf_bin="dnf"
            local dnf_plugins_pkg="dnf-plugins-core"
            if command -v dnf5 >/dev/null 2>&1; then
                dnf_bin="dnf5"
                dnf_plugins_pkg="dnf5-plugins"
            fi
            if ! command -v mango >/dev/null 2>&1 || ! command -v qs >/dev/null 2>&1 || (! command -v awww >/dev/null 2>&1 && ! command -v swww >/dev/null 2>&1); then
                if ! rpm -q "$dnf_plugins_pkg" >/dev/null 2>&1; then
                    run_cmd "${priv[@]}" "$dnf_bin" install -y "$dnf_plugins_pkg" || true
                fi
                echo "==> Ensuring Fedora COPR repositories (MangoWC, Quickshell, awww)"
                run_cmd "${priv[@]}" "$dnf_bin" copr enable -y dennemann/MangoWC || true
                run_cmd "${priv[@]}" "$dnf_bin" copr enable -y errornointernet/quickshell || true
                run_cmd "${priv[@]}" "$dnf_bin" copr enable -y scottames/awww || true
            fi
            if ! rpm -q rpmfusion-free-release >/dev/null 2>&1; then
                local fed_ver=""
                fed_ver="$(rpm -E %fedora 2>/dev/null || true)"
                if [[ -n "$fed_ver" ]]; then
                    echo "==> Enabling RPM Fusion Free for multimedia codecs & ffmpeg"
                    run_cmd "${priv[@]}" "$dnf_bin" install -y "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fed_ver}.noarch.rpm" || true
                fi
            fi
            local fed_pkgs=(
                mangowc quickshell awww
                python3 git foot curl jq bc socat wlr-randr grim slurp wl-clipboard
                brightnessctl libnotify dbus polkit polkit-gnome gnome-keyring udisks2 gvfs rtkit
                pipewire pipewire-pulseaudio pipewire-alsa pipewire-jack-audio-connection-kit wireplumber playerctl cava
                xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk xdg-user-dirs xdg-utils
                adw-gtk3-theme papirus-icon-theme jetbrains-mono-fonts ibm-plex-sans-fonts ibm-plex-mono-fonts
                google-noto-sans-fonts google-noto-emoji-fonts fontconfig wf-recorder starship eza
                sddm NetworkManager bluez avahi-tools upower flatpak
                ffmpeg ffmpeg-free mpv hunspell hunspell-en gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugins-bad-free gstreamer1-plugin-libav
                qt6-qtdeclarative qt6-qtwayland qt6-qtsvg qt6-qtimageformats qt6-qtmultimedia qt6-qt5compat cargo rust
                zsh zsh-autosuggestions zsh-syntax-highlighting fzf zoxide bat fd-find ripgrep fastfetch yazi
                wlsunset satty swappy hyprpicker pavucontrol qt6ct swaylock zip unzip p7zip p7zip-plugins
                gcc gcc-c++ pkgconf-pkg-config cmake meson ninja-build
            )
            if ! has_any_browser; then
                fed_pkgs+=(firefox)
            fi
            local missing_fed=() pkg
            for pkg in "${fed_pkgs[@]}"; do
                case "$pkg" in
                    mangowc) command -v mango >/dev/null 2>&1 && continue ;;
                    quickshell) command -v qs >/dev/null 2>&1 && continue ;;
                    awww) (command -v awww >/dev/null 2>&1 || command -v swww >/dev/null 2>&1) && continue ;;
                    cargo|rust) command -v cargo >/dev/null 2>&1 && command -v rustc >/dev/null 2>&1 && continue ;;
                    ffmpeg-free) command -v ffmpeg >/dev/null 2>&1 && continue ;;
                esac
                if rpm -q "$pkg" >/dev/null 2>&1; then
                    continue
                fi
                missing_fed+=("$pkg")
            done
            if [[ "${#missing_fed[@]}" -gt 0 ]]; then
                echo "==> Installing missing Fedora packages via $dnf_bin: ${missing_fed[*]}"
                install_pkg_batch_resilient "$dnf_bin" "${missing_fed[@]}"
            else
                echo "==> All Fedora RPM dependencies are already installed"
            fi
            refresh_user_path
            build_upstream_wayland_stack
            ;;
        debian)
            if [[ "$NO_SYSTEM" -eq 1 ]]; then
                echo "==> Skipping root apt dependency installation (--no-system)"
                install_zsh_plugins
                ensure_debian_cli_shims
                return 0
            fi
            echo "==> Updating APT package metadata"
            run_cmd "${priv[@]}" env DEBIAN_FRONTEND=noninteractive apt-get update -qq || true
            local deb_pkgs=(
                python3 git curl foot jq bc socat wlr-randr grim slurp wl-clipboard
                brightnessctl libnotify-bin dbus-user-session polkitd pkexec gnome-keyring udisks2 gvfs rtkit
                pipewire wireplumber pipewire-pulse pipewire-alsa pipewire-jack
                pulseaudio-utils playerctl cava xdg-desktop-portal
                xdg-desktop-portal-wlr xdg-desktop-portal-gtk xdg-user-dirs fontconfig xdg-utils
                sddm network-manager bluez avahi-utils upower flatpak xwayland
                ffmpeg mpv hunspell hunspell-en-us fonts-noto-core fonts-noto-color-emoji
                gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-libav
                adwaita-icon-theme papirus-icon-theme zip unzip p7zip-full pavucontrol qt6ct swaylock wlsunset wf-recorder swappy
                zsh zsh-autosuggestions zsh-syntax-highlighting fzf zoxide eza
                bat fd-find ripgrep fastfetch starship yazi
                qt6-wayland qt6-qpa-plugins libqt6svg6 qt6-svg-plugins qt6-image-formats-plugins
                qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts
                qml6-module-qtquick-window qml6-module-qtquick-effects qml6-module-qtmultimedia
                qml6-module-qt5compat-graphicaleffects
            )
            if [[ "$SKIP_FONTS" -eq 1 ]]; then
                deb_pkgs+=(fonts-ibm-plex fonts-jetbrains-mono)
            fi

            local is_pure_debian=0
            if [[ -r /etc/os-release ]] && grep -qiE '^ID="?debian"?' /etc/os-release 2>/dev/null; then
                is_pure_debian=1
            fi

            local qs_from_apt=0 mango_from_apt=0 awww_from_apt=0 matugen_from_apt=0
            if [[ "$DRY_RUN" -eq 1 ]]; then
                deb_pkgs+=(policykit-1-gnome)
                if ! has_any_browser; then
                    if [[ "$is_pure_debian" -eq 1 ]]; then
                        deb_pkgs+=(firefox-esr)
                    else
                        deb_pkgs+=(firefox)
                    fi
                fi
            else
                if apt-cache show adw-gtk3 >/dev/null 2>&1; then
                    deb_pkgs+=(adw-gtk3)
                fi
                if apt-cache show policykit-1-gnome >/dev/null 2>&1; then
                    deb_pkgs+=(policykit-1-gnome)
                elif apt-cache show mate-polkit >/dev/null 2>&1; then
                    deb_pkgs+=(mate-polkit)
                elif apt-cache show polkit-kde-agent-1 >/dev/null 2>&1; then
                    deb_pkgs+=(polkit-kde-agent-1)
                fi
                if ! has_any_browser; then
                    if [[ "$is_pure_debian" -eq 1 ]]; then
                        if apt-cache show firefox-esr >/dev/null 2>&1; then
                            deb_pkgs+=(firefox-esr)
                        elif apt-cache show firefox >/dev/null 2>&1; then
                            deb_pkgs+=(firefox)
                        elif apt-cache show chromium >/dev/null 2>&1; then
                            deb_pkgs+=(chromium)
                        fi
                    else
                        if apt-cache show firefox >/dev/null 2>&1; then
                            deb_pkgs+=(firefox)
                        elif apt-cache show firefox-esr >/dev/null 2>&1; then
                            deb_pkgs+=(firefox-esr)
                        elif apt-cache show chromium >/dev/null 2>&1; then
                            deb_pkgs+=(chromium)
                        fi
                    fi
                fi
                if ! command -v qs >/dev/null 2>&1 && apt-cache show quickshell >/dev/null 2>&1; then
                    deb_pkgs+=(quickshell)
                    qs_from_apt=1
                fi
                if ! command -v mango >/dev/null 2>&1; then
                    if apt-cache show mangowm >/dev/null 2>&1; then
                        deb_pkgs+=(mangowm)
                        mango_from_apt=1
                    elif apt-cache show mangowc >/dev/null 2>&1; then
                        deb_pkgs+=(mangowc)
                        mango_from_apt=1
                    fi
                fi
                if ! command -v awww >/dev/null 2>&1 && ! command -v swww >/dev/null 2>&1; then
                    if apt-cache show awww >/dev/null 2>&1; then
                        deb_pkgs+=(awww)
                        awww_from_apt=1
                    elif apt-cache show swww >/dev/null 2>&1; then
                        deb_pkgs+=(swww)
                        awww_from_apt=1
                    fi
                fi
                if ! command -v matugen >/dev/null 2>&1 && apt-cache show matugen >/dev/null 2>&1; then
                    deb_pkgs+=(matugen)
                    matugen_from_apt=1
                fi
            fi

            local need_rust_deb=0
            if [[ "$SKIP_BUILD" -eq 0 ]]; then
                need_rust_deb=1
            elif [[ "$SKIP_UPSTREAM_BUILD" -eq 0 ]]; then
                if { ! command -v awww >/dev/null 2>&1 && ! command -v swww >/dev/null 2>&1 && [[ "$awww_from_apt" -eq 0 ]]; } \
                    || { ! command -v matugen >/dev/null 2>&1 && [[ "$matugen_from_apt" -eq 0 ]]; }; then
                    need_rust_deb=1
                fi
            fi
            if [[ "$need_rust_deb" -eq 1 ]]; then
                deb_pkgs+=(cargo rustc)
            fi

            if [[ "$SKIP_UPSTREAM_BUILD" -eq 0 ]]; then
                if ! command -v mango >/dev/null 2>&1 && [[ "$mango_from_apt" -eq 0 ]]; then
                    deb_pkgs+=(
                        build-essential pkg-config meson ninja-build scdoc hwdata
                        wayland-protocols libwayland-dev libdrm-dev libgbm-dev
                        libxkbcommon-dev libpixman-1-dev libinput-dev libseat-dev libudev-dev
                        libegl-dev libgles-dev libvulkan-dev vulkan-headers
                        libcjson-dev libpcre2-dev libpango1.0-dev libcairo2-dev
                        libdisplay-info-dev libliftoff-dev
                        libxcb1-dev libxcb-icccm4-dev libxcb-composite0-dev libxcb-render-util0-dev
                        libxcb-res0-dev libxcb-errors-dev libxcb-ewmh-dev libxcb-xinput-dev libxcb-randr0-dev
                    )
                    local wlr_cand="" wlr_pkg=""
                    for wlr_cand in libwlroots-0.20-dev libwlroots-0.19-dev libwlroots-0.18-dev libwlroots-dev; do
                        if apt-cache show "$wlr_cand" >/dev/null 2>&1; then
                            wlr_pkg="$wlr_cand"
                            break
                        fi
                    done
                    if [[ -z "$wlr_pkg" && "$DRY_RUN" -eq 1 ]]; then
                        wlr_pkg="libwlroots-dev"
                    fi
                    if [[ -n "$wlr_pkg" ]]; then
                        deb_pkgs+=("$wlr_pkg")
                    fi
                fi
                if ! command -v qs >/dev/null 2>&1 && [[ "$qs_from_apt" -eq 0 ]]; then
                    deb_pkgs+=(
                        build-essential pkg-config cmake ninja-build wayland-protocols libwayland-dev
                        qt6-base-dev qt6-base-private-dev qt6-declarative-dev qt6-declarative-private-dev
                        qt6-wayland-dev qt6-wayland-private-dev qt6-tools-dev qt6-tools-dev-tools
                        qt6-shadertools-dev qt6-svg-dev qt6-multimedia-dev
                        libpam0g-dev libpipewire-0.3-dev libjemalloc-dev libcli11-dev
                        libdrm-dev libgbm-dev libdbus-1-dev libpolkit-gobject-1-dev libpolkit-agent-1-dev
                        spirv-tools glslang-tools
                    )
                    if [[ "$DRY_RUN" -eq 0 ]] && apt-cache show libcpptrace-dev >/dev/null 2>&1; then
                        deb_pkgs+=(libcpptrace-dev)
                    fi
                fi
            fi

            local -A _seen_deb=()
            local missing_deb=() unavailable_deb=() pkg
            for pkg in "${deb_pkgs[@]}"; do
                if [[ -n "${_seen_deb[$pkg]:-}" ]]; then
                    continue
                fi
                _seen_deb["$pkg"]=1
                case "$pkg" in
                    cargo|rustc)
                        if command -v cargo >/dev/null 2>&1 && command -v rustc >/dev/null 2>&1; then
                            continue
                        fi
                        ;;
                esac
                if dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null | grep -q "install ok installed"; then
                    continue
                fi
                if [[ "$DRY_RUN" -eq 1 ]] || apt-cache show "$pkg" >/dev/null 2>&1; then
                    missing_deb+=("$pkg")
                else
                    unavailable_deb+=("$pkg")
                fi
            done
            if [[ "${#unavailable_deb[@]}" -gt 0 ]]; then
                echo "  NOTE: Skipping unavailable APT packages for this release: ${unavailable_deb[*]}"
            fi
            if [[ "${#missing_deb[@]}" -gt 0 ]]; then
                echo "==> Installing missing Debian/Ubuntu packages via apt-get: ${missing_deb[*]}"
                install_pkg_batch_resilient apt "${missing_deb[@]}"
            else
                echo "==> All available Debian/Ubuntu APT dependencies are already installed"
            fi
            refresh_user_path
            ensure_debian_cli_shims
            build_upstream_wayland_stack
            ;;
        gentoo)
            if [[ "$NO_SYSTEM" -eq 1 ]]; then
                echo "==> Skipping root Portage dependency installation (--no-system)"
                install_zsh_plugins
                return 0
            fi
            local gentoo_checks=(
                "gui-wm/mangowm|mango"
                "gui-apps/quickshell|qs"
                "x11-misc/matugen|matugen"
                "gui-apps/awww|awww,swww"
                "gui-apps/wlr-randr|wlr-randr"
                "gui-apps/foot|foot"
                "gui-apps/grim|grim"
                "gui-apps/slurp|slurp"
                "gui-apps/wl-clipboard|wl-copy"
                "gui-apps/wlsunset|wlsunset"
                "gui-apps/wf-recorder|wf-recorder"
                "gui-apps/satty|satty"
                "gui-apps/swaylock|swaylock"
                "app-misc/brightnessctl|brightnessctl"
                "x11-libs/libnotify|notify-send"
                "net-misc/curl|curl"
                "app-misc/jq|jq"
                "sys-devel/bc|bc"
                "media-video/pipewire|pactl"
                "media-video/wireplumber|wireplumber"
                "media-sound/playerctl|playerctl"
                "media-sound/pavucontrol|pavucontrol"
                "media-sound/cava|cava"
                "sys-apps/xdg-desktop-portal|"
                "gui-libs/xdg-desktop-portal-wlr|"
                "sys-apps/xdg-desktop-portal-gtk|"
                "x11-misc/xdg-user-dirs|xdg-user-dirs-update"
                "sys-auth/polkit|pkexec"
                "gnome-base/gnome-keyring|gnome-keyring-daemon"
                "gnome-extra/polkit-gnome|"
                "sys-fs/udisks|udisksctl"
                "gnome-base/gvfs|"
                "x11-misc/sddm|sddm"
                "net-misc/networkmanager|nmcli"
                "net-wireless/bluez|bluetoothctl"
                "net-dns/avahi|avahi-publish"
                "sys-power/upower|upower"
                "media-video/ffmpeg|ffmpeg"
                "media-video/mpv|mpv"
                "app-text/hunspell|hunspell"
                "app-dicts/myspell-en|"
                "sys-apps/flatpak|flatpak"
                "dev-lang/rust|cargo"
                "dev-qt/qtdeclarative|"
                "dev-qt/qtwayland|"
                "dev-qt/qtsvg|"
                "dev-qt/qtimageformats|"
                "dev-qt/qtmultimedia|"
                "dev-qt/qt5compat|"
                "x11-misc/qt6ct|qt6ct"
                "x11-themes/adw-gtk3|"
                "x11-themes/papirus-icon-theme|"
                "media-fonts/ibm-plex|"
                "media-fonts/jetbrains-mono|"
                "media-fonts/symbols-nerd-font|"
                "media-fonts/noto-emoji|"
                "app-shells/zsh|zsh"
                "app-shells/fzf|fzf"
                "app-shells/zoxide|zoxide"
                "sys-apps/eza|eza"
                "sys-apps/bat|bat"
                "sys-apps/fd|fd"
                "sys-apps/ripgrep|rg"
                "app-shells/starship|starship"
                "app-misc/yazi|yazi"
                "app-misc/fastfetch|fastfetch"
                "media-libs/fontconfig|fc-cache"
                "x11-misc/xdg-utils|xdg-open"
                "dev-vcs/git|git"
                "dev-lang/python|python3"
                "app-arch/zip|zip"
                "app-arch/unzip|unzip"
                "app-arch/p7zip|7z"
            )
            if command -v rc-service >/dev/null 2>&1; then
                gentoo_checks+=("sys-auth/elogind|loginctl")
            fi
            if ! has_any_browser; then
                gentoo_checks+=("www-client/firefox-bin|firefox")
            fi
            local missing_gentoo=() entry atom cmds c cat pkg matched
            for entry in "${gentoo_checks[@]}"; do
                atom="${entry%%|*}"
                cmds="${entry#*|}"
                matched=0
                if [[ -n "$cmds" ]]; then
                    IFS=',' read -r -a _cmd_arr <<< "$cmds"
                    for c in "${_cmd_arr[@]}"; do
                        if command -v "$c" >/dev/null 2>&1; then
                            matched=1
                            break
                        fi
                    done
                fi
                if [[ "$matched" -eq 0 ]]; then
                    cat="${atom%%/*}"
                    pkg="${atom#*/}"
                    if compgen -G "/var/db/pkg/${cat}/${pkg}-[0-9]*" >/dev/null 2>&1; then
                        matched=1
                    fi
                fi
                if [[ "$matched" -eq 0 ]]; then
                    missing_gentoo+=("$atom")
                fi
            done
            if [[ "${#missing_gentoo[@]}" -gt 0 ]]; then
                if [[ ! -d /var/db/repos/guru ]] && command -v eselect >/dev/null 2>&1; then
                    echo "==> Enabling Gentoo GURU overlay for MangoWC/Quickshell/awww"
                    run_cmd "${priv[@]}" eselect repository enable guru || true
                    run_cmd "${priv[@]}" emaint sync -r guru || true
                fi
                echo "==> Installing missing Gentoo packages via emerge: ${missing_gentoo[*]}"
                install_pkg_batch_resilient emerge "${missing_gentoo[@]}"
            else
                echo "==> All core Gentoo dependencies are already installed"
            fi
            refresh_user_path
            build_upstream_wayland_stack
            ;;
        opensuse)
            if [[ "$NO_SYSTEM" -eq 1 ]]; then
                echo "==> Skipping root zypper dependency installation (--no-system)"
                install_zsh_plugins
                return 0
            fi
            local suse_pkgs=(
                python3 git curl foot jq bc socat wlr-randr grim slurp wl-clipboard
                brightnessctl libnotify-tools polkit polkit-gnome gnome-keyring udisks2 gvfs rtkit
                pipewire pipewire-pulseaudio pipewire-alsa pipewire-jack wireplumber playerctl cava
                xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk xdg-user-dirs
                sddm NetworkManager bluez avahi-tools upower flatpak
                ffmpeg mpv hunspell myspell-en_US
                qt6-declarative-imports qt6-wayland libQt6Svg6 qt6-svg qt6-imageformats qt6-multimedia qt6-qt5compat-imports cargo rust
                adw-gtk3 papirus-icon-theme google-noto-coloremoji-fonts
                zsh fzf zoxide eza bat fd ripgrep starship yazi fastfetch
                wlsunset wf-recorder swaylock swappy pavucontrol qt6ct zip unzip 7zip
                gcc-c++ pkg-config cmake meson ninja
            )
            if ! has_any_browser; then
                suse_pkgs+=(MozillaFirefox)
            fi
            echo "==> Installing Aurora dependencies for openSUSE via zypper"
            install_pkg_batch_resilient zypper "${suse_pkgs[@]}"
            refresh_user_path
            build_upstream_wayland_stack
            ;;
        void)
            if [[ "$NO_SYSTEM" -eq 1 ]]; then
                echo "==> Skipping root xbps dependency installation (--no-system)"
                install_zsh_plugins
                return 0
            fi
            local void_pkgs=(
                python3 git curl foot jq bc socat wlr-randr grim slurp wl-clipboard
                brightnessctl libnotify dbus elogind polkit polkit-gnome gnome-keyring udisks2 gvfs rtkit
                pipewire alsa-pipewire libjack-pipewire wireplumber playerctl cava
                xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk xdg-user-dirs xdg-utils
                sddm NetworkManager bluez avahi-tools upower flatpak
                ffmpeg mpv hunspell hunspell-en_US
                qt6-declarative qt6-wayland qt6-svg qt6-imageformats qt6-multimedia qt6-5compat cargo rust
                adw-gtk3 papirus-icon-theme noto-fonts-emoji
                zsh zsh-autosuggestions zsh-syntax-highlighting fzf zoxide eza bat fd ripgrep starship yazi fastfetch
                wlsunset wf-recorder swaylock swappy pavucontrol qt6ct zip unzip p7zip
                base-devel cmake meson ninja pkg-config
            )
            if ! has_any_browser; then
                void_pkgs+=(firefox)
            fi
            echo "==> Installing Aurora dependencies for Void Linux via xbps-install"
            install_pkg_batch_resilient xbps "${void_pkgs[@]}"
            refresh_user_path
            build_upstream_wayland_stack
            ;;
        *)
            echo "==> Automatic distro package mapping unavailable for '$distro'; attempting rustup + upstream builds if available."
            if [[ "$NO_SYSTEM" -eq 0 ]]; then
                build_upstream_wayland_stack
            fi
            ;;
    esac
    refresh_user_path
    install_zsh_plugins
}

check_dependencies() {
    local missing_required=()
    local missing_optional=()
    local present_tools=()
    local cmd

    if ! command -v python3 >/dev/null 2>&1; then
        missing_required+=("python3")
    else
        present_tools+=("python3")
    fi

    for cmd in mango qs matugen wlr-randr grim slurp wl-copy pactl fc-cache zsh; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing_optional+=("$cmd")
        else
            present_tools+=("$cmd")
        fi
    done

    if ! command -v awww >/dev/null 2>&1 && ! command -v swww >/dev/null 2>&1; then
        missing_optional+=("awww (or swww)")
    else
        present_tools+=("wallpaper-daemon")
    fi

    local distro
    distro="$(detect_distro_family)"
    if [[ "$CHECK_ONLY" -eq 1 ]]; then
        echo "==> Aurora Shell Setup Preflight Check"
        echo "  Distro family : $distro"
        if [[ -d /run/systemd/system ]]; then
            echo "  Init system   : systemd"
        elif command -v rc-status >/dev/null 2>&1 || [[ -d /run/openrc ]]; then
            echo "  Init system   : OpenRC"
        else
            echo "  Init system   : other"
        fi
        if command -v cargo >/dev/null 2>&1 && command -v rustc >/dev/null 2>&1; then
            echo "  Rust toolchain: $(rustc --version 2>/dev/null || echo present)"
        else
            echo "  Rust toolchain: missing (install cargo/rustc to build backends)"
        fi
        echo "  Found tools   : ${present_tools[*]:-none}"
        echo "  Missing opt   : ${missing_optional[*]:-none}"
        if [[ "${#missing_required[@]}" -gt 0 ]]; then
            echo "  Missing req   : ${missing_required[*]}" >&2
            return 1
        fi
        echo "  Preflight OK."
        return 0
    fi

    if [[ "$SKIP_BUILD" -eq 0 && ( -f "$SCRIPT_DIR/rust/aurora-fm/Cargo.toml" || -f "$SCRIPT_DIR/rust/aurora-backend/Cargo.toml" || -f "$SCRIPT_DIR/rust/aurora-powerd/Cargo.toml" || -f "$SCRIPT_DIR/rust/aurora-editor/Cargo.toml" || -f "$SCRIPT_DIR/rust/aurora-player/Cargo.toml" || -f "$SCRIPT_DIR/rust/aurora-link/Cargo.toml" ) ]]; then
        if ! command -v cargo >/dev/null 2>&1 || ! command -v rustc >/dev/null 2>&1; then
            if [[ "$distro" == "nixos" ]] && command -v aurora-backend >/dev/null 2>&1; then
                echo "  Nix binaries detected on PATH; Rust toolchain not needed."
            elif [[ "$INSTALL_DEPS" -eq 1 ]] && command -v curl >/dev/null 2>&1; then
                echo "==> Rust toolchain not yet installed; will bootstrap via rustup before building backends."
            else
                echo "NOTE: Rust toolchain ('cargo'/'rustc') not found; aurora-{fm,backend,powerd,editor,player} builds will be skipped." >&2
                echo "      NixOS: 'nix profile install .#aurora-deps' | Arch: 'sudo pacman -S rust' | Fedora: 'sudo dnf install cargo rust' | Debian/Ubuntu: 'sudo apt install cargo rustc' | openSUSE: 'sudo zypper in cargo rust' | Void: 'sudo xbps-install -S cargo rust' | Gentoo: 'sudo emerge dev-lang/rust'" >&2
            fi
        fi
    fi

    if [[ "${#missing_optional[@]}" -gt 0 ]]; then
        echo "NOTE: Missing optional/runtime tools: ${missing_optional[*]}" >&2
        echo "      Run './install.sh' (or see README.md for distro package instructions)." >&2
    fi

    local need_sddm_root=0
    if [[ "$INSTALL_SDDM" == "yes" ]] || [[ "$INSTALL_SDDM" == "auto" && ( "$(command -v sddm 2>/dev/null || true)" != "" || -d /usr/share/sddm ) ]]; then
        need_sddm_root=1
    fi
    if [[ ( "$INSTALL_SESSION" -eq 1 || "$need_sddm_root" -eq 1 || "$INSTALL_POWERD" -eq 1 ) && "$NO_SYSTEM" -eq 0 && "$EUID" -ne 0 && "$distro" != "nixos" ]]; then
        if ! command -v sudo >/dev/null 2>&1; then
            missing_required+=("sudo (required for system actions when not root; pass --no-system to skip)")
        fi
    fi

    if [[ "${#missing_required[@]}" -gt 0 ]]; then
        echo "ERROR: Missing required tools: ${missing_required[*]}" >&2
        if [[ "$DRY_RUN" -eq 0 ]]; then
            exit 1
        fi
    fi
}

create_backups() {
    if [[ "$SKIP_BACKUP" -eq 1 ]]; then
        return 0
    fi

    local backed_up=0
    local d sys_file
    for d in "${DIRS[@]}"; do
        if [[ -e "$CONFIG_DIR/$d" ]]; then
            if [[ "$backed_up" -eq 0 ]]; then
                echo "==> Backing up existing configs to $BACKUP_DIR"
                run_cmd mkdir -p "$BACKUP_DIR"
                backed_up=1
            fi
            run_cmd cp -a "$CONFIG_DIR/$d" "$BACKUP_DIR/$d"
        fi
    done

    if [[ "$INSTALL_SESSION" -eq 1 && "$NO_SYSTEM" -eq 0 ]]; then
        for sys_file in /usr/local/bin/mango-session /usr/share/wayland-sessions/mango.desktop; do
            if [[ -e "$sys_file" ]]; then
                if [[ "$backed_up" -eq 0 ]]; then
                    echo "==> Backing up existing configs to $BACKUP_DIR"
                    run_cmd mkdir -p "$BACKUP_DIR"
                    backed_up=1
                fi
                run_cmd mkdir -p "$BACKUP_DIR/system"
                run_cmd cp -a "$sys_file" "$BACKUP_DIR/system/"
            fi
        done
    fi
}

atomic_copy_file() {
    local src="$1"
    local dst="$2"
    local dst_dir
    dst_dir="$(dirname "$dst")"
    mkdir -p "$dst_dir"
    if [[ -f "$dst" && ! -L "$dst" ]] && command -v cmp >/dev/null 2>&1 && cmp -s "$src" "$dst"; then
        return 1
    fi
    local tmp="${dst}.tmp.$$"
    cp -a "$src" "$tmp"
    mv -f "$tmp" "$dst"
    return 0
}

install_zshenv_shim() {
    local zshenv_path="$HOME/.zshenv"
    local start_m="# >>> aurora-zsh >>>"
    local end_m="# <<< aurora-zsh <<<"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] ensure $start_m block in $zshenv_path (ZDOTDIR=\${XDG_CONFIG_HOME:-\$HOME/.config}/zsh)"
        return 0
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        return 0
    fi
    python3 - "$zshenv_path" "$start_m" "$end_m" <<'PY'
import os, re, sys, tempfile

path, start_m, end_m = sys.argv[1:4]
block = (
    f"{start_m}\n"
    'export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"\n'
    'export ZDOTDIR="${ZDOTDIR:-$XDG_CONFIG_HOME/zsh}"\n'
    f"{end_m}\n"
)

raw = ""
if os.path.isfile(path):
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        raw = f.read()

pattern = re.compile(re.escape(start_m) + r".*?" + re.escape(end_m) + r"\r?\n?", re.S)
if pattern.search(raw):
    new_raw = pattern.sub(block, raw, count=1)
else:
    sep = "" if (not raw or raw.endswith("\n")) else "\n"
    new_raw = raw + sep + block

if new_raw != raw:
    parent = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(dir=parent, prefix=".tmp_zshenv_", text=True)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(new_raw)
        os.chmod(tmp, 0o644)
        os.replace(tmp, path)
    except Exception:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
PY
    echo "==> Linked ZDOTDIR in $zshenv_path -> $CONFIG_DIR/zsh"
}

adapt_mango_exec_once() {
    local mango_cfg="$CONFIG_DIR/mango/config.conf"
    [[ -f "$mango_cfg" ]] || return 0
    command -v mango >/dev/null 2>&1 || return 0
    local probe tmp
    probe="$(mktemp)" || return 0
    printf 'exec_once=true\n' >"$probe"
    if mango -c "$probe" -p >/dev/null 2>&1; then
        rm -f "$probe"
        return 0
    fi
    printf 'exec-once=true\n' >"$probe"
    if mango -c "$probe" -p >/dev/null 2>&1; then
        rm -f "$probe"
        if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] adapt $mango_cfg exec_once= -> exec-once= for legacy MangoWC"
            return 0
        fi
        tmp="$(mktemp "$CONFIG_DIR/mango/.config.conf.XXXXXX")" || return 0
        if sed 's/^exec_once=/exec-once=/' "$mango_cfg" >"$tmp"; then
            chmod 644 "$tmp" 2>/dev/null || true
            mv -f "$tmp" "$mango_cfg"
            echo "==> Adapted mango/config.conf to legacy exec-once= syntax (MangoWC <= 0.14)"
        else
            rm -f "$tmp"
        fi
        return 0
    fi
    rm -f "$probe"
}

install_configs() {
    echo "==> Installing dotfiles to $CONFIG_DIR (preserving user state & local.conf)"
    run_cmd mkdir -p "$CONFIG_DIR" "$HOME/Pictures/Wallpapers" "$HOME/Pictures/Screenshots" "$HOME/Videos/Recordings"

    local d rel src dst dst_dir
    for d in "${DIRS[@]}"; do
        run_cmd mkdir -p "$CONFIG_DIR/$d"
        while IFS= read -r -d '' rel; do
            src="$SCRIPT_DIR/config/$rel"
            dst="$CONFIG_DIR/$rel"
            if is_preserved_seed "$rel" && [[ -e "$dst" ]]; then
                echo "  [keep] $dst"
                continue
            fi
            if [[ "$DRY_RUN" -eq 1 ]]; then
                echo "  [dry-run] copy $rel -> $dst"
            elif [[ -L "$src" ]]; then
                dst_dir="$(dirname "$dst")"
                mkdir -p "$dst_dir"
                cp -a "$src" "$dst"
            else
                atomic_copy_file "$src" "$dst" || true
            fi
        done < <(cd "$SCRIPT_DIR/config" && find "$d" \( -type f -o -type l \) -print0)
    done

    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] chmod +x $CONFIG_DIR/mango/autostart.sh and $CONFIG_DIR/quickshell/scripts/*.sh"
    else
        chmod +x "$CONFIG_DIR/mango/autostart.sh"
        chmod +x "$CONFIG_DIR/quickshell/scripts/"*.sh
    fi

    if [[ -d "$SCRIPT_DIR/system/sddm-theme/aurora-island" ]]; then
        local sddm_tpl_dst="$CONFIG_DIR/quickshell/sddm-theme/aurora-island"
        local sddm_tpl_file
        if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] stage SDDM theme templates -> $sddm_tpl_dst/{metadata.desktop,Main.qml,theme.conf}"
        else
            mkdir -p "$sddm_tpl_dst"
            for sddm_tpl_file in metadata.desktop Main.qml theme.conf; do
                if [[ -f "$SCRIPT_DIR/system/sddm-theme/aurora-island/$sddm_tpl_file" ]]; then
                    atomic_copy_file "$SCRIPT_DIR/system/sddm-theme/aurora-island/$sddm_tpl_file" "$sddm_tpl_dst/$sddm_tpl_file" || true
                fi
            done
        fi
    fi

    if [[ -f "$CONFIG_DIR/mango/local.conf" ]]; then
        echo "==> Preserved per-device overrides: $CONFIG_DIR/mango/local.conf"
    fi

    adapt_mango_exec_once

    if [[ -f "$SCRIPT_DIR/config/starship.toml" ]]; then
        if [[ -e "$CONFIG_DIR/starship.toml" ]]; then
            echo "  [keep] $CONFIG_DIR/starship.toml"
        elif [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] copy starship.toml -> $CONFIG_DIR/starship.toml"
        else
            atomic_copy_file "$SCRIPT_DIR/config/starship.toml" "$CONFIG_DIR/starship.toml" || true
        fi
    fi

    install_zshenv_shim
    ensure_debian_cli_shims

    local ff_variant="config-arch.jsonc"
    case "$(detect_distro_family)" in
        nixos)
            ff_variant="config-nixos.jsonc"
            ;;
        cachyos)
            ff_variant="config-cachyos.jsonc"
            ;;
        gentoo)
            ff_variant="config-gentoo.jsonc"
            ;;
        fedora)
            ff_variant="config-fedora.jsonc"
            ;;
        debian)
            ff_variant="config-debian.jsonc"
            ;;
        arch|*)
            ff_variant="config-arch.jsonc"
            ;;
    esac
    if [[ -e "$CONFIG_DIR/fastfetch/config.jsonc" ]]; then
        echo "  [keep] $CONFIG_DIR/fastfetch/config.jsonc"
    elif [[ -f "$SCRIPT_DIR/config/fastfetch/$ff_variant" ]]; then
        if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] select fastfetch/$ff_variant -> $CONFIG_DIR/fastfetch/config.jsonc"
        else
            atomic_copy_file "$SCRIPT_DIR/config/fastfetch/$ff_variant" "$CONFIG_DIR/fastfetch/config.jsonc" || true
            echo "==> Selected fastfetch preset: $ff_variant -> $CONFIG_DIR/fastfetch/config.jsonc"
        fi
    fi

    if [[ "$DRY_RUN" -eq 0 ]] && [[ -d "$SCRIPT_DIR/.git" || -f "$SCRIPT_DIR/install.sh" ]]; then
        python3 - "$SCRIPT_DIR" "$CONFIG_DIR/quickshell/repo-source.json" <<'PY' || true
import datetime, json, os, subprocess, sys, tempfile

repo_dir, out_path = os.path.abspath(sys.argv[1]), sys.argv[2]

def git_out(args):
    try:
        return subprocess.check_output(["git", "-C", repo_dir, *args], text=True, stderr=subprocess.DEVNULL).strip()
    except Exception:
        return ""

remote_url = git_out(["remote", "get-url", "origin"]) or "https://github.com/AIharthi/mango-quickshell-dots.git"
branch = git_out(["rev-parse", "--abbrev-ref", "HEAD"])
if not branch or branch == "HEAD":
    branch = "main"
commit = git_out(["rev-parse", "--short=7", "HEAD"])
installed_at = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S")

payload = {
    "repoPath": repo_dir,
    "remoteUrl": remote_url,
    "branch": branch,
    "installedCommit": commit,
    "installedAt": installed_at,
}
parent = os.path.dirname(out_path)
os.makedirs(parent, exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=parent, prefix=".tmp_repo_", text=True)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(payload, f)
        f.write("\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, out_path)
except Exception:
    if os.path.exists(tmp):
        os.unlink(tmp)
PY
    fi
}

ensure_rust_toolchain() {
    if [[ "$SKIP_BUILD" -eq 1 ]]; then
        return 0
    fi
    if [[ "$(detect_distro_family)" == "nixos" ]]; then
        local nix_found=0 crate nix_bin
        for crate in aurora-fm aurora-backend aurora-powerd aurora-editor aurora-player aurora-link; do
            nix_bin="$(command -v "$crate" 2>/dev/null || true)"
            if [[ -n "$nix_bin" && ( "$nix_bin" == /nix/store/* || "$nix_bin" == *nix-profile* || "$nix_bin" == /run/current-system/* || "$nix_bin" == /etc/profiles/* ) ]]; then
                nix_found=$((nix_found + 1))
            fi
        done
        if [[ "$nix_found" -eq 6 ]]; then
            return 0
        fi
    fi

    if command -v cargo >/dev/null 2>&1 && command -v rustc >/dev/null 2>&1; then
        return 0
    fi
    if [[ "$INSTALL_DEPS" -eq 0 ]]; then
        return 0
    fi
    if ! command -v curl >/dev/null 2>&1; then
        echo "WARNING: 'curl' missing; cannot bootstrap Rust toolchain via rustup." >&2
        return 0
    fi

    echo "==> Bootstrapping Rust toolchain via official rustup (user-space)"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path"
        return 0
    fi
    if curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path; then
        refresh_user_path
    else
        echo "WARNING: rustup bootstrap failed; install cargo & rustc manually." >&2
    fi
}

build_rust_backends() {
    if [[ "$SKIP_BUILD" -eq 1 ]]; then
        echo "==> Skipping Rust backend builds (--skip-build)"
        return 0
    fi
    local distro
    distro="$(detect_distro_family)"
    if [[ "$distro" == "nixos" ]]; then
        local nix_linked=0 crate nix_bin
        for crate in aurora-fm aurora-backend aurora-powerd aurora-editor aurora-player aurora-link; do
            nix_bin="$(command -v "$crate" 2>/dev/null || true)"
            if [[ -n "$nix_bin" && ( "$nix_bin" == /nix/store/* || "$nix_bin" == *nix-profile* || "$nix_bin" == /run/current-system/* || "$nix_bin" == /etc/profiles/* ) ]]; then
                if [[ "$DRY_RUN" -eq 1 ]]; then
                    echo "  [dry-run] ln -sfn $nix_bin $CONFIG_DIR/quickshell/bin/$crate"
                else
                    mkdir -p "$CONFIG_DIR/quickshell/bin"
                    ln -sfn "$nix_bin" "$CONFIG_DIR/quickshell/bin/$crate"
                    echo "==> Linked Nix-built $crate -> $CONFIG_DIR/quickshell/bin/$crate"
                fi
                nix_linked=$((nix_linked + 1))
            fi
        done
        if [[ "$nix_linked" -eq 6 ]]; then
            if [[ "$DRY_RUN" -eq 1 ]]; then
                echo "  [dry-run] ln -sfn aurora-fm $CONFIG_DIR/quickshell/bin/mango-fm"
            elif [[ -e "$CONFIG_DIR/quickshell/bin/aurora-fm" ]]; then
                ln -sfn aurora-fm "$CONFIG_DIR/quickshell/bin/mango-fm"
            fi
            return 0
        fi
    fi

    if ! command -v cargo >/dev/null 2>&1 || ! command -v rustc >/dev/null 2>&1; then
        echo "==> Skipping Rust backend builds ('cargo'/'rustc' unavailable)"
        return 0
    fi

    echo "==> Building zero-dependency Rust binaries (aurora-fm, aurora-backend, aurora-powerd, aurora-editor, aurora-player, aurora-link)"
    local crate built_ok=() built_missing=()
    for crate in aurora-fm aurora-backend aurora-powerd aurora-editor aurora-player aurora-link; do
        if [[ "$distro" == "nixos" && -L "$CONFIG_DIR/quickshell/bin/$crate" ]]; then
            built_ok+=("$crate")
            continue
        fi
        if [[ ! -f "$SCRIPT_DIR/rust/$crate/Cargo.toml" ]]; then
            continue
        fi
        if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] cargo build --release --locked --manifest-path $SCRIPT_DIR/rust/$crate/Cargo.toml"
            echo "  [dry-run] install -Dm755 $SCRIPT_DIR/rust/$crate/target/release/$crate $CONFIG_DIR/quickshell/bin/$crate"
        elif cargo build --release --locked --manifest-path "$SCRIPT_DIR/rust/$crate/Cargo.toml" \
            || cargo build --release --manifest-path "$SCRIPT_DIR/rust/$crate/Cargo.toml"; then
            mkdir -p "$CONFIG_DIR/quickshell/bin"
            install -Dm755 "$SCRIPT_DIR/rust/$crate/target/release/$crate" "$CONFIG_DIR/quickshell/bin/$crate"
            echo "==> Installed $CONFIG_DIR/quickshell/bin/$crate"
        else
            echo "WARNING: Failed to compile rust/$crate; binary unavailable until rebuilt." >&2
        fi
    done

    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] ln -sfn aurora-fm $CONFIG_DIR/quickshell/bin/mango-fm"
        echo "  [dry-run] link aurora-fm aurora-editor aurora-player aurora-link into $HOME/.local/bin"
    else
        if [[ -x "$CONFIG_DIR/quickshell/bin/aurora-fm" ]]; then
            ln -sfn aurora-fm "$CONFIG_DIR/quickshell/bin/mango-fm"
        fi
        mkdir -p "$HOME/.local/bin"
        local user_bin
        for user_bin in aurora-fm aurora-editor aurora-player aurora-link; do
            if [[ -x "$CONFIG_DIR/quickshell/bin/$user_bin" ]]; then
                ln -sfn "$CONFIG_DIR/quickshell/bin/$user_bin" "$HOME/.local/bin/$user_bin"
            fi
        done
        for crate in aurora-fm aurora-backend aurora-powerd aurora-editor aurora-player aurora-link; do
            if [[ -x "$CONFIG_DIR/quickshell/bin/$crate" ]] || command -v "$crate" >/dev/null 2>&1; then
                built_ok+=("$crate")
            else
                built_missing+=("$crate")
            fi
        done
        echo "==> Verified Rust binaries (${#built_ok[@]}/6): ${built_ok[*]:-none}"
        if [[ "${#built_missing[@]}" -gt 0 ]]; then
            echo "WARNING: Missing Rust binaries after build: ${built_missing[*]}" >&2
        fi
    fi
}

install_desktop_entries() {
    local app_dir="$DATA_DIR/applications"
    local bin_dir="$HOME/.local/bin"
    echo "==> Installing Aurora desktop entries in $app_dir"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] write $app_dir/aurora-files.desktop, aurora-editor.desktop, aurora-player.desktop"
        return 0
    fi
    mkdir -p "$app_dir"

    printf '[Desktop Entry]\nType=Application\nName=Aurora Files\nComment=Aurora Shell Rust File Manager\nExec=%s/aurora-fm %%F\nIcon=system-file-manager\nCategories=System;FileManager;Utility;\nMimeType=inode/directory;\nStartupNotify=true\n' \
        "$bin_dir" > "$app_dir/aurora-files.desktop"

    printf '[Desktop Entry]\nType=Application\nName=Aurora Writer\nComment=School & Career Markdown Document Editor (APA/MLA Citations & PDF Export)\nExec=%s/aurora-editor %%F\nIcon=accessories-text-editor\nCategories=Office;WordProcessor;TextEditor;Education;\nMimeType=text/plain;text/markdown;text/x-markdown;text/csv;text/x-log;\nStartupNotify=true\n' \
        "$bin_dir" > "$app_dir/aurora-editor.desktop"

    printf '[Desktop Entry]\nType=Application\nName=Aurora Video Player\nComment=Aurora Shell Cinema Video Player with Subtitles & Sleep Timer\nExec=%s/aurora-player %%U\nIcon=multimedia-video-player\nCategories=AudioVideo;Video;Player;\nMimeType=video/mp4;video/x-matroska;video/webm;video/quicktime;video/x-msvideo;video/mpeg;\nStartupNotify=true\n' \
        "$bin_dir" > "$app_dir/aurora-player.desktop"

    chmod 644 "$app_dir/aurora-files.desktop" "$app_dir/aurora-editor.desktop" "$app_dir/aurora-player.desktop"
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$app_dir" >/dev/null 2>&1 || true
    fi
}

enable_system_daemons() {
    if [[ "$INSTALL_DAEMONS" -eq 0 ]]; then
        return 0
    fi
    if [[ "$(detect_distro_family)" == "nixos" ]]; then
        echo "==> NixOS detected: enable services.sddm / networking.networkmanager / hardware.bluetooth / services.pipewire declaratively in configuration.nix"
        return 0
    fi

    if command -v xdg-user-dirs-update >/dev/null 2>&1; then
        echo "==> Refreshing XDG user directories"
        run_cmd xdg-user-dirs-update >/dev/null 2>&1 || true
    fi
    run_cmd mkdir -p "$HOME/Documents" "$HOME/Downloads" "$HOME/Pictures/Wallpapers" "$HOME/Pictures/Screenshots" "$HOME/Videos/Recordings"

    if command -v flatpak >/dev/null 2>&1 || [[ "$DRY_RUN" -eq 1 && "$INSTALL_DEPS" -eq 1 ]]; then
        echo "==> Ensuring Flathub repository for Flatpak apps"
        if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] flatpak remote-add --if-not-exists --user flathub https://dl.flathub.org/repo/flathub.flatpakrepo"
        else
            flatpak remote-add --if-not-exists --user flathub https://dl.flathub.org/repo/flathub.flatpakrepo >/dev/null 2>&1 || true
        fi
    fi

    if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
        if systemctl --user show-environment >/dev/null 2>&1; then
            echo "==> Enabling user PipeWire / WirePlumber / Portal daemons"
            local usvc user_svcs=()
            for usvc in pipewire.socket pipewire-pulse.socket pipewire.service pipewire-pulse.service wireplumber.service xdg-desktop-portal.service xdg-desktop-portal-wlr.service xdg-desktop-portal-gtk.service; do
                if [[ "$DRY_RUN" -eq 1 ]] || systemctl --user cat "$usvc" >/dev/null 2>&1; then
                    user_svcs+=("$usvc")
                fi
            done
            if [[ "${#user_svcs[@]}" -gt 0 ]]; then
                run_cmd systemctl --user enable --now "${user_svcs[@]}" >/dev/null 2>&1 || true
            fi
        fi
    fi

    if [[ "$NO_SYSTEM" -eq 1 ]]; then
        echo "==> Skipping root system daemon activation (--no-system)"
        return 0
    fi

    local priv=()
    if [[ "$EUID" -ne 0 ]]; then
        priv=(sudo)
    fi

    if command -v flatpak >/dev/null 2>&1 || [[ "$DRY_RUN" -eq 1 && "$INSTALL_DEPS" -eq 1 ]]; then
        if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] ${priv[*]:+${priv[*]} }flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo"
        else
            "${priv[@]}" flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo >/dev/null 2>&1 || true
        fi
    fi

    local target_user="${SUDO_USER:-${USER:-$(id -un)}}"
    if command -v usermod >/dev/null 2>&1 && command -v getent >/dev/null 2>&1; then
        local grp cur_groups=""
        cur_groups=" $(id -nG "$target_user" 2>/dev/null || true) "
        for grp in video input render seat; do
            if getent group "$grp" >/dev/null 2>&1 && [[ "$cur_groups" != *" $grp "* ]]; then
                echo "==> Adding $target_user to '$grp' group for Wayland/GPU/input hardware access"
                run_cmd "${priv[@]}" usermod -aG "$grp" "$target_user" >/dev/null 2>&1 || true
            fi
        done
    fi

    if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
        echo "==> Enabling core system daemons (NetworkManager, bluetooth, upower, udisks2, rtkit, polkit, sddm)"
        local svc
        for svc in NetworkManager bluetooth avahi-daemon upower udisks2 rtkit-daemon polkit; do
            if [[ "$DRY_RUN" -eq 1 && "$INSTALL_DEPS" -eq 1 ]] || systemctl cat "${svc}.service" >/dev/null 2>&1; then
                run_cmd "${priv[@]}" systemctl enable --now "$svc" >/dev/null 2>&1 || true
            fi
        done
        if [[ "$INSTALL_SDDM" != "no" && "$INSTALL_SDDM" != "0" ]]; then
            if [[ "$DRY_RUN" -eq 1 && "$INSTALL_DEPS" -eq 1 ]] || systemctl cat sddm.service >/dev/null 2>&1; then
                if [[ "$(detect_distro_family)" == "debian" || -f /etc/X11/default-display-manager ]]; then
                    local sddm_bin=""
                    sddm_bin="$(command -v sddm || echo /usr/bin/sddm)"
                    if [[ "$DRY_RUN" -eq 1 ]]; then
                        echo "  [dry-run] write $sddm_bin to /etc/X11/default-display-manager"
                    else
                        run_cmd "${priv[@]}" mkdir -p /etc/X11
                        printf '%s\n' "$sddm_bin" | "${priv[@]}" tee /etc/X11/default-display-manager >/dev/null || true
                    fi
                fi
                run_cmd "${priv[@]}" systemctl enable --force sddm >/dev/null 2>&1 || true
            fi
        fi
    elif command -v rc-update >/dev/null 2>&1; then
        echo "==> Enabling OpenRC core daemons (dbus, elogind, NetworkManager, bluetooth, upower, seatd, sddm)"
        local rcsvc
        for rcsvc in dbus elogind NetworkManager bluetooth bluetoothd upowerd seatd; do
            if [[ -x "/etc/init.d/${rcsvc}" ]]; then
                run_cmd "${priv[@]}" rc-update add "$rcsvc" default >/dev/null 2>&1 || true
                if command -v rc-service >/dev/null 2>&1; then
                    run_cmd "${priv[@]}" rc-service "$rcsvc" start >/dev/null 2>&1 || true
                fi
            fi
        done
        if [[ "$INSTALL_SDDM" != "no" && "$INSTALL_SDDM" != "0" ]]; then
            if [[ -x /etc/init.d/display-manager ]]; then
                if [[ "$DRY_RUN" -eq 1 ]]; then
                    echo "  [dry-run] set DISPLAYMANAGER=\"sddm\" in /etc/conf.d/display-manager and rc-update add display-manager default"
                else
                    if [[ -f /etc/conf.d/display-manager ]] && grep -q '^DISPLAYMANAGER=' /etc/conf.d/display-manager 2>/dev/null; then
                        "${priv[@]}" sed -i 's/^DISPLAYMANAGER=.*/DISPLAYMANAGER="sddm"/' /etc/conf.d/display-manager || true
                    else
                        printf 'DISPLAYMANAGER="sddm"\n' | "${priv[@]}" tee -a /etc/conf.d/display-manager >/dev/null || true
                    fi
                    "${priv[@]}" rc-update add display-manager default >/dev/null 2>&1 || true
                fi
            elif [[ -x /etc/init.d/sddm ]]; then
                run_cmd "${priv[@]}" rc-update add sddm default >/dev/null 2>&1 || true
            fi
        fi
    elif [[ -d /etc/sv && -d /var/service ]]; then
        echo "==> Enabling Void runit core daemons (dbus, elogind, NetworkManager, bluetoothd, polkitd, sddm)"
        local rsvc
        for rsvc in dbus elogind NetworkManager bluetoothd polkitd; do
            if [[ -d "/etc/sv/${rsvc}" ]]; then
                run_cmd "${priv[@]}" ln -sfn "/etc/sv/${rsvc}" "/var/service/${rsvc}" || true
            fi
        done
        if [[ "$INSTALL_SDDM" != "no" && "$INSTALL_SDDM" != "0" ]] && [[ -d /etc/sv/sddm ]]; then
            run_cmd "${priv[@]}" ln -sfn /etc/sv/sddm /var/service/sddm || true
        fi
    fi

    if command -v ufw >/dev/null 2>&1 && { systemctl is-active --quiet ufw 2>/dev/null || grep -qs '^ENABLED=yes' /etc/ufw/ufw.conf 2>/dev/null; }; then
        echo "==> Allowing Aurora Link ports in UFW (48721/tcp, 48722/tcp, 48723/udp, 5353/udp)"
        run_cmd "${priv[@]}" ufw allow 48721/tcp comment "Aurora Link Quick Share" >/dev/null 2>&1 || true
        run_cmd "${priv[@]}" ufw allow 48722/tcp comment "Aurora Link Wi-Fi Audio Control" >/dev/null 2>&1 || true
        run_cmd "${priv[@]}" ufw allow 48723/udp comment "Aurora Link Wi-Fi Audio Stream" >/dev/null 2>&1 || true
        run_cmd "${priv[@]}" ufw allow 5353/udp comment "Aurora Link mDNS" >/dev/null 2>&1 || true
    elif command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
        echo "==> Allowing Aurora Link ports in firewalld (48721/tcp, 48722/tcp, 48723/udp, mdns)"
        run_cmd "${priv[@]}" firewall-cmd --permanent --add-port=48721/tcp --add-port=48722/tcp --add-port=48723/udp --add-service=mdns >/dev/null 2>&1 || true
        run_cmd "${priv[@]}" firewall-cmd --reload >/dev/null 2>&1 || true
    fi
}

install_fonts() {
    if [[ "$SKIP_FONTS" -eq 1 ]]; then
        echo "==> Skipping bundled font installation (--skip-fonts)"
        return 0
    fi

    echo "==> Installing bundled fonts (IBM Plex Sans, IBM Plex Mono, JetBrains Mono & Symbols Nerd Font) to $FONT_DIR"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] install fonts atomically to $FONT_DIR/{IBMPlexSans,IBMPlexMono,JetBrainsMono,SymbolsNerdFont} and refresh fc-cache if changed"
        return 0
    fi

    mkdir -p "$FONT_DIR/IBMPlexSans" "$FONT_DIR/IBMPlexMono" "$FONT_DIR/JetBrainsMono" "$FONT_DIR/SymbolsNerdFont"
    local changed=0
    local fam f dst
    for fam in IBMPlexSans IBMPlexMono JetBrainsMono SymbolsNerdFont; do
        while IFS= read -r -d '' f; do
            dst="$FONT_DIR/$fam/$(basename "$f")"
            if atomic_copy_file "$f" "$dst"; then
                changed=1
            fi
        done < <(find "$SCRIPT_DIR/fonts/$fam" -maxdepth 1 \( -type f -o -type l \) -print0)
    done
    if [[ "$changed" -eq 1 ]] && command -v fc-cache >/dev/null 2>&1; then
        fc-cache -f "$FONT_DIR" >/dev/null 2>&1 || true
    fi
}

init_state() {
    echo "==> Initializing visual mode, settings prefs, and default theme (idempotent)"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] $CONFIG_DIR/quickshell/scripts/apply-mode.sh --init --no-reload"
        echo "  [dry-run] $CONFIG_DIR/quickshell/scripts/manage-settings.sh prefs-get"
        echo "  [dry-run] $CONFIG_DIR/quickshell/scripts/apply-theme.sh --init --no-wallpaper"
        if [[ -n "$PROFILE_BAR" ]]; then
            echo "  [dry-run] apply bar profile '$PROFILE_BAR' via manage-settings.sh / apply-mode.sh"
        fi
        if [[ -n "$PROFILE_SURFACE" ]]; then
            echo "  [dry-run] apply visual surface '$PROFILE_SURFACE' via apply-mode.sh"
        fi
        return 0
    fi

    "$CONFIG_DIR/quickshell/scripts/apply-mode.sh" --init --no-reload || true
    "$CONFIG_DIR/quickshell/scripts/manage-settings.sh" prefs-get >/dev/null || true
    "$CONFIG_DIR/quickshell/scripts/apply-theme.sh" --init --no-wallpaper || true

    case "$PROFILE_BAR" in
        "")
            ;;
        sequoia)
            "$CONFIG_DIR/quickshell/scripts/manage-settings.sh" prefs-set barUiStyle menubar >/dev/null || true
            ;;
        split)
            "$CONFIG_DIR/quickshell/scripts/manage-settings.sh" prefs-set barUiStyle split >/dev/null || true
            ;;
        island)
            "$CONFIG_DIR/quickshell/scripts/manage-settings.sh" prefs-set barUiStyle apple >/dev/null || true
            ;;
        simple)
            "$CONFIG_DIR/quickshell/scripts/apply-mode.sh" simple --no-reload || true
            ;;
        *)
            echo "WARNING: Unknown --profile '$PROFILE_BAR' (expected sequoia|split|island|simple)" >&2
            ;;
    esac

    if [[ -n "$PROFILE_SURFACE" && "$PROFILE_BAR" != "simple" ]]; then
        "$CONFIG_DIR/quickshell/scripts/apply-mode.sh" "$PROFILE_SURFACE" --no-reload || true
    fi
}

reload_live_session() {
    if [[ "$RELOAD_LIVE" -eq 0 ]]; then
        return 0
    fi
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] reload MangoWC (mmsg dispatch reload_config) and restart qs -d"
        return 0
    fi
    if ! command -v mmsg >/dev/null 2>&1 || [[ -z "${WAYLAND_DISPLAY:-}" ]]; then
        echo "==> Live session reload skipped (no active Wayland/MangoWC display)"
        return 0
    fi

    echo "==> Reloading live MangoWC & Quickshell session"
    mmsg dispatch reload_config >/dev/null 2>&1 || true
    if command -v qs >/dev/null 2>&1; then
        pkill -u "$(id -u)" -x qs >/dev/null 2>&1 || true
        pkill -u "$(id -u)" -x quickshell >/dev/null 2>&1 || true
        sleep 0.3
        if [[ -x "$CONFIG_DIR/quickshell/scripts/launch-shell.sh" ]]; then
            mmsg dispatch spawn,"$CONFIG_DIR/quickshell/scripts/launch-shell.sh" >/dev/null 2>&1 || true
        else
            mmsg dispatch spawn,"qs -d" >/dev/null 2>&1 || true
        fi
    fi
}

install_system_session() {
    if [[ "$INSTALL_SESSION" -eq 0 ]]; then
        return 0
    fi
    if [[ "$(detect_distro_family)" == "nixos" ]]; then
        echo "==> NixOS detected: installing user session wrapper to $HOME/.local/bin/mango-session"
        run_cmd install -Dm755 "$SCRIPT_DIR/system/mango-session" "$HOME/.local/bin/mango-session"
        echo "    For display manager login entry on NixOS, enable programs.aurora-shell.enable = true; in configuration.nix"
        return 0
    fi
    if [[ "$NO_SYSTEM" -eq 1 ]]; then
        echo "==> Skipping Wayland session installation (--no-system)"
        return 0
    fi

    echo "==> Installing Wayland session entry"
    local priv=()
    if [[ "$EUID" -ne 0 ]]; then
        priv=(sudo)
    fi

    run_cmd "${priv[@]}" install -Dm755 "$SCRIPT_DIR/system/mango-session" /usr/local/bin/mango-session
    run_cmd "${priv[@]}" install -Dm644 "$SCRIPT_DIR/system/mango.desktop" /usr/share/wayland-sessions/mango.desktop
}

install_system_sddm() {
    if [[ "$INSTALL_SDDM" == "no" || "$INSTALL_SDDM" == "0" ]]; then
        return 0
    fi
    local _sddm_distro=""
    _sddm_distro="$(detect_distro_family)"
    if [[ "$INSTALL_SDDM" == "auto" ]] \
        && ! command -v sddm >/dev/null 2>&1 \
        && [[ ! -d /usr/share/sddm ]] \
        && [[ ! ( "$DRY_RUN" -eq 1 && "$INSTALL_DEPS" -eq 1 && "$NO_SYSTEM" -eq 0 && "$_sddm_distro" != "nixos" ) ]]; then
        echo "==> Skipping SDDM theme (SDDM not detected on host)"
        return 0
    fi
    if [[ "$_sddm_distro" == "nixos" ]]; then
        echo "==> NixOS detected: /usr/share and /etc/sddm.conf.d are declarative."
        echo "    Set programs.aurora-shell.sddm.enable = true; in your NixOS flake/configuration.nix."
        return 0
    fi
    if [[ "$NO_SYSTEM" -eq 1 ]]; then
        echo "==> Skipping SDDM theme installation (--no-system)"
        return 0
    fi

    echo "==> Installing animated SDDM theme (/usr/share/sddm/themes/aurora-island)"
    local priv=()
    if [[ "$EUID" -ne 0 ]]; then
        priv=(sudo)
    fi

    local sddm_dst="/usr/share/sddm/themes/aurora-island"
    local sddm_src="$SCRIPT_DIR/system/sddm-theme/aurora-island"
    local target_user="${SUDO_USER:-$USER}"
    local font_pairs=(
        "fonts/IBMPlexSans/IBMPlexSans-Regular.ttf:$sddm_dst/fonts/IBMPlexSans-Regular.ttf"
        "fonts/IBMPlexSans/IBMPlexSans-Medium.ttf:$sddm_dst/fonts/IBMPlexSans-Medium.ttf"
        "fonts/IBMPlexSans/IBMPlexSans-SemiBold.ttf:$sddm_dst/fonts/IBMPlexSans-SemiBold.ttf"
        "fonts/IBMPlexSans/IBMPlexSans-Bold.ttf:$sddm_dst/fonts/IBMPlexSans-Bold.ttf"
        "fonts/IBMPlexMono/IBMPlexMono-Bold.ttf:$sddm_dst/fonts/IBMPlexMono-Bold.ttf"
        "fonts/JetBrainsMono/JetBrainsMono-Regular.ttf:$sddm_dst/fonts/JetBrainsMono-Regular.ttf"
        "fonts/JetBrainsMono/JetBrainsMono-Bold.ttf:$sddm_dst/fonts/JetBrainsMono-Bold.ttf"
        "fonts/SymbolsNerdFont/SymbolsNerdFont-Regular.ttf:$sddm_dst/fonts/SymbolsNerdFont-Regular.ttf"
    )
    local pair src_rel dst_font

    run_cmd "${priv[@]}" mkdir -p "$sddm_dst/fonts" /etc/sddm.conf.d
    run_cmd "${priv[@]}" install -Dm644 "$sddm_src/metadata.desktop" "$sddm_dst/metadata.desktop"
    run_cmd "${priv[@]}" install -Dm644 "$sddm_src/Main.qml" "$sddm_dst/Main.qml"
    run_cmd "${priv[@]}" install -Dm644 "$sddm_src/theme.conf" "$sddm_dst/theme.conf"
    for pair in "${font_pairs[@]}"; do
        src_rel="${pair%%:*}"
        dst_font="${pair#*:}"
        if [[ -f "$dst_font" ]] && command -v cmp >/dev/null 2>&1 && cmp -s "$SCRIPT_DIR/$src_rel" "$dst_font"; then
            continue
        fi
        run_cmd "${priv[@]}" install -Dm644 "$SCRIPT_DIR/$src_rel" "${dst_font}.tmp.$$"
        run_cmd "${priv[@]}" mv -f "${dst_font}.tmp.$$" "$dst_font"
    done
    run_cmd "${priv[@]}" touch "$sddm_dst/background.img"
    run_cmd "${priv[@]}" chmod 644 "$sddm_dst/theme.conf" "$sddm_dst/background.img"
    run_cmd "${priv[@]}" chown "$target_user" "$sddm_dst/theme.conf" "$sddm_dst/background.img"

    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] ensure [Theme] Current=aurora-island in /etc/sddm.conf.d/99-aurora-shell.conf"
        echo "  [dry-run] rm -f /etc/sddm.conf.d/99-mango-island.conf"
        echo "  [dry-run] $CONFIG_DIR/quickshell/scripts/sync-sddm-theme.sh"
    else
        if ! "${priv[@]}" python3 - /etc/sddm.conf.d/99-aurora-shell.conf <<'PY'
import configparser, os, sys, tempfile

cfg_path = sys.argv[1]
cp = configparser.ConfigParser(interpolation=None)
cp.optionxform = str
if os.path.isfile(cfg_path):
    try:
        cp.read(cfg_path, encoding="utf-8")
    except Exception:
        pass
if not cp.has_section("Theme"):
    cp.add_section("Theme")
cp.set("Theme", "Current", "aurora-island")
parent = os.path.dirname(cfg_path) or "/etc/sddm.conf.d"
os.makedirs(parent, exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=parent, prefix=".tmp_sddm_", text=True)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        cp.write(fh, space_around_delimiters=False)
    os.chmod(tmp, 0o644)
    os.replace(tmp, cfg_path)
except Exception:
    if os.path.exists(tmp):
        os.unlink(tmp)
    raise
PY
        then
            printf '[Theme]\nCurrent=aurora-island\n' | "${priv[@]}" tee /etc/sddm.conf.d/99-aurora-shell.conf >/dev/null
        fi
        "${priv[@]}" chmod 644 /etc/sddm.conf.d/99-aurora-shell.conf
        if [[ -e /etc/sddm.conf.d/99-mango-island.conf ]]; then
            "${priv[@]}" rm -f /etc/sddm.conf.d/99-mango-island.conf
        fi
        if [[ -x "$CONFIG_DIR/quickshell/scripts/sync-sddm-theme.sh" ]]; then
            "$CONFIG_DIR/quickshell/scripts/sync-sddm-theme.sh" || true
        fi
    fi
}

install_system_powerd() {
    if [[ "$INSTALL_POWERD" -eq 0 ]]; then
        return 0
    fi
    if [[ "$(detect_distro_family)" == "nixos" ]]; then
        echo "==> NixOS detected: systemd services are declarative."
        echo "    Set programs.aurora-shell.powerd.enable = true; in your NixOS flake/configuration.nix."
        return 0
    fi
    if [[ "$NO_SYSTEM" -eq 1 ]]; then
        echo "==> Skipping aurora-powerd service installation (--no-system)"
        return 0
    fi

    echo "==> Installing and starting aurora-powerd system service"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [dry-run] $CONFIG_DIR/quickshell/scripts/manage-powerd.sh install-service"
        return 0
    fi
    if [[ ! -d /run/systemd/system ]] && ! command -v rc-service >/dev/null 2>&1 && [[ ! ( -d /etc/sv && -d /var/service ) ]]; then
        echo "NOTE: Neither systemd, OpenRC, nor runit detected; skipping aurora-powerd service activation."
        return 0
    fi
    if [[ ! -x "$CONFIG_DIR/quickshell/bin/aurora-powerd" ]] && ! command -v aurora-powerd >/dev/null 2>&1; then
        echo "WARNING: aurora-powerd binary unavailable; skipping service installation." >&2
        return 0
    fi
    if [[ -x "$CONFIG_DIR/quickshell/scripts/manage-powerd.sh" ]]; then
        "$CONFIG_DIR/quickshell/scripts/manage-powerd.sh" install-service >/dev/null || true
    fi
}

apply_default_zsh() {
    if [[ "$DEFAULT_ZSH" -eq 0 ]]; then
        return 0
    fi
    if [[ "$NO_SYSTEM" -eq 1 ]]; then
        echo "==> Skipping default login shell change (--no-system)"
        return 0
    fi

    local target_user="${SUDO_USER:-${USER:-$(id -un)}}"
    local zsh_path="" cand="" line=""
    if [[ -r /etc/shells ]]; then
        cand="$(command -v zsh 2>/dev/null || true)"
        if [[ -n "$cand" ]] && grep -Fxq "$cand" /etc/shells 2>/dev/null && [[ -x "$cand" ]]; then
            zsh_path="$cand"
        else
            while IFS= read -r line; do
                line="${line%%#*}"
                line="${line//[[:space:]]/}"
                [[ -z "$line" ]] && continue
                if [[ "$(basename "$line")" == "zsh" && -x "$line" ]]; then
                    zsh_path="$line"
                    break
                fi
            done < /etc/shells
        fi
    fi

    if [[ -z "$zsh_path" ]]; then
        if [[ "$(detect_distro_family)" == "nixos" ]]; then
            echo "==> NixOS manages login shells & /etc/shells declaratively."
            echo "    Set programs.aurora-shell.enableZsh = true; and users.users.$target_user.shell = pkgs.zsh; in NixOS."
        elif [[ "$DRY_RUN" -eq 1 ]]; then
            echo "  [dry-run] zsh binary or /etc/shells entry missing right now; once zsh is installed, set default shell for $target_user via chsh"
        else
            echo "WARNING: zsh is not installed (or not listed in /etc/shells); skipping default shell change." >&2
            echo "         Install zsh with your package manager, then run: chsh -s \"\$(command -v zsh)\"" >&2
        fi
        return 0
    fi

    local cur_shell=""
    if command -v getent >/dev/null 2>&1; then
        cur_shell="$(getent passwd "$target_user" 2>/dev/null | cut -d: -f7 || true)"
    fi
    if [[ -n "$cur_shell" && "$(basename "$cur_shell")" == "zsh" ]]; then
        echo "==> Default login shell for $target_user is already $cur_shell"
        return 0
    fi

    if [[ "$(detect_distro_family)" == "nixos" ]]; then
        echo "==> NixOS login shells are declarative (/etc/passwd is managed by NixOS)."
        echo "    Set programs.aurora-shell.enableZsh = true; and users.users.$target_user.shell = pkgs.zsh; then run nixos-rebuild switch."
        return 0
    fi

    echo "==> Setting default login shell for $target_user to $zsh_path"
    if command -v chsh >/dev/null 2>&1; then
        if [[ "$EUID" -eq 0 ]]; then
            run_cmd chsh -s "$zsh_path" "$target_user"
        elif [[ -t 0 ]]; then
            run_cmd chsh -s "$zsh_path"
        else
            run_cmd sudo chsh -s "$zsh_path" "$target_user"
        fi
    elif command -v usermod >/dev/null 2>&1; then
        if [[ "$EUID" -eq 0 ]]; then
            run_cmd usermod -s "$zsh_path" "$target_user"
        else
            run_cmd sudo usermod -s "$zsh_path" "$target_user"
        fi
    else
        echo "WARNING: Neither chsh nor usermod found; set shell manually to $zsh_path" >&2
        return 0
    fi

    if [[ "$DRY_RUN" -eq 0 ]]; then
        echo "  Default login shell updated to $zsh_path (log out and back in to apply everywhere)."
    fi
}

refresh_user_path
if [[ "$CHECK_ONLY" -eq 1 ]]; then
    check_dependencies
    exit 0
fi
if [[ "$INTERACTIVE" -eq 1 ]]; then
    run_interactive_wizard
fi
install_system_deps
check_dependencies
create_backups
install_configs
ensure_rust_toolchain
build_rust_backends
install_desktop_entries
install_fonts
init_state
install_system_session
install_system_sddm
install_system_powerd
enable_system_daemons
apply_default_zsh
reload_live_session

echo ""
if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "Dry run complete. No files were modified."
else
    _rust_ready=()
    _rust_miss=()
    for _rb in aurora-fm aurora-backend aurora-powerd aurora-editor aurora-player aurora-link; do
        if [[ -x "$CONFIG_DIR/quickshell/bin/$_rb" ]] || command -v "$_rb" >/dev/null 2>&1; then
            _rust_ready+=("$_rb")
        else
            _rust_miss+=("$_rb")
        fi
    done
    echo "Done! Welcome to Aurora Shell 2.1 (Arch/CachyOS, Fedora, Debian/Ubuntu, Gentoo, openSUSE, Void & NixOS)."
    echo "  Rust binaries ready (${#_rust_ready[@]}/6): ${_rust_ready[*]:-none}"
    if [[ "${#_rust_miss[@]}" -gt 0 ]]; then
        echo "  Missing Rust binaries: ${_rust_miss[*]}"
    fi
    echo "Next steps:"
    echo "  1. Drop wallpapers into $HOME/Pictures/Wallpapers/ for the Theme Switcher & Matugen."
    echo "  2. Press Super+S for Aurora Settings (SDDM Login Manager, Sleep Timer, App Store, Debloater & Doctor)."
    echo "  3. Press Super+Shift+B to cycle Bar Styles, Super+Shift+W for Aurora Writer, Super+Shift+V for Video Player."
    echo "  4. Press Super+Shift+E to open aurora-fm (Dynamic File Manager) or Super+Alt+E for Quick Files."
    echo "  5. Per-device overrides live in $CONFIG_DIR/mango/local.conf and preferences in $CONFIG_DIR/quickshell/shell-prefs.json."
    echo "  6. Log in to Aurora Shell (MangoWC), or press Super+R / run 'mmsg dispatch reload_config' if already running."
fi
