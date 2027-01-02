#!/bin/bash
# Run from any checkout. Only the gh lookup and macOS clipboard are stand-ins.
set -eu
if [ "${1:-}" != --isolated ]; then
	exec env -i PATH="$PATH" /bin/bash "$0" --isolated
fi
root=$(cd "$(dirname "$0")/.." && pwd)
HOME=$(mktemp -d)
export HOME
trap 'rm -rf "$HOME"' EXIT
export XDG_CONFIG_HOME=$HOME/.config WORKTRUNK_CONFIG_PATH=$root/config/worktrunk/config.toml
export PATH=$HOME/bin:$PATH GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file GIT_EDITOR=: GIT_PAGER=cat
mkdir -p "$HOME/bin" "$XDG_CONFIG_HOME"
mkdir "$HOME/fixture"
cp -R "$root/git" "$HOME/fixture/"
ZDOTDIR="$HOME" ZSH_LOCAL_RC="$HOME/local.zsh" DOTFILES_DIR="$HOME/fixture" /bin/zsh -f -c '
	source "$1/scripts/helpers/include.sh"
	install_git_config "$DOTFILES_DIR/git" "$XDG_CONFIG_HOME/git"
' _ "$root"
cat > "$HOME/bin/gh" <<'EOF'
#!/bin/sh
echo "$DEFAULT"
exit "${GH_STATUS:-0}"
EOF
cat > "$HOME/bin/pbcopy" <<'EOF'
#!/bin/sh
cat > "$HOME/clipboard"
EOF
chmod +x "$HOME/bin/"*
cd "$HOME"
git --version
wt --version
git config --global user.name Tester
git config --global user.email test@example.org
git config --global commit.gpgsign false
git config --global color.ui false

fixture() {
	echo "Testing $1"
	export DEFAULT=${2:-main} GH_STATUS=0
	base=$(mktemp -d "$HOME/case.XXXXXX")
	repo=$base/repo
	remote=$base/origin.git
	git init -q --bare -b "$DEFAULT" "$remote"
	git init -q -b "$DEFAULT" "$repo"
	cd "$repo"
	git remote add origin "$remote"
	echo base > file
	git add file
	git commit -qm base -m 'keep this body'
	git push -qu origin "$DEFAULT"
	git remote set-head origin "$DEFAULT"
	git switch -qc feature
	git push -qu origin feature
	git tag -a private -m local
	start=$(git rev-parse HEAD)
}

change() {
	echo "$1" > "$1"
	git add "$1"
	git commit -qm "$1"
}

run() {
	local expected=$1 result=0
	shift
	: > "$HOME/trace"
	rm -f "$HOME/clipboard"
	GIT_TRACE="$HOME/trace" "$@" > "$HOME/output" 2>&1 || result=$?
	if { [ "$expected" = ok ] && [ "$result" != 0 ]; } || { [ "$expected" = fail ] && [ "$result" = 0 ]; }; then
		cat "$HOME/output" >&2
		echo "Expected $expected: $*" >&2
		exit 1
	fi
	if grep -E 'built-in: git commit .*--amend' "$HOME/trace"; then exit 1; fi
}

snapshot() {
	git show-ref
	git --git-dir="$remote" show-ref
	git worktree list --porcelain
	git log -1 --format=%B
	git ls-files --stage
	git status --porcelain -b
	git diff --binary
}

reject() {
	snapshot > "$HOME/before"
	run fail "$@"
	snapshot > "$HOME/after"
	diff -u "$HOME/before" "$HOME/after"
	if grep -E 'built-in: git (push|pull|switch|checkout|rebase|merge|commit) ' "$HOME/trace"; then exit 1; fi
	test ! -e "$HOME/clipboard"
}

parents() {
	test "$(git log -1 --format=%P "$1")" = "$2 $3"
}

fixture 'equal tips with staged work'
touch staged; git add staged
reject git mnoff main
git reset -q; rm staged
reject git mnoff main
reject git mnoff feature
reject git mnoff --abort
reject git mnoff main feature
reject git mnoff
reject git mmnoff
change ahead
reject git mmnoff --no-verify
git config branch.feature.pushRemote missing
reject git mmnoff
git config --unset branch.feature.pushRemote
git switch -q main
reject git mnoff main
reject git mmnoff
grep -F 'Cannot merge the default branch (main) into itself. Switch to a feature branch first.' "$HOME/output"
run ok git mnoff feature
parents main "$start" "$(git rev-parse feature)"
git log -1 --format=%s | grep '^🔀️ '
reject git mnoff feature
git switch -q feature
reject git mmnoff

fixture 'non-main default and failed lookup' trunk
git switch -qc wrong
change unrelated
git switch -q feature
change work
git branch sibling
git switch -q trunk
change upstream
reject git mmnoff
grep -F 'Cannot merge the default branch (trunk) into itself.' "$HOME/output"
git switch -q feature
git branch -qu wrong
for DEFAULT in '' missing trunk; do
	if [ "$DEFAULT" = trunk ]; then GH_STATUS=1; fi
	reject git rebdef
	reject git mmnoff
