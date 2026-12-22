# Aurora Zsh Async Prompt, OSC 7 / OSC 133 Shell Integration & Live Theme Hot-Reload

zmodload -i zsh/datetime 2>/dev/null
zmodload -F zsh/stat b:zstat 2>/dev/null

# Detect distro icon once at shell startup
typeset -g _AURORA_DISTRO_ICON="󰌽"
if [[ -r /etc/os-release ]]; then
    _aurora_os_raw="$(< /etc/os-release)"
    case "$_aurora_os_raw" in
        *cachyos*|*CachyOS*|*arch*|*Arch*) _AURORA_DISTRO_ICON="󰣇" ;;
        *gentoo*|*Gentoo*)                 _AURORA_DISTRO_ICON="󰣨" ;;
        *fedora*|*Fedora*)                 _AURORA_DISTRO_ICON="󰣛" ;;
        *ubuntu*|*Ubuntu*)                 _AURORA_DISTRO_ICON="󰕈" ;;
        *debian*|*Debian*)                 _AURORA_DISTRO_ICON="󰣚" ;;
    esac
    case "$_aurora_os_raw" in
        *ID=nixos*|*NixOS*) _AURORA_DISTRO_ICON="󱄅" ;;
    esac
    unset _aurora_os_raw
fi

typeset -g _AURORA_THEME_MTIME=0
if (( $+builtins[zstat] )) && [[ -f "${ZDOTDIR}/theme.zsh" ]]; then
    _AURORA_THEME_MTIME="$(zstat +mtime "${ZDOTDIR}/theme.zsh" 2>/dev/null || echo 0)"
fi

typeset -g  _AURORA_GIT_STR=""
typeset -g  _AURORA_GIT_DIR=""
typeset -gi _AURORA_GIT_FD=0
typeset -g  _AURORA_CMD_START=""
typeset -g  _AURORA_CMD_DUR=""
typeset -gi _AURORA_HAS_RAN=0
typeset -gi _AURORA_LAST_ERR=0

_aurora_fmt_duration() {
    local -F sec="$1"
    local -i int_s=$(( int(sec) ))
    if (( int_s >= 3600 )); then
        REPLY="$(( int_s / 3600 ))h $(( (int_s % 3600) / 60 ))m"
    elif (( int_s >= 60 )); then
        REPLY="$(( int_s / 60 ))m $(( int_s % 60 ))s"
    elif (( int_s >= 10 )); then
        REPLY="${int_s}s"
    else
        printf -v REPLY '%.1fs' "$sec"
    fi
}

_aurora_osc7() {
    printf '\e]7;file://%s%s\e\\' "${HOST:-localhost}" "${PWD//\%/%25}"
}

_aurora_git_callback() {
    local fd="$1"
    local raw=""
    IFS='' read -r -u "$fd" raw 2>/dev/null
    zle -F "$fd" 2>/dev/null
    exec {fd}<&-
    _AURORA_GIT_FD=0

    [[ "$_AURORA_GIT_DIR" == "$PWD" ]] || return
    _AURORA_GIT_STR="$raw"
    _aurora_build_prompt
    zle && zle reset-prompt 2>/dev/null
}

