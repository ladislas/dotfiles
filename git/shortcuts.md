# Merge shortcuts

Start on a clean local branch, including untracked files. These commands use
`git/shortcuts.sh` from the linked XDG Git directory. They reject detached HEAD,
self-merges and missing local branches. An already integrated source stops the
merge with a nonzero exit, including when a rebase drops the last patch.

- `git mnoff <branch>` merges a local branch into the current branch. No push.
- `git rebdef` rebases the current branch onto the **local** default named by
  `gh repo view`. A failed, empty or unresolved lookup stops the command; it
  never substitutes the feature's upstream. No pull or push.
- `git mmnoff` switches to that default, pulls fast-forward only, returns to
  the feature and rebases with merges preserved. If work remains, it copies the
  feature name to the clipboard, lease-pushes to Git's configured feature push
  remote, then switches to the default and merges. It leaves the default local.
- `wt mmnoff` is for linked worktrees only. It merges into **local `main`**,
  not the gh default, and does not fetch. Worktrunk may use an already-fetched
  upstream ahead of `main`. If checked out, `main` must be clean; another branch
  in the primary checkout is left alone. After rebase, the user pre-merge hook
  checks again and lease-pushes to Worktrunk's primary remote **before** project
  pre-merge checks and the local merge. Do not bypass hooks: `--no-hooks` is
  rejected. By default Worktrunk removes the linked worktree and merged local
  branch on success. Use `--no-remove` to keep them.

Both pushes explicitly target only the same-named feature branch, without
following tags. These rebases leave other local branches alone. Both merge
paths request a two-parent commit. Git adds 🔀️ with `merge -m`; Worktrunk uses
its native subject. Neither path amends. With signing enabled, use Worktrunk
0.80 or newer: 0.75.0 ignores `commit.gpgSign` for merge commits, so the
shortcut stops before rebase or push on that version.

## Recovery

Run `git status`, `git branch -vv` and `git worktree list` before retrying.
A failed pull can leave the default checked out. A conflict can leave a rebase
or merge open: resolve it and use `git rebase --continue` or `git merge --continue`,
or abort the corresponding operation. A rejected lease leaves the local feature
possibly rebased; inspect the remote changes before retrying, don't force past them.

**A later failure does not roll back a successful push.** Check the remote
feature and local target separately. If a project check failed, fix it in the
retained feature checkout. If only cleanup failed, verify the merge parents
with `git log -1 --format=%P <target>` before removing the worktree manually.

## Verification

Run `bash scripts/test_git_shortcuts.sh` with `git`, `wt` and `ssh-keygen` on
`PATH`. It uses a temporary home, disposable checkouts and file-only remotes.
Verified with Git 2.98.0 and Worktrunk 0.75.0 / 0.85.1, and Apple Git 2.54.0
with Worktrunk 0.75.0. Signing tests use an ephemeral SSH key, not personal GPG keys.
