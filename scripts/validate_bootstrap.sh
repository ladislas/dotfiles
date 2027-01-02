#!/bin/bash -p
set -euo pipefail

source "$(/usr/bin/dirname -- "$0")/test_bootstrap_links.sh"
home="$work/home"
redirect="$home"
mkdir -p "$home"
env -i HOME="$home" TMPDIR="$work/tmp" PATH=/usr/bin:/bin /bin/bash "$root/scripts/test_bootstrap_selection.sh"

echo 'Fresh prefix, login shell and failure reporting'
env -i PATH="$work/bin:/usr/bin:/bin" /bin/bash -p "$root/scripts/test_bootstrap_retries.sh"

echo 'Portable configuration and staging isolation'
env -i PATH=/usr/bin:/bin /bin/bash "$root/scripts/test_portable_config.sh"

echo 'Link conflicts and recovery'
mkdir "$work/links"
clean HOME="$work/links" BOOTSTRAP_HOME="$work/links" /bin/zsh -f "$root/scripts/test_safe_link.zsh" "$root"

echo 'Malformed Git input is a negative control only'
printf 'preexisting git config\n' >"$work/malformed"
if clean /usr/bin/git config --file "$work/malformed" --list >"$work/output" 2>&1; then
  fail 'Git accepted malformed input'
fi
grep -q 'bad config line 1' "$work/output" || fail 'unexpected Git failure'

# Hostile, but still disposable: startup code and gh must never write here.
gh_dir="$work/caller/gh"
printf 'echo startup >>"%s/caller/sentinel"\n' "$work" >"$work/startup/.zshenv"
cp "$work/startup/.zshenv" "$home/.zshenv"
clean gh alias set prco 'pr list'
cp -R "$work/caller" "$work/original"
test_links

echo 'Non-redirected dev import preserves existing aliases'
redirect=''
gh_dir="$work/gh"
clean gh alias set prco 'pr list'
clean gh alias set unrelated 'issue list'
for phase in first second; do
  bootstrap --dev || { diagnostics; fail "dev import ($phase)"; }
  clean gh alias list >"$work/aliases"
  for alias in 'prco: pr list' 'unrelated: issue list' 'prvw: pr view --web'; do
    grep -Fxq "$alias" "$work/aliases" || fail "wrong alias: $alias"
  done
done

reject() {
  local expected=$1
  shift
  if bootstrap "$@"; then fail "unexpected success: $*"; fi
  grep -Fq -- "$expected" "$work/output" || { diagnostics; fail "missing rejection: $expected"; }
}

echo 'Redirected writes cannot escape through a symlink'
mkdir "$work/outside"
printf 'outside sentinel\n' >"$work/outside/config"
cp -R "$work/outside" "$work/expected"
for parent in .config .local .local/share .local/state/gh .gnupg .config/worktrunk .config/gh dev .config/.bootstrap-backup; do
  home="$(mktemp -d "$work/escape.XXXXXX")"
  redirect="$home"
  mkdir -p "$(dirname "$home/$parent")"
  ln -s "$work/outside" "$home/$parent"
  if [[ $parent == .config/.bootstrap-backup ]]; then
    ln -s "$root/git" "$home/.config/git"
    reject 'Running install_git_config' --git
    [[ -L $home/.config/git && $home/.config/git -ef $root/git ]] || fail 'moved original through backup link'
  else
    reject 'Unsafe redirected path' --git --data --dev
    reject 'Unsafe redirected path' --dry-run --git --data --dev
  fi
  diff -rq "$work/expected" "$work/outside" || fail "external write through $parent"
done

