#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{bin,home,data,scripts/helpers}
cp "$root/bootstrap.sh" "$work/"
cp "$root/scripts/helpers/include.sh" "$work/scripts/helpers/"
cd "$work"
touch data/sample

# Only expose fixture commands. Keep the real parser, plan checks and dispatcher.
ln -s /usr/bin/dirname bin/dirname
ln -s /usr/bin/basename bin/basename
for cmd in mktemp mkdir brew gls sudo git gh curl chsh rm; do
  printf '%s\n' '#!/bin/sh' 'echo "${0##*/} $*" >> calls' >"bin/$cmd"
  chmod +x "bin/$cmd"
done
printf '%s\n' 'echo "$HOME/temp"' >>bin/mktemp
cat >scripts/helpers/try.sh <<'STUBS'
echo "try $*" >> calls
case "$1 $2" in
  'echo Hello, World!') echo hello >> domains ;;
  "safe_link $PWD/zsh") echo zsh >> domains ;;
  "safe_link $PWD/git") echo git >> domains ;;
  'git clone') echo nvim >> domains ;;
  "safe_link $PWD/data/sample") echo data >> domains ;;
esac
STUBS
for script in brew apps apps_config dev macos rsync_config; do
  echo "echo $script >> domains" >"scripts/$script.sh"
done
cat >>scripts/helpers/include.sh <<'STUBS'
function read { echo confirm >> calls; builtin read "$@"; }
function ask_for_sudo { echo sudo >> calls; }
function list_failed_commands { echo "${ARG_ARRAY[*]}|${CI:-}" > plan; }
STUBS

run() {
  : >calls
  : >domains
  : >plan
  result=0
  env -i PATH="$work/bin" HOME="$work/home" ZDOTDIR="$work/home" ZSH_LOCAL_RC="$work/home/local.zsh" \
    CI="${ci:-}" BOOTSTRAP_HOME="${redirect:-}" /bin/zsh -f ./bootstrap.sh "$@" \
    <<<"${answer:-y}" >output 2>&1 || result=$?
}

fail() {
  echo "FAIL: $*" >&2
  cat output calls domains plan >&2
  exit 1
}

reject() {
  run "$@"
  [[ $result == 1 && ! -s calls && ! -s domains && ! -s plan ]] || fail "expected early rejection: $*"
}

accept() {
  local expected="$1" order="$2"
  shift 2
  run "$@"
  [[ $result == 0 && $(<plan) == "$expected|${ci:-}" ]] || fail "wrong plan: $*"
  [[ $(paste -sd ' ' domains) == "$order" ]] || fail "wrong execution order: $*"
}

reject
reject --force --dry-run -v
reject --wat
reject --macos
reject --macos --computer_name=
reject --all
reject --force --all
redirect="$work/redirect" reject --all --computer_name=test
for force in '' --force; do
  reject --apps-config $force --rsync
  reject --rsync $force --apps-config
  reject --all --ci $force --computer_name=test
  reject --ci --all $force --computer_name=test
  for preset in --all --ci; do
    for domain in --git --apps-config --rsync; do
      reject "$preset" $force "$domain" --computer_name=test
      reject "$domain" $force "$preset" --computer_name=test
    done
  done
done

all='--hello --zsh --git --nvim --data --macos --brew --apps-install --dev'
order='hello brew apps zsh git nvim data dev macos'
accept "$all" "$order" --all --computer_name=test
grep -qx confirm calls || fail 'missing confirmation'
accept "$all" "$order" --all --force --computer_name=test --all
if grep -qx confirm calls; then fail 'unexpected confirmation'; fi
answer=n run --all --computer_name=test
[[ $result == 0 && $(<calls) == confirm && ! -s plan && ! -s domains ]] || fail 'declined --all ran commands'

accept '--hello --git --nvim --data --dev' 'hello git nvim data dev' --ci --ci
ci=true accept '--git' git --git --git
accept '--dev --apps-config --brew' 'brew apps_config dev' --dev --apps-config --brew --apps-config
accept '--rsync --macos --git' 'git macos rsync_config' --rsync --macos --computer_name=test --git --rsync
echo 'Bootstrap selection checks passed.'
