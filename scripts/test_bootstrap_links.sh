#!/bin/bash -p
# Shared link fixtures. Only the GitHub-hosted job may seed a real home.
set -euo pipefail

root="$(cd -- "$(/usr/bin/dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
gh_bin="$(type -P gh)" || { echo 'gh is required for offline alias checks' >&2; exit 1; }
export PATH=/usr/bin:/bin
work="$(mktemp -d /tmp/bootstrap.XXXXXXXX)"
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir -p "$work"/{bin,tmp,startup}

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Expose only fixture commands. A real brew prefix would prepend host tools.
for cmd in basename cat chmod date dirname ln mkdir mktemp mv readlink rm rmdir stat; do
  ln -s "$(type -P "$cmd")" "$work/bin/$cmd"
done
ln -s "$gh_bin" "$work/bin/gh"
printf '%s\n' '#!/bin/sh' 'test "$*" = --prefix' >"$work/bin/brew"
cat >"$work/bin/git" <<'EOF'
#!/bin/sh
[ "$1 $2 $3" = "clone --recursive https://github.com/ladislas/nvim" ] || exit 1
echo clone >>"$TMPDIR/clones"
case $4 in "$HOME/.config/.nvim."*) ;; *) exit 2 ;; esac
mkdir "$4/.git" || exit 3
if [ -e "$TMPDIR/submodule-failure" ]; then
  echo 'submodule checkout failed' >&2
  exit 31
fi
echo installed >"$4/init.lua"
EOF
chmod +x "$work/bin/"{brew,git}

gh_dir="$work/gh"
clean() {
  env -i PATH="$work/bin" HOME="$home" TMPDIR="$work/tmp" \
    ZDOTDIR="$work/startup" ZSH_LOCAL_RC="$work/local.zsh" \
    XDG_CONFIG_HOME="$home/.config" XDG_DATA_HOME="$home/.local/share" \
    XDG_CACHE_HOME="$work/cache" XDG_STATE_HOME="$work/state" \
    GH_CONFIG_DIR="$gh_dir" GH_NO_UPDATE_NOTIFIER=1 GH_NO_EXTENSION_UPDATE_NOTIFIER=1 \
    GH_PROMPT_DISABLED=1 GH_NO_TELEMETRY=1 "$@"
}

bootstrap() {
  clean BOOTSTRAP_HOME="$redirect" /bin/zsh -f "$root/bootstrap.sh" "$@" >"$work/output" 2>&1
}

# Keep diagnostics in the CI log, never dump arbitrary command output/configuration.
diagnostics() {
  awk '/^Running (safe_link|mkdir|chmod|gh|git|echo|false) / {
    print "  " $2 ": " ($0 ~ /✅/ ? "ok" : "failed")
  }' "$work/output" >&2
}

# One expected file per conflict, including the original bytes inside directories.
fixture() {
  local target="$home/$1" source="$root/$2" suffix="$3" bytes="$4"
  if [[ $phase == seed ]]; then
    mkdir -p "$(dirname "$target$suffix")"
    printf '%s\n' "$bytes" >"$target$suffix"
    return
  fi
  [[ -L $target && $target -ef $source ]] || fail "wrong link: $1 ($phase)"
  local backups=("${target%/*}/.bootstrap-backup/${target##*/}."*/original)
  [[ ${#backups[@]} == 1 && ! -L ${backups[0]} && -f ${backups[0]}$suffix ]] || fail "expected one backup: $1 ($phase)"
  printf '%s\n' "$bytes" | cmp -s - "${backups[0]}$suffix" || fail "backup bytes changed: $1 ($phase)"
}

fixtures() {
  local phase=$1
  if [[ $phase == seed ]]; then
    mkdir -p "$home/.config/git"
    printf '[bootstrap]\n\tfixture = original-git\n' >"$home/.config/git/config"
  else
    [[ ! -L $home/.config/git && ! -L $home/.config/git/config ]] || fail 'linked global config'
    [[ $(clean /usr/bin/git config --get bootstrap.fixture) == original-git ]] || fail 'lost Git override'
    clean /usr/bin/git config --get alias.rebdef >/dev/null || fail 'missing Git defaults'
    [[ $home/.config/git/shortcuts.sh -ef $root/git/shortcuts.sh ]] || fail 'missing shortcut helper'
  fi
  fixture .local/share/pandoc data/pandoc /custom-reference.txt 'original pandoc'
  fixture .editorconfig symlink/.editorconfig '' '# original editorconfig'
  fixture .config/worktrunk/config.toml config/worktrunk/config.toml '' '# original worktrunk'
  fixture .gnupg/gpg-agent.conf gnupg/gpg-agent.conf '' 'default-cache-ttl 600'
  if [[ -z $redirect ]]; then
    fixture .zshenv symlink/.zshenv '' '# original zshenv'
    fixture .config/zsh zsh /.zshrc '# original zshrc'
  fi
}

test_links() {
  fixtures seed
  [[ $(clean /usr/bin/git config --get bootstrap.fixture) == original-git ]] || fail 'Git cannot read fixture'
  for phase in first second; do
    echo "Bootstrap link checks: $phase run"
    bootstrap --git --data --dev || { diagnostics; fail "bootstrap ($phase)"; }
    if [[ -n $redirect ]]; then
      diff -rq "$work/original" "$work/caller" || fail "external gh or startup write ($phase)"
      clean GH_CONFIG_DIR="$home/.config/gh" gh alias list >"$work/aliases"
      grep -Fxq 'prco: pr checkout' "$work/aliases" || fail "wrong redirected alias ($phase)"
    else
      # Exercise the same zsh links, not package, permission or login-shell setup.
      clean DOTFILES_DIR="$root" /bin/zsh -fc '
        source "$DOTFILES_DIR/scripts/helpers/include.sh"
        function try { "$@" || exit 1 }
        link_zsh_config
      '
    fi
    fixtures "$phase"
  done
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  [[ ${GITHUB_ACTIONS:-} == true && ${SMOKE_RUNNER:-} == github-hosted ]] || fail 'hosted runners only'
  case ${1:-} in
    present) ln -s /bin/ls "$work/bin/gls" ;;
    absent) ;;
    *) fail 'specify gls availability: present or absent' ;;
  esac
  home=$HOME
  redirect=''
  clean /bin/zsh -fc 'if (( $+commands[gls] )); then echo present; else echo absent; fi' | grep -qx "$1" || fail 'wrong gls fixture'
  test_links
fi
