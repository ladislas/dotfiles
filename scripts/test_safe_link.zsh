#!/bin/zsh -f
# Run from validate_bootstrap.sh with a private command path and empty fixture home.
set -e
local root="$1"
source "$root/scripts/helpers/include.sh"
[[ $HOME == /tmp/bootstrap.*/links && $BOOTSTRAP_HOME == "$HOME" ]] || exit 1
cd "$HOME"
local src="$HOME/source" target="$HOME/item" backups="$HOME/.bootstrap-backup"
local TEMP_FILE="$TMPDIR/try-output"
function try { source "$root/scripts/helpers/try.sh" "$@" }
function fail { print -ru2 -- "FAIL: $*"; exit 1 }
function date { echo 20000101000000 }

mkdir "$src" old
print sentinel >old/file
ln -s old "$target"
if safe_link "$HOME/missing" "$target"; then fail 'accepted missing source'; fi
[[ $(readlink "$target") == old && ! -e $backups ]] || fail 'missing source changed target'

# Repeat with local drift under a frozen clock. Moving a relative link changes
# where it resolves, so inspect its literal text, not its resolved destination.
rm "$target"
for previous in old "$HOME/old" '../gone away'; do
  ln -s "$previous" "$target"
  safe_link "$src" "$target"
  [[ $(readlink "$target") == "$src" ]] || fail 'wrong replacement'
  rm "$target"
done
for generation in first second; do
  print "$generation" >"$target"
  safe_link "$src" "$target"
  [[ $generation == second ]] || rm "$target"
done
local inode=$(stat -f %i "$target")
safe_link "$src" "$target"
[[ $(stat -f %i "$target") == $inode ]] || fail 'relinked correct target'
local files=($backups/item.*/original(N.)) links=($backups/item.*/original(N@))
[[ $#files == 2 && $#links == 3 && $(<old/file) == sentinel ]] || fail 'wrong generations or referent'
local texts=()
for entry in $links; do texts+=("$(readlink "$entry")"); done
for previous in old "$HOME/old" '../gone away'; do
  (( ${texts[(Ie)$previous]} )) || fail "lost link: $previous"
done
local bytes=("$(<$files[1])" "$(<$files[2])")
(( ${bytes[(Ie)first]} && ${bytes[(Ie)second]} )) || fail 'lost file bytes'

# Inject failures at the filesystem boundary, including through the real try.
target="$HOME/conflict"
ln -s 'old' "$target"
function ln {
  [[ $fault != prepare ]] || return 1
  command ln "$@"
}
function mv {
  case "${fault}:${1:t}" in
    move:conflict|restore:original) return 1 ;;
    replace:new|restore:new)
      [[ ! -L $target && -L ${1:h}/original ]] || fail 'replacement before saving original'
      return 1 ;;
    replace:original) restored=true ;;
  esac
  command mv "$@"
}
restored=false
for fault in prepare move replace; do
  if safe_link "$src" "$target"; then fail "accepted $fault failure"; fi
  [[ $(readlink "$target") == old ]] || fail "lost original: $fault"
  local leftovers=($backups/conflict.*(N))
  (( ! $#leftovers )) || fail "left temporary files: $fault"
done
$restored || fail 'restore not attempted'
fault=restore
if (try safe_link "$src" "$target") >log 2>&1; then fail 'accepted restore failure'; fi
local retained=($backups/conflict.*/original(N@))
[[ $#retained == 1 && $(readlink "$retained[1]") == old && ! -L $target ]] || fail 'lost recovery link'
[[ $(<log) == *"$retained[1]"* && $(<old/file) == sentinel ]] || fail 'missing recovery path or changed referent'
local staged=($backups/*/new(N))
(( ! $#staged )) || fail 'left staged links'