done
GH_STATUS=0
old=$(git rev-parse sibling)
run ok git rebdef
test "$(git rev-parse HEAD^)" = "$(git rev-parse trunk)"
test "$(git rev-parse sibling)" = "$old"

fixture 'feature push, unrelated refs and signing' trunk
change work
git branch sibling
old=$(git rev-parse HEAD)
git switch -q trunk
change upstream
target=$(git rev-parse HEAD)
git switch -q feature
git init --bare -q "$base/fork.git"
git remote add fork "$base/fork.git"
git config branch.feature.pushRemote fork
git config remote.fork.push refs/heads/sibling
ssh-keygen -q -t ed25519 -N '' -f "$HOME/key"
git config --global gpg.format ssh
git config --global user.signingkey "$HOME/key"
run ok git -c commit.gpgsign=true mmnoff
parents trunk "$target" "$(git rev-parse feature)"
git cat-file commit trunk | grep '^gpgsig '
test "$(git branch --show-current)" = trunk
test "$(git rev-parse sibling)" = "$old"
test "$(git --git-dir="$base/fork.git" show-ref)" = "$(git rev-parse feature) refs/heads/feature"
test "$(git --git-dir="$remote" rev-parse feature)" = "$start"
test "$(cat "$HOME/clipboard")" = feature

fixture 'dirty, detached and failed pull'
change work
touch untracked
reject git mmnoff
rm untracked
git switch -q --detach
reject git mmnoff
reject git mnoff main
reject git rebdef
git switch -q feature
git remote set-url origin "$base/missing"
reject git mmnoff
git remote set-url --push origin "$remote"
git remote set-url --add --push origin "$base/second"
reject git mmnoff
git remote set-url --delete --push origin 'second$'
run fail git mmnoff
grep 'built-in: git pull' "$HOME/trace"
test "$(git branch --show-current)" = main
test "$(git rev-parse main)" = "$start"
if grep 'built-in: git push' "$HOME/trace"; then exit 1; fi

linked() {
	git switch -q main
	git worktree add -q "$base/linked" feature
	cd "$base/linked"
}

# A rebases onto main while B can publish independently to the same feature.
lease_case() {
	local tool=$1 scenario=$2 old target peer
	fixture "$tool: $scenario"
	git switch -q main
	change upstream
	git push -q --no-follow-tags origin main
	target=$(git rev-parse HEAD)
	git clone -qb feature "$remote" "$base/a"
	cd "$base/a"
	git branch -q main origin/main
	if [ "$tool" = wt ]; then linked; fi
	change local
	old=$(git rev-parse HEAD)
	case $scenario in
		rebase|concurrent) git push -q origin feature ;;
		pushurl|fork)
			git clone -q --bare "$remote" "$base/fork.git"
			remote=$base/fork.git
			if [ "$scenario" = pushurl ]; then
				git remote set-url --push origin "$remote"
			else
				git remote add fork "$remote"
				git config remote.pushDefault origin
				git config branch.feature.pushRemote fork
			fi ;;
	esac
	git clone -qb feature "$remote" "$base/b"
	(cd "$base/b"; change peer)
	peer=$(git -C "$base/b" rev-parse HEAD)
	case $scenario in
		unseen|fetched|pushurl|fork)
			git -C "$base/b" push -q origin feature
			if [ "$scenario" = fetched ]; then git fetch -q origin; fi
			reject "$tool" mmnoff
			grep -q 'unaccounted-for work' "$HOME/output" ;;
		concurrent)
			# Advance the remote AND refresh A's tracking ref during its rebase.
			mkdir "$base/hooks"
			git config core.hooksPath "$base/hooks"
			cat > "$base/hooks/post-rewrite" <<'EOF'
#!/bin/sh
unset $(git rev-parse --local-env-vars)
git -C "$PEER" push -q origin feature && git fetch -q origin
EOF
			chmod +x "$base/hooks/post-rewrite"
			PEER=$base/b run fail "$tool" mmnoff
			test "$(git rev-parse origin/feature)" = "$peer"
			grep -F -- "--force-with-lease=refs/heads/feature:$old" "$HOME/trace" ;;
		rebase|first)
			local name=feature expected=$old
			if [ "$scenario" = first ]; then
				name=fresh; expected=''
				git switch -qc "$name"
			fi
			if [ "$tool" = wt ]; then run ok wt mmnoff --no-remove; else run ok git mmnoff; fi
			grep -F -- "--force-with-lease=refs/heads/$name:$expected " "$HOME/trace"
			test "$(git rev-parse "$name")" != "$old"
			test "$(git rev-parse "$name^")" = "$target"
			test "$(git --git-dir="$remote" rev-parse "$name")" = "$(git rev-parse "$name")"
			parents main "$target" "$(git rev-parse "$name")"
			return ;;
	esac
	test "$(git --git-dir="$remote" rev-parse feature)" = "$peer"
	test "$(git rev-parse main)" = "$target"
	test "$(git branch --show-current)" = feature
}

