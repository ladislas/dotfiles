#!/bin/bash -p
# Use the validator's private PATH and home, never host installers or accounts.
source "$(/usr/bin/dirname -- "$0")/test_bootstrap_links.sh"
home="$work/home"
mkdir repo
cd repo
ln -s "$work/bin" bin
prefix="$PWD/prefix"
shell="$prefix/bin/zsh"
mkdir -p "$home" scripts/helpers zsh symlink
cp "$root"/scripts/helpers/*.sh scripts/helpers/
cp "$root"/install.sh .
touch symlink/.zshenv shells
# Redirect fixed macOS paths in the disposable copy, not via production overrides.
sed -e "s|/opt/homebrew|$prefix|g" -e "s|/etc/shells|$PWD/shells|g" "$root/bootstrap.sh" >bootstrap.sh
ln -s /usr/bin/grep bin/grep
rm bin/brew
cat >stub <<'EOF'
#!/bin/sh
cmd=${0##*/}
printf '%s %s\n' "$cmd" "$*" >>calls
case $cmd in
  git) [ ! -e "$HOME/dev/ladislas/dotfiles" ] || exit 17; mkdir "$HOME/dev/ladislas/dotfiles" ;;
  curl)
    [ ! -e offline ] || exit 22
    echo 'mkdir -p prefix/bin && ln -s "$PWD/stub" prefix/bin/brew' ;;
  brew)
    case "$*" in
      --prefix) echo "$PWD/prefix" ;;
      'install coreutils') [ -e missing ] || ln -s /bin/ls prefix/bin/gls ;;
      'install zsh') ln -s /bin/zsh prefix/bin/zsh ;;
      *) exit 2 ;;
    esac ;;
  id) echo fixture ;;
  dscl) [ "$*" = '. -read /Users/fixture UserShell' ] || exit 2; cat account ;;
  sudo) if [ "$1" = tee ] && [ ! -e unchanged ]; then cat >>shells; fi ;;
  chsh)
    [ -e denied ] && exit 37
    [ -e unchanged ] || echo "UserShell: $2" >account ;;
  optional) echo 'optional detail' >&2; exit 19 ;;
  fatal) echo 'fatal detail' >&2; exit 23 ;;
esac
EOF
chmod +x stub
rm bin/git
for cmd in git curl id dscl sudo chsh optional fatal; do ln -s "$PWD/stub" "bin/$cmd"; done

run() {
  local expected=$1 rc=0
  shift
  : >calls
  clean CI=1 /bin/zsh -f "$@" >output 2>&1 || rc=$?
  [[ $rc == "$expected" ]] || fail "$*: expected $expected, got $rc"
}

run 0 install.sh
grep -Fq 'cd ~/dev/ladislas/dotfiles' output || fail 'missing caller instructions'
run 17 install.sh
# Stand in for package inventory; prerequisites must be usable before the domain.
echo 'try gls -d .; try brew install zsh' >scripts/brew.sh
touch offline
run 1 bootstrap.sh --brew
rm offline
touch missing
run 1 bootstrap.sh --brew
[[ -x $prefix/bin/brew && ! -e $shell ]] || fail 'continued without coreutils'
rm missing
run 0 bootstrap.sh --brew
[[ -x $prefix/bin/gls && -x $shell ]] || fail 'incomplete fresh prefix'
if grep -q '^curl ' calls; then fail 'reinstalled off-PATH Homebrew'; fi