_aurora_trigger_async_git() {
    if (( _AURORA_GIT_FD > 0 )); then
        zle -F "$_AURORA_GIT_FD" 2>/dev/null
        exec {_AURORA_GIT_FD}<&- 2>/dev/null
        _AURORA_GIT_FD=0
    fi

    if [[ "${AURORA_ZSH_ASYNC_GIT:-1}" != "1" ]] || ! (( $+commands[git] )); then
        _AURORA_GIT_STR=""
        return
    fi

    # Fast upward check for .git directory/file before spawning worker
    local d="$PWD" found=0
    while [[ "$d" != "/" && -n "$d" ]]; do
        if [[ -e "${d}/.git" ]]; then
            found=1
            break
        fi
        d="${d:h}"
    done
    [[ -e "/.git" ]] && found=1
    if (( ! found )); then
        _AURORA_GIT_STR=""
        _AURORA_GIT_DIR="$PWD"
        return
    fi

    _AURORA_GIT_DIR="$PWD"
    exec {_AURORA_GIT_FD}< <(
        LC_ALL=C git -C "$PWD" status --porcelain=v2 --branch --show-stash 2>/dev/null | awk '
            BEGIN { head=""; oid=""; ab_a=0; ab_b=0; stash=0; staged=0; dirty=0; untrack=0; conf=0; has_git=0 }
            { has_git=1 }
            /^# branch\.head / { head=$3; next }
            /^# branch\.oid /  { oid=substr($3,1,7); next }
            /^# branch\.ab /   { gsub(/^\+/,"",$3); gsub(/^-/,"",$4); ab_a=$3+0; ab_b=$4+0; next }
            /^# stash /        { stash=$3+0; next }
            /^\?/              { untrack++; next }
            /^u /              { conf++; next }
            /^[12] / {
                xy=$2
                if (substr(xy,1,1) != ".") staged++
                if (substr(xy,2,1) != ".") dirty++
            }
            END {
                if (!has_git) exit
                if (head == "(detached)" || head == "") head = "@" oid
                out = head
                st = ""
                if (conf > 0)    st = st "=" conf
                if (staged > 0)  st = st "+" staged
                if (dirty > 0)   st = st "!" dirty
                if (untrack > 0) st = st "?" untrack
                if (stash > 0)   st = st "*" stash
                if (ab_a > 0)    st = st " ⇡" ab_a
                if (ab_b > 0)    st = st " ⇣" ab_b
                if (st != "") out = out " " st
                print out
            }
        '
    )
    zle -F "$_AURORA_GIT_FD" _aurora_git_callback 2>/dev/null
}

_aurora_build_prompt() {
    local p="${AURORA_C_PRIMARY:-#cba6f7}"
    local sec="${AURORA_C_SECONDARY:-#89b4fa}"
    local ter="${AURORA_C_TERTIARY:-#f5c2e7}"
    local dim="${AURORA_C_DIM:-#a6adc8}"
    local err="${AURORA_C_ERROR:-#f38ba8}"
    local ok="${AURORA_C_SUCCESS:-#a6e3a1}"
    local warn="${AURORA_C_WARNING:-#f9e2af}"
    local info="${AURORA_C_INFO:-#89dceb}"

    local caret_col="$p"
    (( _AURORA_LAST_ERR != 0 )) && caret_col="$err"

    local style="${AURORA_ZSH_PROMPT_STYLE:-aurora}"

    if [[ "$style" == "minimal" ]]; then
        local g=""
        [[ -n "$_AURORA_GIT_STR" ]] && g=" %F{${ter}}󰊢 ${_AURORA_GIT_STR}%f"
        PROMPT=$'%{\e]133;A\e\\%}'"%F{${sec}}%3~%f${g} %F{${caret_col}}❯%f "$'%{\e]133;B\e\\%}'
        RPROMPT=""
        return
    fi

    # Left line 1 segments
    local -a left_segs=()
    left_segs+=("%F{${p}}${_AURORA_DISTRO_ICON}%f")

    if [[ -n "${SSH_CONNECTION:-}" ]] || (( EUID == 0 )); then
        local u_col="$info"
        (( EUID == 0 )) && u_col="$err"
        left_segs+=("%F{${u_col}}%n@%m%f")
    fi

    left_segs+=("%B%F{${sec}}%4~%f%b")

    if [[ -n "$_AURORA_GIT_STR" ]]; then
        local gcol="$ok"
        if [[ "$_AURORA_GIT_STR" == *"="* || "$_AURORA_GIT_STR" == *"!"* ]]; then
            gcol="$warn"
        elif [[ "$_AURORA_GIT_STR" == *"+"* || "$_AURORA_GIT_STR" == *"?"* ]]; then
            gcol="$ter"
        fi
        left_segs+=("%F{${gcol}}󰊢 ${_AURORA_GIT_STR}%f")
    fi

    if [[ -n "${VIRTUAL_ENV:-}" ]]; then
        left_segs+=("%F{${info}}󰌠 ${VIRTUAL_ENV:t}%f")
    fi
    if [[ -n "${IN_NIX_SHELL:-}" ]]; then
        left_segs+=("%F{${info}}󱄅 nix%f")
    fi
    if [[ -f /run/.containerenv || -f /.dockerenv ]]; then
        left_segs+=("%F{${dim}}󰡨 ctr%f")
    fi

    local line1="${(j:  :)left_segs}"

    # Optional right prompt
    if [[ "${AURORA_ZSH_RPROMPT:-1}" == "1" ]]; then
        local -a rsegs=()
        (( _AURORA_LAST_ERR != 0 )) && rsegs+=("%F{${err}}✘ ${_AURORA_LAST_ERR}%f")
        rsegs+=("%(1j.%F{${warn}}⚙ %j%f.)")
        [[ -n "$_AURORA_CMD_DUR" ]] && rsegs+=("%F{${warn}}󱎫 ${_AURORA_CMD_DUR}%f")
        rsegs+=("%F{${dim}}%D{%H:%M}%f")
        RPROMPT="${(j:  :)rsegs}"
    else
        RPROMPT=""
    fi

    PROMPT=$'%{\e]133;A\e\\%}'"${line1}"$'\n'"%F{${caret_col}}❯%f "$'%{\e]133;B\e\\%}'
}

