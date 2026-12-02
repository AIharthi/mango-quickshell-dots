# Aurora Zsh Keybindings & Power ZLE Widgets

if [[ "${AURORA_ZSH_VI_MODE:-0}" == "1" ]]; then
    bindkey -v
    export KEYTIMEOUT=1
    _aurora_vi_cursor() {
        case "$KEYMAP" in
            vicmd)      printf '\e[2 q' ;;
            viins|main) printf '\e[5 q' ;;
        esac
    }
    zle -N zle-keymap-select _aurora_vi_cursor
else
    bindkey -e
fi

autoload -Uz up-line-or-beginning-search down-line-or-beginning-search edit-command-line
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
zle -N edit-command-line

# Double-Esc toggles 'sudo ' on the current (or previous) command
_aurora_sudo_toggle() {
    [[ -z "$BUFFER" ]] && zle up-history
    if [[ "$BUFFER" == sudo\ * ]]; then
        BUFFER="${BUFFER#sudo }"
        CURSOR=$(( CURSOR > 5 ? CURSOR - 5 : 0 ))
    else
        BUFFER="sudo $BUFFER"
        CURSOR=$(( CURSOR + 5 ))
    fi
}
zle -N _aurora_sudo_toggle
bindkey '\e\e' _aurora_sudo_toggle

# Ctrl+Z on an empty prompt restores the backgrounded job
_aurora_fancy_ctrl_z() {
    if [[ $#BUFFER -eq 0 ]]; then
        BUFFER=" fg"
        zle accept-line
    else
        zle push-input
        zle clear-screen
    fi
}
zle -N _aurora_fancy_ctrl_z
bindkey '^Z' _aurora_fancy_ctrl_z

# Ctrl+O copies current command line to Wayland clipboard
_aurora_copy_buffer() {
    [[ -z "$BUFFER" ]] && return
    if (( $+commands[wl-copy] )); then
        printf '%s' "$BUFFER" | wl-copy
        zle -M "Copied command to Wayland clipboard"
    elif (( $+commands[xclip] )); then
        printf '%s' "$BUFFER" | xclip -selection clipboard
        zle -M "Copied command to clipboard"
    fi
}
zle -N _aurora_copy_buffer
bindkey '^O' _aurora_copy_buffer

# Universal terminfo & Wayland terminal escape sequences (Foot / Kitty / Alacritty / xterm)
[[ -n "${terminfo[kcuu1]:-}" ]] && bindkey "${terminfo[kcuu1]}" up-line-or-beginning-search
[[ -n "${terminfo[kcud1]:-}" ]] && bindkey "${terminfo[kcud1]}" down-line-or-beginning-search
bindkey '^[[A'   up-line-or-beginning-search
bindkey '^[[B'   down-line-or-beginning-search
bindkey '^[OA'   up-line-or-beginning-search
bindkey '^[OB'   down-line-or-beginning-search
bindkey '^P'     up-line-or-beginning-search
bindkey '^N'     down-line-or-beginning-search

[[ -n "${terminfo[khome]:-}" ]] && bindkey "${terminfo[khome]}" beginning-of-line
[[ -n "${terminfo[kend]:-}" ]]  && bindkey "${terminfo[kend]}"  end-of-line
[[ -n "${terminfo[kdch1]:-}" ]] && bindkey "${terminfo[kdch1]}" delete-char
[[ -n "${terminfo[kcbt]:-}" ]]  && bindkey "${terminfo[kcbt]}"  reverse-menu-complete

bindkey '^[[H'   beginning-of-line
bindkey '^[[F'   end-of-line
bindkey '^[[1~'  beginning-of-line
bindkey '^[[4~'  end-of-line
bindkey '^[[3~'  delete-char
bindkey '^?'     backward-delete-char
bindkey '^[[1;5C' forward-word
bindkey '^[[1;5D' backward-word
bindkey '^[[5C'  forward-word
bindkey '^[[5D'  backward-word
bindkey '^[[3;5~' kill-word
bindkey '^H'     backward-kill-word
bindkey '^[.'    insert-last-word
bindkey '^X^E'   edit-command-line
