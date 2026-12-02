# Aurora Zsh Environment & XDG Base Directories

export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"

export ZDOTDIR="${ZDOTDIR:-$XDG_CONFIG_HOME/zsh}"
export ZSH_CACHE_DIR="${ZSH_CACHE_DIR:-$XDG_CACHE_HOME/zsh}"
export ZSH_STATE_DIR="${ZSH_STATE_DIR:-$XDG_STATE_HOME/zsh}"
export ZSH_DATA_DIR="${ZSH_DATA_DIR:-$XDG_DATA_HOME/zsh}"
export LESSHISTFILE="${ZSH_STATE_DIR}/lesshst"

typeset -U path cdpath fpath manpath
for _aurora_bin in "$HOME/.local/bin" "$HOME/.cargo/bin" "$XDG_CONFIG_HOME/quickshell/bin"; do
    [[ -d "$_aurora_bin" ]] && path=("$_aurora_bin" $path)
done
unset _aurora_bin

if [[ -z "${EDITOR:-}" ]]; then
    for _ed in nvim vim nano vi; do
        if (( $+commands[$_ed] )); then
            export EDITOR="$_ed"
            export VISUAL="$_ed"
            break
        fi
    done
    unset _ed
fi

export PAGER="${PAGER:-less}"
export LESS="${LESS:--FRX}"

if (( $+commands[bat] )) && [[ -z "${MANPAGER:-}" ]]; then
    export MANPAGER="sh -c 'col -bx | bat -l man -p'"
    export MANROFFOPT="-c"
elif (( $+commands[batcat] )) && [[ -z "${MANPAGER:-}" ]]; then
    export MANPAGER="sh -c 'col -bx | batcat -l man -p'"
    export MANROFFOPT="-c"
fi
