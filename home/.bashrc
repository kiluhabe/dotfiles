export EDITOR="${EDITOR:-nvim}"
export GLOW_CONFIG_HOME="$HOME/.config/glow"

# path
if [[ $(uname -a) =~ ^Darwin ]]; then
    export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH
    export TERM=xterm-256color
    export BASH_SILENCE_DEPRECATION_WARNING=1
    eval "$(/opt/homebrew/bin/brew shellenv)"
fi
export PATH="$HOME/.local/bin:$HOME/bin:$PATH"

# bash-completion
if [ -n "${HOMEBREW_PREFIX:-}" ] && [ -r "$HOMEBREW_PREFIX/etc/profile.d/bash_completion.sh" ]; then
    . "$HOMEBREW_PREFIX/etc/profile.d/bash_completion.sh"
elif [ -r /usr/share/bash-completion/bash_completion ]; then
    . /usr/share/bash-completion/bash_completion
fi

#prompt
unset PROMPT_COMMAND
PROMPT_COMMAND='printf "\033]0;%s\007\n" "${PWD/#$HOME/~}"'
PS1="\$(prompt) "

# set LOCAL
if [[ $(uname -a) =~ ^Darwin ]]; then
    export LANG="ja_JP.UTF-8"
else
    if tty | grep -Fq 'tty'; then
        export LANG="C"
    else
        export LANG="ja_JP.UTF-8"
    fi
fi
export LC_ALL="$LANG"

# mise
# --quiet silences hook-env's "missing: ..." WARN on each prompt;
# declared-but-uninstalled tools are intentional (see mise/config.toml).
if command -v mise &>/dev/null; then
    eval "$(mise activate bash --quiet)"
fi

# direnv (installed by mise, so after activation)
if command -v direnv &>/dev/null; then
   eval "$(direnv hook bash)"
fi

# gcloud
if [ -d "$HOME/google-cloud-sdk/bin" ]; then
  export PATH="$PATH:$HOME/google-cloud-sdk/bin"
fi

# pnpm
export PNPM_HOME="$HOME/.pnpm"
case ":$PATH:" in
  *":$PNPM_HOME/bin:"*) ;;
  *) export PATH="$PNPM_HOME/bin:$PATH" ;;
esac

export CLAUDE_CODE_ENABLE_TELEMETRY=1

#aliases
alias claude='_agent-watch-agent claude'
alias codex='_agent-watch-agent codex --profile default'
alias xcopy='xsel --clipboard --input'
alias tx="tmux -u"
alias txsw="tmux-switch"
alias txdf="tmux-default-layout"
alias txks="tmux kill-session"
alias txkw="tmux kill-window"
alias txww="tmux-worktree-window"
alias txaw="tmux-worktree-attach-window"

txbs() {
  local session
  session=$(tmux new-session -d -P -F '#{session_name}' -c "$@") || return
  if [ -n "$TMUX" ]; then
    tmux switch-client -t "$session"
  else
    tmux attach-session -t "$session"
  fi
}

# podman stands in for docker
if command -v podman &>/dev/null; then
  alias docker=podman
fi
