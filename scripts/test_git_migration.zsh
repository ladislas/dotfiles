#!/bin/zsh -f
# Run inside the synthetic checkout and home built by test_portable_config.sh.
set -eu
base=$2
[[ $base == /tmp/portable-config.*/migration && $DOTFILES_DIR == "${base:h}/repo" ]] || exit 1
source "$1/scripts/helpers/include.sh"
BOOTSTRAP_HOME=''
shared_dir=$DOTFILES_DIR/git

function policy_ok {
  [[ $(git config user.name) == Shared && $(git config user.email) == shared@example.invalid &&
     $(git config user.signingkey) == shared && $(git config commit.gpgsign) == true &&
     $(git config alias.fixture) == status ]] || return 1
  local helper
  for helper in shortcuts.sh ignore gitattributes; do
    [[ $XDG_CONFIG_HOME/git/$helper -ef $shared_dir/$helper ]] || return 1
  done
}

function mkdir {
  [[ $fault != backup || ${2:t} != .bootstrap-backup ]] || return 1
  [[ $fault != directory || $1 != -m ]] || return 1
  command mkdir "$@"
}
function mktemp {
  [[ $fault != slot ]] || return 1
  command mktemp "$@"
}
function printf {
  [[ $fault != write ]] || return 1
  builtin printf "$@"
}
function ln {
  [[ $fault != "link:${2:t}" ]] || return 1
  if [[ $fault == destination && ${2:t} == config ]]; then
    command ln -s "$shared_dir/ignore" "$3"
  else
    command ln "$@"
  fi
}
function chmod {
  [[ $fault != mode ]] || return 1
  command chmod "$@"
}
function mv {
  [[ $fault != "move:${1:t}" ]] || return 1
  if [[ $fault == restore && ( ${1:t} == new || ${1:t} == original ) ]]; then return 1; fi
  command mv "$@"
}

failures=0
for phase in missing wrong duplicate backup slot directory link:config link:shortcuts.sh \
             link:ignore link:gitattributes write mode destination move:git move:new restore; do
  fault=''
  export HOME="$base/$phase"
  export XDG_CONFIG_HOME="$HOME/.config"
  mkdir -p "$XDG_CONFIG_HOME"
  cd "$HOME"
  dest=$XDG_CONFIG_HOME/git
  command ln -s "$shared_dir" "$dest"
  policy_ok
  if [[ $phase == missing || $phase == wrong || $phase == duplicate ]]; then
    install_git_config "$shared_dir" "$dest"
    printf '[alias]\nlocal = diff\n' > "$dest/extra"
    {
      print -r -- '# dotfiles: shared Git defaults'
      if [[ $phase == wrong ]]; then printf '[include]\n path = absent\n'; fi
      if [[ $phase == duplicate ]]; then
        printf '[include]\n    path = dotfiles.inc\n    path = dotfiles.inc\n'
      fi
      printf '[include]\n path = extra\n[user]\n name = Local\n'
    } > "$dest/config"
    cp "$dest/config" before
    if install_git_config "$shared_dir" "$dest" 2>error; then
      print -u2 "FAIL $phase: accepted damaged managed header"
      failures=1
    else
      grep -q 'dotfiles.inc' error
      cmp before "$dest/config"
    fi
    [[ $(git config alias.local) == diff && $(git config user.name) == Local ]]
    continue
  fi
  fault=$phase
  if install_git_config "$shared_dir" "$dest" 2>error; then
    print -u2 "FAIL $phase: fault not detected"
    failures=1
  fi
  staged=($XDG_CONFIG_HOME/.bootstrap-backup/git.*/new(N))
  (( ! $#staged ))
  # If even restoration fails, the reported original is the manual recovery path.
  if [[ $phase == restore ]]; then
    originals=($XDG_CONFIG_HOME/.bootstrap-backup/git.*/original(N@))
    [[ $#originals == 1 && ! -e $dest && ! -L $dest ]]
    grep -Fq "$originals[1]" error
    command mv "$originals[1]" "$dest"
  fi
  if ! policy_ok || [[ ! -L $dest ]]; then
    print -u2 "FAIL $phase: lost shared policy or original link"
    failures=1
  fi
  fault=''
  install_git_config "$shared_dir" "$dest"
  policy_ok
  [[ ! -L $dest && ! -L $dest/config ]]
done

# Reuse the last successful retry for link repair and repeat-run checks.
printf '[include]\n path = extra\n[user]\n name = Local\n' >> "$dest/config"
printf '[alias]\nlocal = diff\n' > "$dest/extra"
cp "$dest/config" before
# The canonical header alone isn't enough: repair a dangling destination.
command ln -sfn "$HOME/missing" "$dest/dotfiles.inc"
install_git_config "$shared_dir" "$dest"
[[ "$dest/dotfiles.inc" -ef "$shared_dir/config" ]]
install_git_config "$shared_dir" "$dest"
cmp before "$dest/config"
[[ $(git config alias.local) == diff && $(git config user.name) == Local &&
   $(git config --get-all user.email) == shared@example.invalid ]]
exit $failures
