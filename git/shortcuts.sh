#!/bin/sh
# Called by the Git and Worktrunk aliases. Run from the checkout being merged.
set -eu

die() { echo "$*" >&2; exit 1; }

local_branch() {
	case $1 in ''|-*) die 'Expected a local branch name.' ;; esac
	if ! git check-ref-format "refs/heads/$1" || ! git show-ref --verify --quiet "refs/heads/$1"; then
		die "Local branch not found: $1"
	fi
}

clean() {
	changes=$(git -C "$1" status --porcelain --untracked-files=normal --ignore-submodules=none)
	[ -z "$changes" ] || die "Dirty checkout: $1"
	gitdir=$(git -C "$1" rev-parse --absolute-git-dir)
	for state in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply sequencer; do
		[ ! -e "$gitdir/$state" ] || die "Git operation in progress: $state"
	done
}

incoming() {
	if git merge-base --is-ancestor "$1" "$2"; then
		die 'Already integrated; nothing to merge.'
	else
		[ "$?" = 1 ] || die 'Cannot determine ancestry.'
	fi
	git merge-base "$1" "$2" >/dev/null || die 'No common history.'
}

merge() {
	git merge --no-ff --no-edit -m "🔀️ Merge branch '$1' into $2" "refs/heads/$1"
}

# Pin the actual push destination before pull/rebase can refresh tracking refs.
prepare_push() {
	remote=$(git config --default "$1" --get remote.pushDefault)
	remote=$(git config --default "$remote" --get "branch.$branch.pushRemote")
	url=$(git remote get-url --push --all -- "$remote")
	case $url in ''|*'
'*) die 'Expected a single push URL.' ;; esac

	feature_ref=refs/heads/$branch
	refs=$(git ls-remote --refs -- "$url" "$feature_ref")
	expected=$(printf '%s\n' "$refs" | awk -v ref="$feature_ref" '$2 == ref { print $1 }')
	# An empty expectation allows creation only. Never fetch to justify a rewrite.
	if [ -n "$expected" ]; then
		git merge-base --is-ancestor "$expected" HEAD ||
			die "Remote $remote/$branch has unaccounted-for work. Fetch and integrate it first."
	fi
}

publish() {
	[ "$(git branch --show-current)" = "$branch" ] || die 'Feature branch changed during merge.'
	[ "$(git remote get-url --push --all -- "$remote")" = "$url" ] || die 'Push destination changed during merge.'
	git push --force-with-lease="refs/heads/$branch:$expected" --no-follow-tags -- "$remote" "HEAD:refs/heads/$branch"
}

command=$1
shift
branch=$(git branch --show-current)
local_branch "$branch"
case $command in
	mnoff)
		[ "$#" = 1 ] || die 'Usage: git mnoff <branch>'
		local_branch "$1"
		[ "$branch" != "$1" ] || die 'Cannot merge a branch into itself.'
		clean .
		incoming "refs/heads/$1" HEAD
		merge "$1" "$branch"
		;;
	mmnoff|rebdef)
		[ "$#" = 0 ] || die "Usage: git $command"
		target=$(gh repo view --json defaultBranchRef --jq .defaultBranchRef.name)
		local_branch "$target"
		[ "$branch" != "$target" ] || die "Cannot merge the default branch ($target) into itself. Switch to a feature branch first."
		clean .
		ref=refs/heads/$target
		if [ "$command" = rebdef ]; then
			exec git rebase --rebase-merges --no-update-refs "$ref"
		fi
		incoming HEAD "$ref"
		fallback=$(git config --default origin --get "branch.$branch.remote")
		prepare_push "$fallback"
		git switch --no-guess "$target"
		git pull --ff-only
		git switch --no-guess "$branch"
		incoming HEAD "$ref"
		git rebase --rebase-merges --no-update-refs "$ref"
		clean .
		incoming HEAD "$ref"
		printf %s "$branch" | pbcopy
		publish
		git switch --no-guess "$target"
		merge "$branch" "$target"
		git gl -n 20
		;;
	wt-merge|wt-push)
		local_branch main
		[ "$branch" != main ] || die 'Cannot merge main into itself.'
		clean .
		checkout=$(git for-each-ref --format='%(worktreepath)' refs/heads/main)
		if [ -n "$checkout" ]; then clean "$checkout"; fi
		incoming HEAD refs/heads/main
		# Worktrunk can rebase onto an already-fetched upstream ahead of local main.
		if upstream=$(git rev-parse --verify --quiet 'main@{upstream}'); then
			incoming HEAD "$upstream"
		fi
		if [ "$command" = wt-push ]; then
			branch=$WT_MMNOFF_BRANCH
			remote=$WT_MMNOFF_REMOTE
			url=$WT_MMNOFF_URL
			expected=$WT_MMNOFF_EXPECTED
			git merge-base --is-ancestor refs/heads/main HEAD || die 'Rebase onto main before publishing.'
			publish
			exit 0
		fi
		fallback=$1
		shift
		for arg do
			case $arg in
				--no-remove|--no-rebase|--no-squash|-y|--yes) ;;
				*) die "Unsupported wt mmnoff option: $arg" ;;
			esac
		done
		signing=$(git config --type=bool --default=false --get commit.gpgsign)
		if [ "$signing" = true ]; then
			wt --version | awk -F '[v.]' '$2 > 0 || $3 >= 80 { ok=1 } END { exit !ok }' ||
				die 'Signed merges require Worktrunk 0.80 or later.'
		fi
		prepare_push "$fallback"
		# Older Worktrunk rebases inherit rebase.updateRefs. Preserve other -c options.
		n=${GIT_CONFIG_COUNT:-0}
		export "GIT_CONFIG_KEY_$n=rebase.updateRefs" "GIT_CONFIG_VALUE_$n=false" GIT_CONFIG_COUNT=$((n + 1))
		common=$(git rev-parse --path-format=absolute --git-common-dir)
		export WT_MMNOFF_BRANCH="$branch" WT_MMNOFF_REMOTE="$remote"
		export WT_MMNOFF_URL="$url" WT_MMNOFF_EXPECTED="$expected"
		wt merge main --no-ff --no-commit "$@"
		git -C "$common" gl -n 20 refs/heads/main
		;;
	*) die "Unknown shortcut: $command" ;;
esac
