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

# Cross-distro package helpers (Gentoo, Arch/CachyOS, Fedora)
if (( $+commands[emerge] )); then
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
            printf '\n\e[1mAurora Zsh Studio\e[0m\n'
            printf '  Shell       : %s\n' "$ZSH_VERSION"
            printf '  ZDOTDIR     : %s\n' "${ZDOTDIR}"
            printf '  Prompt Style: %s  (greeting: %s, vi-mode: %s)\n' \
                "${AURORA_ZSH_PROMPT_STYLE:-aurora}" "${AURORA_ZSH_GREETING:-none}" "${AURORA_ZSH_VI_MODE:-0}"
            printf '  Accent Hex  : %s\n' "${AURORA_C_PRIMARY:-#cba6f7}"
            printf '\n  Plugins:\n'
            local p
            for p in zsh-autosuggestions fast-syntax-highlighting zsh-syntax-highlighting zsh-history-substring-search fzf-tab; do
                if [[ -d "${pdir}/${p}" || -d "/usr/share/zsh/plugins/${p}" ]]; then
                    printf '    \e[32m✓\e[0m %s\n' "$p"
                else
                    printf '    \e[2m· %s (not installed)\e[0m\n' "$p"
                fi
            done
            printf '\n  Companion Tools:\n'
            local t
            for t in starship fzf zoxide eza bat fd rg yazi direnv fastfetch; do
                if (( $+commands[$t] )); then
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
            echo "Usage: aurora-zsh <status|plugins|style|greeting|reload|bench>"
            ;;
    esac
}
