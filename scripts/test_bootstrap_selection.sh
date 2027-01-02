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
for cmd in mktemp mkdir brew gls sudo git gh curl chsh rm open osascript defaults rsync; do
  printf '%s\n' '#!/bin/sh' 'echo "${0##*/} $*" >> calls' >"bin/$cmd"
  chmod +x "bin/$cmd"
done
printf '%s\n' 'echo "$HOME/temp"' >>bin/mktemp
cat >>bin/sudo <<'STUBS'
if [ "$DENY" = yes ]; then exit 1; fi
if [ "$*" = '-n true' ] && [ -f started ]; then
  echo "$PPID $$" >renewal
  exec /bin/sleep 2
fi
STUBS
cat >scripts/helpers/try.sh <<'STUBS'
echo "try $*" >> calls
case "$1 $2" in
  'echo Hello, World!') echo hello >> domains ;;
  "safe_link $PWD/zsh") echo zsh >> domains ;;
  "install_git_config $PWD/git") echo git >> domains ;;
  'clone_nvim '*) echo nvim >> domains ;;
  "safe_link $PWD/data/sample") echo data >> domains ;;
esac
STUBS
for script in brew apps apps_config dev macos rsync_config; do
  echo "echo $script >> domains" >"scripts/$script.sh"
done
cat >>scripts/helpers/include.sh <<'STUBS'
function read { echo confirm >> calls; builtin read "$@"; }
function list_failed_commands { echo "${ARG_ARRAY[*]}|${CI:-}" > plan; }
STUBS

run() {
  : >calls
  : >domains
  : >plan
  result=0
  env -i PATH="$work/bin" HOME="$work/home" ZDOTDIR="$work/home" ZSH_LOCAL_RC="$work/home/local.zsh" \
    CI="${ci:-}" DENY="${deny:-}" BOOTSTRAP_HOME="${redirect:-}" OUTCOME="${outcome:-}" \
    /bin/zsh -f ./bootstrap.sh "$@" \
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
  run --dry-run "$@"
  [[ $result == 0 && ! -s calls && ! -s domains && ! -s plan ]] || fail "preview entered setup: $*"
  [[ $(<output) == "Execution plan: $expected" ]] || fail "wrong preview: $*"

  run "$@"
  [[ $result == 0 && $(<plan) == "$expected|${ci:-}" ]] || fail "wrong plan: $*"
  [[ $(paste -sd ' ' domains) == "$order" ]] || fail "wrong execution order: $*"
}

reject
reject --force --dry-run -v
reject --dry-run --rsync --apps-config
grep -Fq 'Cannot combine desktop apply' output || fail 'missing preview conflict diagnostic'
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

redirect="$work/redirect" reject --login-shell
for domain in --brew --macos; do
  deny=yes run --hello "$domain" --computer_name=test
  [[ $result == 1 && ! -s domains && ! -s plan ]] || fail "expected authorization failure before setup: $domain (status $result)"
  grep -qx 'sudo -v' calls || fail "missing authorization request: $domain"
  grep -q 'sudo authorization failed' output || fail "missing authorization diagnostic: $domain"
  if grep -Eq '^(brew|curl|try) ' calls; then fail "setup before authorization: $domain"; fi
done

all='--hello --brew --apps-install --zsh --git --nvim --data --dev --macos'
order='hello brew apps zsh git nvim data dev macos'
accept "$all" "$order" --all --computer_name=test
grep -qx confirm calls || fail 'missing confirmation'
accept "$all" "$order" --all --force --computer_name=test --all
if grep -qx confirm calls; then fail 'unexpected confirmation'; fi
answer=n run --all --computer_name=test
[[ $result == 0 && $(<calls) == confirm && ! -s plan && ! -s domains ]] || fail 'declined --all ran commands'

deny=yes accept '--zsh' zsh --zsh
if grep -Eq '^(sudo|chsh|curl|try chmod -R) ' calls; then fail 'system changes during --zsh'; fi
accept '--hello --git --nvim --data --dev' 'hello git nvim data dev' --ci --ci
ci=true accept '--git' git --git --git
accept '--brew --apps-config --dev' 'brew apps_config dev' --dev --apps-config --brew --apps-config
accept '--git --macos --rsync' 'git macos rsync_config' --rsync --macos --computer_name=test --git --rsync
# Exercise the real renewal loop, but stub every macOS action. Record the
# worker and its in-flight child, not bootstrap's initial sudo probe.
cp "$root/scripts/macos.sh" scripts/macos.sh
cat >scripts/helpers/try.sh <<'STUBS'
if [[ $1 == osascript ]]; then
  : >started
elif [[ $1 == open && ! -f checked ]]; then
  : >checked
  for i in {1..100}; do
    [[ -s renewal ]] && break
    /bin/sleep 0.01
  done
  [[ -s renewal ]] || exit 2
  case $OUTCOME in
    failure) exit 1 ;;
    INT|TERM|HUP) kill -s "$OUTCOME" "$$" ;;
  esac
fi
STUBS
run --dry-run --macos --computer_name=test
[[ $result == 0 && ! -s calls && ! -e started && ! -e renewal ]] || fail 'preview started macOS setup'

for outcome in success failure INT TERM HUP; do
  rm -f started checked renewal
  run --macos --computer_name=test
  [[ -s renewal && -f checked ]] || fail "renewal never started: $outcome"
  read -r worker child <renewal
  for pid in "$worker" "$child"; do
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      fail "renewal PID $pid survived: $outcome (worker $worker, child $child)"
    fi
  done
  if [[ $outcome == success ]]; then
    [[ $result == 0 ]] || fail 'macOS setup failed'
  else
    [[ $result == 1 && ! -s plan ]] || fail "setup continued: $outcome"
  fi
done
echo 'Bootstrap selection checks passed.'
