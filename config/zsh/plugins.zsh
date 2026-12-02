# Aurora Zsh Conflict-Free Plugin Discovery & Loader

[[ "${AURORA_ZSH_PLUGINS:-1}" == "1" ]] || return 0

_aurora_load_plugin() {
    local name="$1"
    local nix_user="/etc/profiles/per-user/${USER:-$(id -un)}"
    local file
    for file in \
        "${ZSH_DATA_DIR}/plugins/${name}/${name}.plugin.zsh" \
        "${ZSH_DATA_DIR}/plugins/${name}/${name}.zsh" \
        "/usr/share/zsh/plugins/${name}/${name}.plugin.zsh" \
        "/usr/share/zsh/plugins/${name}/${name}.zsh" \
        "/usr/share/zsh/site-functions/${name}/${name}.plugin.zsh" \
        "/usr/share/${name}/${name}.plugin.zsh" \
        "/usr/share/${name}/${name}.zsh" \
        "${HOME}/.nix-profile/share/${name}/${name}.plugin.zsh" \
        "${HOME}/.nix-profile/share/${name}/${name}.zsh" \
        "${HOME}/.nix-profile/share/zsh/site-functions/${name}.plugin.zsh" \
        "${nix_user}/share/${name}/${name}.plugin.zsh" \
        "${nix_user}/share/${name}/${name}.zsh" \
        "${nix_user}/share/zsh/site-functions/${name}.plugin.zsh" \
        "/run/current-system/sw/share/${name}/${name}.plugin.zsh" \
        "/run/current-system/sw/share/${name}/${name}.zsh" \
        "/run/current-system/sw/share/zsh/site-functions/${name}.plugin.zsh"; do
        if [[ -r "$file" ]]; then
            source "$file"
            return 0
        fi
    done
    return 1
}

# 1. fzf-tab (must load after compinit and before autosuggestions / syntax highlighting)
if (( $+commands[fzf] )) && _aurora_load_plugin "fzf-tab"; then
    zstyle ':completion:*:descriptions' format '[%d]'
    zstyle ':fzf-tab:*' switch-group '<' '>'
    zstyle ':fzf-tab:complete:cd:*' fzf-preview 'eza -1 --color=always --icons=auto $realpath 2>/dev/null || ls -1 --color=always $realpath'
fi

# 2. Autosuggestions
if _aurora_load_plugin "zsh-autosuggestions"; then
    export ZSH_AUTOSUGGEST_STRATEGY=(history completion)
    export ZSH_AUTOSUGGEST_USE_ASYNC=1
    export ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=20
    bindkey '^ ' autosuggest-accept
fi

# 3. Syntax Highlighting (prefer fast-syntax-highlighting, fall back cleanly)
if ! _aurora_load_plugin "fast-syntax-highlighting"; then
    _aurora_load_plugin "zsh-syntax-highlighting" || true
fi

# 4. History Substring Search (must load after syntax highlighting)
if _aurora_load_plugin "zsh-history-substring-search"; then
    [[ -n "${terminfo[kcuu1]:-}" ]] && bindkey "${terminfo[kcuu1]}" history-substring-search-up
    [[ -n "${terminfo[kcud1]:-}" ]] && bindkey "${terminfo[kcud1]}" history-substring-search-down
    bindkey '^[[A' history-substring-search-up
    bindkey '^[[B' history-substring-search-down
    bindkey '^[OA' history-substring-search-up
    bindkey '^[OB' history-substring-search-down
fi

# Re-apply active Aurora hex palette to plugin highlight variables
typeset -f _aurora_apply_theme_vars >/dev/null 2>&1 && _aurora_apply_theme_vars

unset -f _aurora_load_plugin