for tool in git wt; do
	for scenario in unseen fetched concurrent rebase first pushurl fork; do
		lease_case "$tool" "$scenario"
	done

	fixture "$tool: patch already integrated"
	change work
	old=$(git rev-parse HEAD)
	git switch -q main
	echo work > work; git add work; git commit -qm applied
	target=$(git rev-parse HEAD)
	git switch -q feature
	git branch sibling
	if [ "$tool" = wt ]; then linked; fi
	run fail "$tool" mmnoff
	test -d "$PWD"
	test "$(git rev-parse HEAD)" = "$target"
	test "$(git rev-parse main)" = "$target"
	test "$(git rev-parse sibling)" = "$old"
	if grep 'built-in: git push' "$HOME/trace"; then exit 1; fi
	test "$(git --git-dir="$remote" rev-parse feature)" = "$start"

	fixture "$tool: rejected push"
	change work
	if [ "$tool" = wt ]; then linked; fi
	printf '#!/bin/sh\nexit 1\n' > "$remote/hooks/pre-receive"
	chmod +x "$remote/hooks/pre-receive"
	snapshot > "$HOME/before"
	run fail "$tool" mmnoff
	grep 'built-in: git push' "$HOME/trace"
	snapshot > "$HOME/after"
	diff -u "$HOME/before" "$HOME/after"

	fixture "$tool: rebase conflict"
	echo feature > file; git commit -qam feature
	git switch -q main
	echo target > file; git commit -qam target
	target=$(git rev-parse HEAD)
	git switch -q feature
	if [ "$tool" = wt ]; then linked; fi
	run fail "$tool" mmnoff
	test -n "$(git ls-files -u)"
	test "$(git rev-parse main)" = "$target"
	if grep 'built-in: git push' "$HOME/trace"; then exit 1; fi
	git rebase --abort
done

fixture 'primary subdirectory and linked no-op'
mkdir sub; cd sub
reject wt mmnoff
grep -F 'This is the primary checkout, not a linked worktree. Use git mmnoff instead.' "$HOME/output"
cd ..
linked
reject wt mmnoff
(cd "$repo"; change ahead)
reject wt mmnoff
change work
reject wt mmnoff --no-hooks
reject wt mmnoff --config-set merge.ff=true
touch staged; git add staged
reject wt mmnoff
git reset -q; rm staged
touch "$repo/untracked"
reject wt mmnoff
rm "$repo/untracked"
git switch -q --detach
reject wt mmnoff
(cd "$repo"; git switch -q feature)
git switch -q main
reject wt mmnoff

primary_state() {
	git log -1 --format='%H %B'
	git status --porcelain -b
	git ls-files --stage
	git hash-object file staged
}

for location in elsewhere absent; do
	fixture "linked merge with main $location and unrelated staged work"
	change work
	git branch sibling
	old=$(git rev-parse HEAD)
	git switch -q main
	change upstream
	target=$(git rev-parse HEAD)
	git switch -qc unrelated
	git commit -qm unrelated -m 'keep unrelated body' --allow-empty
	echo staged > staged; git add staged
	echo unstaged > file
	primary_state > "$base/before"
	if [ "$location" = elsewhere ]; then git worktree add -q "$base/target" main; fi
	git worktree add -q "$base/linked" feature
	cd "$base/linked"
	run ok wt mmnoff --no-remove
	parents main "$target" "$(git rev-parse HEAD)"
	test "$(git rev-parse sibling)" = "$old"
	test "$(git --git-dir="$remote" rev-parse feature)" = "$(git rev-parse HEAD)"
	test "$(git --git-dir="$remote" rev-parse main)" = "$start"
	test "$(git --git-dir="$remote" tag)" = ''
	if [ "$location" = elsewhere ]; then test -f "$base/target/work"; fi
	cd "$repo"
	primary_state > "$base/after"
	diff -u "$base/before" "$base/after"
done

fixture 'linked project check failure after publication'
mkdir .config
echo 'pre-merge = "exit 42"' > .config/wt.toml
git add .config; git commit -qm checks
linked
run fail wt mmnoff --yes
grep 'exit 42' "$HOME/output"
test "$(git rev-parse main)" = "$start"
test "$(git --git-dir="$remote" rev-parse feature)" = "$(git rev-parse HEAD)"
test -d "$base/linked"

fixture 'linked signing and default cleanup'
change work
old=$(git rev-parse HEAD)
linked
git config commit.gpgsign true
case $(wt --version) in
	'wt v0.'[0-7][0-9].*)
		reject wt mmnoff
		grep 'Signed merges require' "$HOME/output"
		git config commit.gpgsign false ;;
esac
run ok wt mmnoff
cd "$repo"
parents main "$start" "$old"
if [ "$(git config commit.gpgsign)" = true ]; then git cat-file commit main | grep '^gpgsig '; fi
test -f work
if git worktree list --porcelain | grep -F "$base/linked"; then exit 1; fi
echo 'Git and Worktrunk shortcut tests passed.'
