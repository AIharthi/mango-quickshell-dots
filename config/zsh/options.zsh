# Aurora Zsh Options & History

mkdir -p "$ZSH_CACHE_DIR" "$ZSH_STATE_DIR" "$ZSH_DATA_DIR" 2>/dev/null

export HISTFILE="${ZSH_STATE_DIR}/history"
export HISTSIZE=100000
export SAVEHIST=100000

setopt EXTENDED_HISTORY          # Record timestamps and elapsed time
setopt INC_APPEND_HISTORY        # Write commands as soon as entered
setopt SHARE_HISTORY             # Share history across open terminals
setopt HIST_EXPIRE_DUPS_FIRST    # Drop older duplicates before unique entries
setopt HIST_IGNORE_DUPS          # Ignore consecutive duplicates
setopt HIST_IGNORE_ALL_DUPS      # Keep latest occurrence of duplicate commands
setopt HIST_FIND_NO_DUPS         # Skip duplicates during reverse search
setopt HIST_IGNORE_SPACE         # Leading space keeps sensitive commands out of history
setopt HIST_SAVE_NO_DUPS         # Omit duplicate entries on history flush
setopt HIST_REDUCE_BLANKS        # Trim superfluous whitespace
setopt HIST_VERIFY               # Show expanded history line before executing

setopt AUTO_CD                   # Type directory name to cd into it
setopt AUTO_PUSHD                # Push previous dir onto directory stack
setopt PUSHD_IGNORE_DUPS         # Avoid duplicate entries in dir stack
setopt PUSHD_SILENT              # Suppress dir stack output on pushd/popd

setopt EXTENDED_GLOB             # Enable powerful #, ~, ^ globbing
setopt INTERACTIVE_COMMENTS      # Allow # comments in interactive commands
setopt COMPLETE_IN_WORD          # Complete from both ends of cursor
setopt ALWAYS_TO_END             # Move cursor to end after completion
setopt NO_CASE_GLOB              # Case-insensitive filename globbing
setopt PROMPT_SUBST              # Dynamic prompt parameter expansion
setopt NO_BEEP                   # Silence terminal bell
setopt NO_FLOW_CONTROL           # Free Ctrl+S / Ctrl+Q for shell/editor use
