# Aurora Zsh — Fast Modular Entrypoint ($ZDOTDIR/.zshrc)

[[ -o interactive ]] || return 0

: "${ZDOTDIR:=${XDG_CONFIG_HOME:-$HOME/.config}/zsh}"

for _aurora_mod in \
    prefs.zsh \
    theme.zsh \
    options.zsh \
    completion.zsh \
    keybinds.zsh \
    prompt.zsh \
    tools.zsh \
    aliases.zsh \
    plugins.zsh \
    local.zsh; do
    [[ -r "${ZDOTDIR}/${_aurora_mod}" ]] && source "${ZDOTDIR}/${_aurora_mod}"
done
unset _aurora_mod
