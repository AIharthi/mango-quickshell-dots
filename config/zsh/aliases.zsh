# Aurora Zsh Aliases, Cross-Distro Helpers & aurora-zsh CLI

# Directory navigation
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'
alias -- -='cd -'
alias md='mkdir -pv'

# Safer & clearer core commands
alias cp='cp -iv'
alias mv='mv -iv'
alias df='df -h'
alias du='du -h'
alias free='free -h'
alias grep='grep --color=auto'
alias ip='ip -c=auto'

mkcd() {
    mkdir -pv -- "$1" && cd -- "$1"
}

backup() {
    [[ -e "$1" ]] && cp -a -- "$1" "${1}.bak.$(date +%Y%m%d_%H%M%S)"
}

extract() {
    local f="$1"
    if [[ ! -f "$f" ]]; then
        echo "extract: '$f' is not a readable file" >&2
        return 1
    fi
    case "$f" in
        *.tar.bz2|*.tbz2) tar xvjf "$f" ;;
        *.tar.gz|*.tgz)   tar xvzf "$f" ;;
        *.tar.xz|*.txz)   tar xvJf "$f" ;;
        *.tar.zst|*.tzst) tar --zstd -xvf "$f" ;;
        *.tar)            tar xvf "$f" ;;
        *.bz2)            bunzip2 "$f" ;;
        *.gz)             gunzip "$f" ;;
        *.xz)             unxz "$f" ;;
        *.zst)            unzstd "$f" ;;
        *.zip|*.cbz)      unzip "$f" ;;
        *.7z)             7z x "$f" ;;
        *.rar)            unrar x "$f" ;;
        *)                echo "extract: unsupported archive format '$f'" >&2; return 1 ;;
    esac
}

# Git workflow
alias g='git'
alias gs='git status -sb'
alias ga='git add'
alias gaa='git add -A'
alias gc='git commit -v'
alias gcm='git commit -m'
alias gd='git diff'
alias gds='git diff --staged'
alias gl='git log --oneline --graph --decorate -n 20'
alias gp='git push'
alias gpl='git pull --rebase --autostash'
alias gco='git checkout'
alias gsw='git switch'
alias gst='git stash'

# Wayland clipboard shortcuts
if (( $+commands[wl-copy] )); then
    alias clip='wl-copy'
    alias paste='wl-paste'
fi

# Cross-distro package helpers (NixOS, Gentoo, Arch/CachyOS, Fedora, Debian/Ubuntu)
if (( $+commands[nixos-rebuild] )); then
    alias up='sudo nixos-rebuild switch --upgrade'
    alias pkg-search='nix --extra-experimental-features "nix-command flakes" search nixpkgs'
    alias pkg-clean='nix-collect-garbage -d && sudo nix-collect-garbage -d'
elif (( $+commands[emerge] )); then
    alias up='sudo emerge --sync && sudo emerge -avuDN @world'
    alias pkg-search='emerge -s'
    alias pkg-clean='sudo emerge --depclean -a'
elif (( $+commands[paru] )); then
    alias up='paru -Syu'
    alias pkg-search='paru -Ss'
    alias pkg-clean='paru -Yc && paru -Scc --noconfirm'
elif (( $+commands[yay] )); then
    alias up='yay -Syu'
    alias pkg-search='yay -Ss'
    alias pkg-clean='yay -Yc && yay -Scc --noconfirm'
elif (( $+commands[pacman] )); then
    alias up='sudo pacman -Syu'
    alias pkg-search='pacman -Ss'
    alias pkg-clean='sudo pacman -Scc --noconfirm'
elif (( $+commands[dnf5] )); then
    alias up='sudo dnf5 upgrade'
    alias pkg-search='dnf5 search'
    alias pkg-clean='sudo dnf5 autoremove'
elif (( $+commands[dnf] )); then
    alias up='sudo dnf upgrade'
    alias pkg-search='dnf search'
    alias pkg-clean='sudo dnf autoremove'