echo 'Offline Neovim rerun'
home="$work/nvim"
redirect="$home"
nvim="$home/.config/nvim"
touch "$work/tmp/submodule-failure"
reject 'submodule checkout failed' --nvim
grep -q 'exit 31' "$work/output" || fail 'lost clone status'
[[ ! -e $nvim && ! -L $nvim ]] || fail 'published partial clone'
if compgen -G "$home/.config/.nvim.*" >/dev/null; then fail 'abandoned partial clone'; fi
rm "$work/tmp/submodule-failure"
bootstrap --nvim || fail 'retry failed'
[[ $(<"$nvim/init.lua") == installed ]] || fail 'missing completed checkout'
bootstrap --nvim || fail 'rerun failed'
grep -q 'unverified' "$work/output" || fail 'missing skip message'

mv "$nvim" "$home/installed"
mkdir "$nvim"
echo custom >"$nvim/init.lua"
bootstrap --nvim || fail 'custom directory rejected'
[[ $(<"$nvim/init.lua") == custom ]] && grep -q 'unverified' "$work/output" || fail 'custom config'
mv "$nvim" "$home/custom"
echo original >"$nvim"
reject 'Not a directory' --nvim
[[ $(<"$nvim") == original ]] || fail 'replaced file'
rm "$nvim"
ln -s missing "$nvim"
reject 'Not a directory' --nvim
[[ $(readlink "$nvim") == missing ]] || fail 'replaced broken link'
[[ $(wc -l <"$work/tmp/clones") -eq 2 ]] || fail 'expected two clone attempts'

reject 'Unsupported args: --brew' --brew
reject 'Unrecognized argument: --wat' --wat
reject '--macos requires a computer name' --dry-run --macos
bootstrap --hello || { diagnostics; fail 'hello'; }
grep -q 'The following commands have failed but it' "$work/output" || fail 'missing recoverable failure summary'

echo 'Synthetic desktop recovery'
clean /usr/bin/python3 -B "$root/scripts/test_desktop.py"

echo 'Dock manifest failure reporting'
DOCK_TEST_ROOT="$work/dock-test"
mkdir -p "$DOCK_TEST_ROOT/scripts/helpers"
ln -s "$root/scripts/apps_config.sh" "$DOCK_TEST_ROOT/scripts/apps_config.sh"
for module in desktop_state.py desktop_dock.py desktop_preferences.py; do
  cp "$root/scripts/$module" "$DOCK_TEST_ROOT/scripts/"
done
ln -s "$root/scripts/helpers/include.sh" "$DOCK_TEST_ROOT/scripts/helpers/include.sh"
cat >"$work/bin/dockutil" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$work/bin/dockutil"
cat >"$DOCK_TEST_ROOT/run.zsh" <<EOF
#!/usr/bin/env zsh
typeset -gx DOTFILES_DIR="$DOCK_TEST_ROOT"
typeset -gx HOME="$work/dock-home"
typeset -ga FAILED_COMMANDS=()
typeset -ga CAN_FAIL_COMMANDS=()
source "\$DOTFILES_DIR/scripts/helpers/include.sh"
mkdir -p "\$HOME"
source "\$DOTFILES_DIR/scripts/apps_config.sh"
EOF
if clean /bin/zsh -f "$DOCK_TEST_ROOT/run.zsh" >"$work/dock-failure.log" 2>&1; then
  fail 'apps_config unexpectedly succeeded without a Dock manifest'
fi
grep -q 'Dock manifest not found' "$work/dock-failure.log" || fail 'missing Dock manifest error output'
grep -q 'The following commands have failed' "$work/dock-failure.log" || fail 'missing failed command summary for Dock manifest failure'
grep -q 'desktop apply' "$work/dock-failure.log" || fail 'missing desktop apply failure entry'
! grep -q 'command not found: print_error' "$work/dock-failure.log" || fail 'unexpected print_error shell failure present'

echo 'Dry-run leaves the redirected home absent'
home="$work/dry"
redirect="$home"
bootstrap --dry-run --ci || { diagnostics; fail 'dry run'; }
[[ ! -e $home && ! -L $home ]] || fail 'created redirected home during dry run'
diff -rq "$work/expected" "$work/outside" || fail 'outside write during dry run'
diff -rq "$work/original" "$work/caller" || fail 'external gh or startup write'
echo 'Bootstrap validation passed.'
