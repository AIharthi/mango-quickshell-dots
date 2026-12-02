# Aurora Zsh Completion System (24h cached compinit + styled interactive menu)

[[ -d "${ZSH_DATA_DIR}/completions" ]] && fpath=("${ZSH_DATA_DIR}/completions" $fpath)
[[ -d "/usr/share/zsh/site-functions" ]] && fpath=("/usr/share/zsh/site-functions" $fpath)

zmodload -i zsh/complist
autoload -Uz compinit

_aurora_zcompdump="${ZSH_CACHE_DIR}/zcompdump"
if [[ -f "$_aurora_zcompdump" ]]; then
    _aurora_stale=(${_aurora_zcompdump}(#qN.mh+24))
    if (( ${#_aurora_stale} > 0 )); then
        compinit -i -d "$_aurora_zcompdump"
    else
        compinit -C -d "$_aurora_zcompdump"
    fi
    unset _aurora_stale
else
    compinit -i -d "$_aurora_zcompdump"
fi

if [[ -s "$_aurora_zcompdump" && ( ! -s "${_aurora_zcompdump}.zwc" || "$_aurora_zcompdump" -nt "${_aurora_zcompdump}.zwc" ) ]]; then
    { zcompile "$_aurora_zcompdump" } &!
fi
unset _aurora_zcompdump

if (( $+commands[dircolors] )); then
    eval "$(dircolors -b 2>/dev/null)"
fi

# Interactive menu & smart matching
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "${ZSH_CACHE_DIR}/zcompcache"
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*' special-dirs true
zstyle ':completion:*' squeeze-slashes true
zstyle ':completion:*' complete-options true

# Group styling
zstyle ':completion:*' group-name ''
zstyle ':completion:*:*:*:*:descriptions' format "%F{${AURORA_C_PRIMARY:-#cba6f7}}-- %d --%f"
zstyle ':completion:*:*:*:*:corrections'  format "%F{${AURORA_C_WARNING:-#f9e2af}}! %d (errors: %e) !%f"
zstyle ':completion:*:messages'           format "%F{${AURORA_C_INFO:-#89dceb}}%d%f"
zstyle ':completion:*:warnings'           format "%F{${AURORA_C_ERROR:-#f38ba8}}no matches for: %d%f"

# Rich kill / killall process completion
zstyle ':completion:*:*:kill:*:processes' list-colors '=(#b) #([0-9]#) ([0-9a-z-]#)*=01;34=0=01'
zstyle ':completion:*:*:*:*:processes' command "ps -u $USER -o pid,user,comm -w"

# SSH / SCP hosts from ~/.ssh/config & known_hosts
zstyle -e ':completion:*:(ssh|scp|sftp|rsync):*' hosts 'reply=(
    ${=${${(f)"$(cat {/etc/ssh/ssh_known_hosts,~/.ssh/known_hosts} 2>/dev/null)"}%%[#| ]*}//,/ }
    ${=${(M)${(f)"$(cat ~/.ssh/config 2>/dev/null)"}##Host *}##Host }
)'

# Intuitive menu navigation keys
bindkey -M menuselect '^M' .accept-line
[[ -n "${terminfo[kcbt]:-}" ]] && bindkey -M menuselect "${terminfo[kcbt]}" reverse-menu-complete
bindkey -M menuselect '^[[Z' reverse-menu-complete
bindkey -M menuselect '^I' forward-char