elif (( $+commands[apt] )); then
    alias up='sudo apt update && sudo apt upgrade'
    alias pkg-search='apt-cache search'
    alias pkg-clean='sudo apt autoremove --purge && sudo apt autoclean'
fi

# Aurora Shell shortcuts
alias aurora-reload='mmsg dispatch reload_config >/dev/null 2>&1; qs ipc call island reload >/dev/null 2>&1 || true'
alias aurora-log='qs log'
alias aurora-doctor="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/scripts/manage-system.sh doctor"
alias aurora-theme="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/scripts/apply-theme.sh"
alias aurora-mode="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/scripts/apply-mode.sh"

aurora-settings() {
    local page="${1:-terminals}"
    qs ipc call island openSettings "$page" >/dev/null 2>&1 || true
}

aurora-fm() {
    local bin="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/bin/aurora-fm"
    if [[ -x "$bin" ]]; then
        qs ipc call island toggleFiles >/dev/null 2>&1 || "$bin" "${1:-$PWD}"
    else
        qs ipc call island toggleFiles >/dev/null 2>&1 || true
    fi
}

# Aurora Zsh Management CLI
aurora-zsh() {
    local sub="${1:-status}"
    shift || true
    local pdir="${ZSH_DATA_DIR:-$HOME/.local/share/zsh}/plugins"
    local sys_scripts="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/scripts/manage-system.sh"

    case "$sub" in
        status)
            local login_sh=""
            if (( $+commands[getent] )); then
                login_sh="$(getent passwd "$USER" 2>/dev/null | cut -d: -f7)"
            fi
            [[ -z "$login_sh" ]] && login_sh="${SHELL:-unknown}"
            printf '\n\e[1mAurora Zsh Studio\e[0m\n'
            printf '  Shell       : %s\n' "$ZSH_VERSION"
            printf '  Login Shell : %s\n' "$login_sh"
            printf '  ZDOTDIR     : %s\n' "${ZDOTDIR}"
            printf '  Prompt Style: %s  (greeting: %s, vi-mode: %s)\n' \
                "${AURORA_ZSH_PROMPT_STYLE:-aurora}" "${AURORA_ZSH_GREETING:-none}" "${AURORA_ZSH_VI_MODE:-0}"
            printf '  Accent Hex  : %s\n' "${AURORA_C_PRIMARY:-#cba6f7}"
            printf '\n  Plugins:\n'
            local p
            for p in zsh-autosuggestions fast-syntax-highlighting zsh-syntax-highlighting zsh-history-substring-search fzf-tab; do
                if [[ -d "${pdir}/${p}" || -d "/usr/share/zsh/plugins/${p}" || -d "/usr/share/${p}" ]]; then
                    printf '    \e[32m✓\e[0m %s\n' "$p"
                else
                    printf '    \e[2m· %s (not installed)\e[0m\n' "$p"
                fi
            done
            printf '\n  Companion Tools:\n'
            local t
            for t in starship fzf zoxide eza bat fd rg yazi direnv fastfetch; do
                if (( $+commands[$t] )) \
                    || [[ "$t" == "bat" && -n "${commands[batcat]:-}" ]] \
                    || [[ "$t" == "fd" && -n "${commands[fdfind]:-}" ]]; then
                    printf '    \e[32m✓\e[0m %s\n' "$t"
                else
                    printf '    \e[2m· %s\e[0m\n' "$t"
                fi
            done
            printf '\n  Tip: Run \e[1maurora-zsh plugins\e[0m to install Zsh plugins cleanly without Oh-My-Zsh bloat.\n\n'
            ;;
        plugins)
            if ! (( $+commands[git] )); then
                echo "aurora-zsh: 'git' is required to install plugins" >&2
                return 1
            fi
            mkdir -p "$pdir"
            local -A repos=(
                [zsh-autosuggestions]="https://github.com/zsh-users/zsh-autosuggestions.git"
                [fast-syntax-highlighting]="https://github.com/zdharma-continuum/fast-syntax-highlighting.git"
                [zsh-history-substring-search]="https://github.com/zsh-users/zsh-history-substring-search.git"
                [fzf-tab]="https://github.com/Aloxaf/fzf-tab.git"
            )
            local name url dest
            for name url in "${(@kv)repos}"; do
                dest="${pdir}/${name}"
                if [[ -d "${dest}/.git" ]]; then
                    echo "==> Updating ${name}..."
                    git -C "$dest" pull --ff-only -q || true
                else
                    echo "==> Installing ${name}..."
                    git clone --depth=1 "$url" "$dest" -q || true
                fi
            done
            echo "==> Done! Reloading Aurora Zsh..."
            exec zsh
            ;;
        style)
            local st="${1:-}"
            case "$st" in
                aurora|minimal|starship)
                    [[ -x "$sys_scripts" ]] && "$sys_scripts" zsh-set promptStyle "$st" >/dev/null
                    export AURORA_ZSH_PROMPT_STYLE="$st"
                    exec zsh
                    ;;
                *)
                    echo "Usage: aurora-zsh style <aurora|minimal|starship>" >&2
                    return 1
                    ;;
            esac
            ;;
        greeting)
            local gr="${1:-}"
            case "$gr" in
                none|fastfetch|compact)
                    [[ -x "$sys_scripts" ]] && "$sys_scripts" zsh-set greeting "$gr" >/dev/null
                    export AURORA_ZSH_GREETING="$gr"
                    exec zsh
                    ;;
                *)
                    echo "Usage: aurora-zsh greeting <none|fastfetch|compact>" >&2
                    return 1
                    ;;
            esac
            ;;
        default|set-default)
            local target="${1:-zsh}"
            case "$target" in
                zsh|bash) ;;
                *)
                    echo "Usage: aurora-zsh default <zsh|bash>" >&2
                    return 1
                    ;;
            esac
            local target_path="" cand="" line=""
            if [[ -r /etc/shells ]]; then
                cand="$(command -v "$target" 2>/dev/null || true)"
                if [[ -n "$cand" ]] && grep -Fxq "$cand" /etc/shells 2>/dev/null && [[ -x "$cand" ]]; then
                    target_path="$cand"
                else
                    while IFS= read -r line; do
                        line="${line%%#*}"
                        line="${line//[[:space:]]/}"
                        [[ -z "$line" ]] && continue
                        if [[ "${line:t}" == "$target" && -x "$line" ]]; then
                            target_path="$line"
                            break
                        fi
                    done < /etc/shells
                fi
            fi
            if [[ -z "$target_path" ]]; then
                echo "aurora-zsh: '${target}' is not installed or not listed in /etc/shells" >&2
                return 1
            fi
            local cur_login=""
            if (( $+commands[getent] )); then
                cur_login="$(getent passwd "$USER" 2>/dev/null | cut -d: -f7)"
            fi
            [[ -z "$cur_login" ]] && cur_login="$SHELL"
            if [[ "${cur_login:t}" == "$target" ]]; then
                echo "Login shell is already ${cur_login}"
                return 0
            fi
            if (( $+commands[chsh] )); then
                chsh -s "$target_path" && echo "Default login shell set to ${target_path} (log out and back in to apply everywhere)."
            elif (( $+commands[sudo] )) && (( $+commands[usermod] )); then
                sudo usermod -s "$target_path" "$USER" && echo "Default login shell set to ${target_path} (log out and back in to apply everywhere)."
            else
                echo "aurora-zsh: chsh not found; run as root: usermod -s ${target_path} ${USER}" >&2
                return 1
            fi
            ;;
        reload)
            exec zsh
            ;;
        bench)
            local i
            for i in 1 2 3 4 5; do
                /usr/bin/time -f "run $i: %e s" zsh -i -c exit 2>&1 || time zsh -i -c exit
            done
            ;;
        *)
            echo "Usage: aurora-zsh <status|plugins|style|greeting|default|reload|bench>"
            ;;
    esac
}