_aurora_chpwd() {
    _AURORA_GIT_STR=""
    _aurora_trigger_async_git
}

_aurora_preexec() {
    _AURORA_HAS_RAN=1
    _AURORA_CMD_START="${EPOCHREALTIME:-}"
    local title_cmd="${1%%$'\n'*}"
    title_cmd="${title_cmd:0:48}"
    printf '\e]133;C\e\\\e]2;%s — %s\e\\' "$title_cmd" "${(%):-%~}"
}

_aurora_precmd() {
    local exit_code=$?
    _AURORA_LAST_ERR=$exit_code

    # Hot-reload Aurora theme palette if wallpaper / Matugen updated theme.zsh
    if [[ "${AURORA_ZSH_LIVE_THEME:-1}" == "1" ]] && (( $+builtins[zstat] )) && [[ -f "${ZDOTDIR}/theme.zsh" ]]; then
        local cur_m
        cur_m="$(zstat +mtime "${ZDOTDIR}/theme.zsh" 2>/dev/null || echo 0)"
        if [[ "$cur_m" != "$_AURORA_THEME_MTIME" ]]; then
            _AURORA_THEME_MTIME="$cur_m"
            source "${ZDOTDIR}/theme.zsh"
        fi
    fi

    # Track command duration >= 2.0s
    _AURORA_CMD_DUR=""
    if [[ "${AURORA_ZSH_CMD_TIMER:-1}" == "1" && -n "$_AURORA_CMD_START" && -n "${EPOCHREALTIME:-}" ]]; then
        local -F elapsed=$(( EPOCHREALTIME - _AURORA_CMD_START ))
        if (( elapsed >= 2.0 )); then
            _aurora_fmt_duration "$elapsed"
            _AURORA_CMD_DUR="$REPLY"
        fi
    fi
    _AURORA_CMD_START=""

    # Emit OSC 133;D + OSC 7 + window title
    if (( _AURORA_HAS_RAN )); then
        printf '\e]133;D;%d\e\\' "$exit_code"
    fi
    _aurora_osc7
    printf '\e]2;%s\e\\' "${(%):-%~}"

    # Refresh async Git status if not using Starship
    if [[ "${AURORA_ZSH_PROMPT_STYLE:-aurora}" != "starship" ]] || ! (( $+commands[starship] )); then
        _aurora_trigger_async_git
        _aurora_build_prompt
    fi
}

autoload -Uz add-zsh-hook
add-zsh-hook chpwd   _aurora_chpwd
add-zsh-hook preexec _aurora_preexec
add-zsh-hook precmd  _aurora_precmd

# Initialize Starship if requested and available, otherwise native Aurora prompt
if [[ "${AURORA_ZSH_PROMPT_STYLE:-aurora}" == "starship" ]] && (( $+commands[starship] )); then
    export STARSHIP_CONFIG="${STARSHIP_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml}"
    eval "$(starship init zsh)"
else
    _aurora_build_prompt
fi

# Optional interactive startup greeting on top-level shells
if [[ -t 0 && -t 1 && "${SHLVL:-1}" -eq 1 && -z "${VSCODE_INJECTION:-}" ]]; then
    case "${AURORA_ZSH_GREETING:-none}" in
        fastfetch)
            (( $+commands[fastfetch] )) && fastfetch
            ;;
        compact)
            printf '\e[38;2;%d;%d;%dm%s Aurora Zsh\e[0m · %s · \e[2m%s\e[0m\n' \
                "0x${${AURORA_C_PRIMARY:-#cba6f7}:1:2}" \
                "0x${${AURORA_C_PRIMARY:-#cba6f7}:3:2}" \
                "0x${${AURORA_C_PRIMARY:-#cba6f7}:5:2}" \
                "$_AURORA_DISTRO_ICON" "${HOST:-linux}" "$(uname -r)" 2>/dev/null || true
            ;;
    esac
fi
