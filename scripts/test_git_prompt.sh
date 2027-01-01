#!/bin/bash
# Render the real prompt without loading personal shell or Git configuration.
set -eu
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT

env -i HOME="$home" ZDOTDIR="$home" ZSH_LOCAL_RC="$home/local.zsh" \
  PATH="$PATH" TERM=xterm-256color LC_ALL=en_US.UTF-8 \
  GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$home" \
  /bin/zsh -f -s -- "$(dirname "$0")/../zsh" <<'ZSH'
set -e
ZFUNCTIONSDIR=$1/functions
source "$ZFUNCTIONSDIR/helper.zsh"
source "$1/modules/prompt.zsh"
cd "$HOME"

check_prompt() {
  local expected actual
  prompt_precmd || [[ -z $1 ]]
  local indicators='%F{2}→%f '
  if [[ $2 == failure ]]; then
    indicators='%F{1}→%f %F{1}(1)%f'
  fi
  expected=$(unsetopt prompt_subst; print -P -- $'\n%F{81}#%f %F{208}%n%f @ %F{3}%m%f in %F{2}%~%f '"$1"$'\n'"$indicators")
  actual=$(unsetopt errexit; [[ $2 != failure ]]; print -P -- "$PROMPT$RPROMPT")
  if [[ $actual != $expected ]]; then
    print -ru2 -- "expected: ${(V)expected}" "actual: ${(V)actual}"
    exit 1
  fi
}

check_prompt ''
git init -q -b main repo
cd repo
git config user.name Fixture
git config user.email fixture@example.invalid
touch modified deleted renamed
git add .
git commit -qm initial
check_prompt '(%F{81}main%f)'
echo stash > modified
git stash -q
touch added
git add added
echo change > modified
rm deleted
git mv renamed moved
touch untracked
git rev-parse HEAD > .git/MERGE_HEAD
check_prompt '(%F{81}main%f%F{208}MERGE%f%F{2}●%f%F{3}●%f%F{1}●%f%F{208}●%f%F{15}●%f%F{13}●%f)' failure
rm .git/MERGE_HEAD untracked
git restore --staged --worktree .
git stash clear
git switch -q --detach
check_prompt "(%F{81}$(git rev-parse --short HEAD)%f)"
marker=EXPANDED
git switch -qc 'topic/${marker}-%F{1}-%n'
check_prompt '(%F{81}topic/${marker}-%%F{1}-%%n%f)'
cd ..
check_prompt ''
ZSH
