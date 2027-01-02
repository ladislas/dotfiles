#!/bin/bash -p
# Synthetic home and checkout, including the previous directory-link layout.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d /tmp/portable-config.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
export PATH=/usr/bin:/bin HOME="$work/home" GIT_CONFIG_NOSYSTEM=1
export XDG_CONFIG_HOME="$HOME/.config" ZDOTDIR="$work/startup" ZSH_LOCAL_RC="$work/explicit"
export DOTFILES_DIR="$work/repo"
mkdir -p "$DOTFILES_DIR"/{git,zsh,symlink} "$HOME" "$ZDOTDIR" "$work/bin"
cd "$DOTFILES_DIR"
cp "$root/.gitignore" .
cp "$root/zsh/".zsh{env,rc} zsh/
cp "$root/symlink/.zshenv" symlink/
printf '[user]\nname = Shared\nemail = shared@example.invalid\nsigningkey = shared\n[commit]\ngpgsign = true\n' >git/config
touch git/{ignore,gitattributes,shortcuts.sh}
git init -q
git add .
git -c user.name=Fixture -c user.email=test@example.invalid commit -qm fixture
cd "$HOME"

install_config() {
  /bin/zsh -f -c '
    source "$1/scripts/helpers/include.sh"
    function try { "$@" || exit 1 }
    try install_git_config "$DOTFILES_DIR/git" "$XDG_CONFIG_HOME/git"
    link_zsh_config
  ' _ "$root"
}

for layout in fresh linked existing; do
  export HOME="$work/$layout"
  export XDG_CONFIG_HOME="$HOME/.config"
  mkdir -p "$XDG_CONFIG_HOME"
  cd "$HOME"
  case $layout in
    linked)
      ln -s "$DOTFILES_DIR/git" .config/git
      ln -s "$DOTFILES_DIR/zsh" .config/zsh
      printf '[user]\nname = Local\nsigningkey = local\n[commit]\ngpgsign = false\n' >.gitconfig ;;
    existing)
      mkdir .config/{git,zsh}
      printf '[user]\nname = Local\nsigningkey = local\n[commit]\ngpgsign = false\n' >.config/git/config ;;
  esac
  if [[ $layout != fresh ]]; then
    echo 'seen+=legacy' >.config/zsh/local.zsh
  fi
  if [[ $layout == linked ]]; then
    # Fail the staged directory swap after the old symlink was moved aside.
    /bin/zsh -f -c '
      source "$1/scripts/helpers/include.sh"
      function mv { [[ "${1:t}" != new ]] && command mv "$@" }
      ! install_git_config "$DOTFILES_DIR/git" "$XDG_CONFIG_HOME/git"
    ' _ "$root"
    [[ -L .config/git && .config/git -ef $DOTFILES_DIR/git ]]
  fi
  install_config
  [[ ! -L .config/git && ! -L .config/git/config ]]
  if [[ $layout == fresh ]]; then
    [[ $(git config user.name) == Shared && $(git config user.signingkey) == shared ]]
    [[ $(git config commit.gpgsign) == true ]]
    mkdir -p .config/zsh-local
  else
    [[ $(git config user.name) == Local && $(git config user.signingkey) == local ]]
    [[ $(git config commit.gpgsign) == false ]]
    grep -qx 'seen+=legacy' .config/zsh-local/local.zsh
  fi
  if [[ $layout == existing ]]; then
    backups=(.config/git/.bootstrap-backup/config.*/original)
    [[ ${#backups[@]} == 1 ]]
    grep -qx 'signingkey = local' "${backups[0]}"
  fi
  git config --global fixture.write local
  echo 'seen+=new' >.config/zsh-local/local.zsh
  install_config
  [[ $(git config --get-all user.email) == shared@example.invalid ]]
  [[ $(git config fixture.write) == local ]]
  grep -qx 'seen+=new' .config/zsh-local/local.zsh
  git -C "$DOTFILES_DIR" add -A
  git -C "$DOTFILES_DIR" diff --cached --exit-code --quiet
  git -C "$DOTFILES_DIR" diff --exit-code --quiet
done

# Source the real startup files with only the local hook active, no plugins or host brew.
ln -s /usr/bin/true "$work/bin/brew"
touch "$work/helper.zsh"
for module in editor completion worktrunk directory history autosuggestions history-substring-search prompt; do
  touch "$work/$module.zsh"
done
echo 'seen+=explicit' >"$ZSH_LOCAL_RC"
export ZDOTDIR="$XDG_CONFIG_HOME/zsh"
/bin/zsh -dfc 'source "$ZDOTDIR/.zshenv"; [[ -z $seen ]]'
for expected in explicit new legacy; do
  /bin/zsh -dfic '
    source "$ZDOTDIR/.zshenv"
    PATH=/usr/bin:/bin BREW_PREFIX=$1 ZMODULESDIR=$1 ZFUNCTIONSDIR=$1
    source "$ZDOTDIR/.zshrc"
    [[ $seen == $2 ]]
  ' _ "$work" "$expected" </dev/null
  unset ZSH_LOCAL_RC
  if [[ $expected == new ]]; then mv .config/zsh-local/local.zsh saved; fi
done
