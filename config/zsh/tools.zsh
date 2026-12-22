# Aurora Zsh Modern CLI Tool Integrations (all cleanly guarded)

# 1. LS / Eza
if (( $+commands[eza] )); then
    alias ls='eza --icons=auto --group-directories-first'
    alias ll='eza -la --icons=auto --group-directories-first --git --time-style=relative'
    alias la='eza -a --icons=auto --group-directories-first'
    alias lt='eza --tree --level=2 --icons=auto --group-directories-first'
    alias lta='eza --tree --level=3 -a --icons=auto --group-directories-first'
else
    alias ls='ls --color=auto --group-directories-first'
    alias ll='ls -lah --color=auto --group-directories-first'
    alias la='ls -A --color=auto --group-directories-first'
fi

# 2. Bat (colorized pager helper while keeping POSIX cat untouched)
if (( $+commands[bat] )); then
    alias batp='bat --paging=always'
    alias ccat='bat --style=plain --paging=never'
elif (( $+commands[batcat] )); then
    alias bat='batcat'
    alias batp='batcat --paging=always'
    alias ccat='batcat --style=plain --paging=never'
fi

# 2b. fd shim on Debian/Ubuntu (packaged as fdfind)
if ! (( $+commands[fd] )) && (( $+commands[fdfind] )); then
    alias fd='fdfind'
fi

# 3. FZF fuzzy finder (supports Arch, Fedora, Debian/Ubuntu, Gentoo & upstream >= 0.48)
if (( $+commands[fzf] )); then
    if (( $+commands[fd] )); then
        export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
        export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
        export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
    elif (( $+commands[fdfind] )); then
        export FZF_DEFAULT_COMMAND='fdfind --type f --hidden --follow --exclude .git'
        export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
        export FZF_ALT_C_COMMAND='fdfind --type d --hidden --follow --exclude .git'
    fi
    if (( $+commands[bat] )); then
        export FZF_CTRL_T_OPTS="--preview 'bat --style=numbers --color=always --line-range :120 {} 2>/dev/null || ls -la {}'"
    elif (( $+commands[batcat] )); then
        export FZF_CTRL_T_OPTS="--preview 'batcat --style=numbers --color=always --line-range :120 {} 2>/dev/null || ls -la {}'"
    fi
    if (( $+commands[eza] )); then
        export FZF_ALT_C_OPTS="--preview 'eza --tree --level=2 --icons=auto --color=always {}'"
    fi

    if fzf --zsh >/dev/null 2>&1; then
        eval "$(fzf --zsh)"
    else
        for _fzf_kb in \
            /usr/share/fzf/key-bindings.zsh \
            /usr/share/fzf/shell/key-bindings.zsh \
            /usr/share/doc/fzf/examples/key-bindings.zsh; do
            if [[ -r "$_fzf_kb" ]]; then
                source "$_fzf_kb"
                break
            fi
        done
        for _fzf_cmp in \
            /usr/share/fzf/completion.zsh \
            /usr/share/fzf/shell/completion.zsh \
            /usr/share/doc/fzf/examples/completion.zsh; do
            if [[ -r "$_fzf_cmp" ]]; then
                source "$_fzf_cmp"
                break
            fi
        done
        unset _fzf_kb _fzf_cmp
    fi
fi

# 4. Zoxide smart directory jumper
if (( $+commands[zoxide] )); then
    eval "$(zoxide init zsh)"
fi

# 5. Yazi terminal file manager with cd-on-exit wrapper ('y')
if (( $+commands[yazi] )); then
    y() {
        local tmp cwd
        tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
        yazi "$@" --cwd-file="$tmp"
        IFS= read -r -d '' cwd < "$tmp"
        if [[ -n "$cwd" && "$cwd" != "$PWD" && -d "$cwd" ]]; then
            builtin cd -- "$cwd"
        fi
        rm -f -- "$tmp"
    }
fi

# 6. Direnv per-project environments
if (( $+commands[direnv] )); then
    eval "$(direnv hook zsh)"
fi

# 7. Atuin magical shell history (keeps Up/Down free for substring search)
if (( $+commands[atuin] )); then
    eval "$(atuin init zsh --disable-up-arrow)"
fi