mv "$shell" saved
run 0 bootstrap.sh --zsh
[[ -L $home/.zshenv && -L $home/.config/zsh && ! -s shells ]] || fail 'configuration needs login setup'
if grep -Eq '^(sudo|chsh|curl) ' calls; then fail 'privileged configuration'; fi
run 1 bootstrap.sh --login-shell
grep -Fq 'Missing executable' output && [[ ! -s shells ]] || fail 'missing executable not detected'
mv saved "$shell"
echo "$shell-other" >shells
echo 'UserShell: /bin/zsh' >account
touch unchanged
run 1 bootstrap.sh --login-shell
if grep -q '^chsh ' calls; then fail 'changed account without registration'; fi
rm unchanged
touch denied
run 1 bootstrap.sh --login-shell
grep -Fxq "$shell" shells && grep -Fxq "chsh -s $shell" calls || fail 'registration or change missing'
rm denied
touch unchanged
run 1 bootstrap.sh --login-shell
rm unchanged
run 0 bootstrap.sh --login-shell
[[ $(<account) == "UserShell: $shell" && $(grep -Fxc "$shell" shells) == 1 ]] || fail 'incorrect retry'
run 0 bootstrap.sh --login-shell
if grep -Eq '^(chsh|sudo) ' calls; then fail 'changed correct account'; fi

# Run the actual desktop CLI with synthetic content and stub every system command.
cp "$root"/scripts/{apps_config.sh,desktop_*.py,stop_desktop_apps.js} scripts/
clean /usr/bin/python3 -B - <<'PY'
import plistlib, sys
from pathlib import Path
sys.path.insert(0, 'scripts')
import desktop_state as desktop
for name in (*desktop.FILES, *desktop.PREFERENCES):
    file = Path('Library') / name
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_bytes(plistlib.dumps({'AppleSymbolicHotKeys': {'1': {'enabled': True}}}))
Path('snapshot').write_bytes(plistlib.dumps({'persistent-apps': [], 'persistent-others': []}))
Path('config').mkdir()
Path('config/dock.tsv').write_text(desktop.dock.HEADER + '\n' + ''.join(
    f'others\tfolder\talways\t~/{name}\t\t0\t2\n' for name in ('First', 'Second')))
PY
mkdir "$home"/{First,Second}
cat >desktop <<'EOF'
#!/bin/sh
printf '%s %s\n' "${0##*/}" "$*" >>calls
case ${0##*/} in
  mdfind) echo installed ;;
  osascript) echo stopped ;;
  defaults) if [ "$1" = export ]; then cat snapshot; else cat >restored; fi ;;
  dockutil) if [ "$3" = "$HOME/Second" ]; then exit 42; fi ;;
esac
EOF
chmod +x desktop
for cmd in defaults mdfind osascript open dockutil killall; do ln -s "$PWD/desktop" "bin/$cmd"; done

echo 'try_can_fail optional; try fatal' >scripts/apps.sh
echo 'echo continued >>calls' >scripts/rsync_config.sh
for domain in apps-config dev apps-install; do
  for level in '' -v -vv; do
    rm -rf "$home/Library"
    rm -f restored
    if [[ $domain == dev ]]; then
      run 1 bootstrap.sh --hello --dev --rsync $level
      if grep -q continued calls; then fail 'continued past missing script'; fi
    else
      run 1 bootstrap.sh --hello "--$domain" $level </dev/null
    fi
    if [[ -z $level ]]; then cp calls expected; fi
    cmp -s calls expected || fail "different command order: $domain $level"
    case $domain in
      apps-config)
        cmp -s snapshot restored || fail 'missing Dock restoration'
        grep -Fq 'dockutil --add #2 (exit 42)' output || fail 'lost failing Dock command'
        grep -Fq 'previous domain restored' output || fail 'lost recovery status'
        if grep -Fq "$home/Second" output; then fail 'leaked private Dock path'; fi ;;
      dev) grep -Fq 'scripts/dev.sh' output || fail 'missing script not identified' ;;
      apps-install)
        grep -q 'fatal detail' output && grep -q 'exit 23' output || fail 'lost fatal error'
        grep -q 'exit 19' output || fail 'missing optional status'
        if [[ -n $level ]]; then grep -q 'optional detail' output || fail 'missing verbose detail'; fi ;;
    esac
  done
done
echo 'echo repaired >>calls' >scripts/dev.sh
run 0 bootstrap.sh --dev --rsync
grep -qx repaired calls && grep -qx continued calls || fail 'retry stopped after repair'
echo 'Bootstrap retry checks passed.'
