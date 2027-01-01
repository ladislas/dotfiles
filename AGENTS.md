# Working on these macOS dotfiles

Target macOS 27 on Apple Silicon only. Do not add compatibility work for older macOS releases,
Intel Macs or Touch Bar hardware.

## Plan and review

- For substantial changes, start with the GitHub issue, its decisions and acceptance criteria.
  Resolve unclear scope before editing. Record new decisions on the issue and link it from the PR.
  Report checks, results and any unverified behavior in the PR. Small edits need only a focused diff
  and relevant checks.
- Keep `main` clean. Always create a branch: `<firstname>/<type>/<topic-more_info>`, where type is `feature`,
  `bugfix` or `release`. Example: `ladislas/feature/setup-mise-hk-linters`.
- Use `gitmoji list` to choose an emoji. Commit as `<emoji> (<topic>): <message>`, for example
  `🔧 (tooling): Add mise and hk workflow`.

## Where changes belong

- **Bootstrap:** keep one ordered plan in `bootstrap.sh` for preview and execution. Exit
  `--dry-run` after validation and display, before prompts, writes, discovery, sudo or domain scripts.
  Follow the [runtime contract](scripts/bootstrap-runtime.md) for paths, privileges and failures.
  `symlink/` supplies home files; `git/` and `zsh/` link under `~/.config`, data under `~/.local/share`.
- **Shell:** `symlink/.zshenv` sets `ZDOTDIR`. Keep `zsh/.zshenv` safe for non-interactive shells.
  Order interactive modules in `zsh/.zshrc`, with highlighting last. Keep prompt Git checks cheap.
  Until [#84](https://github.com/ladislas/dotfiles/issues/84) is fixed, set `ZSH_LOCAL_RC` before
  starting zsh to point to a file outside the checkout. The default `~/.config/zsh/local.zsh`
  follows the config symlink into the checkout, where Git can stage it.
- **Git:** follow the [shortcut safeguards](git/shortcuts.md). Keep aliases branch-neutral and avoid
  duplicating `gh` commands or depending on unmanaged tools.
- **Desktop:** follow the [desktop workflow](README.md#desktop-state-workflow). Export `Library/**`
  and `config/dock.tsv` from the main Mac, never by hand-editing plists. Keep export and apply separate.
  Manage macOS defaults explicitly in `scripts/macos.sh`.

## Choose checks by change

- **Docs and YAML:** `mise run lint` and `git diff --check`. See [local tooling](README.md#local-tooling)
  for setup and hooks. Review any `mise run lint:fix` changes before committing.
- **Tooling and CI:** keep local and CI checks on the same pinned mise tools. Use consistent,
  current major tags for shared actions. Check pre-commit coverage with `hk run pre-commit --check`.
- **Shell:** run `zsh -n` on each changed zsh file. For startup changes, test both interactive and
  non-interactive shells with a disposable home and `ZDOTDIR`.
- **Git shortcuts:** run `bash scripts/test_git_shortcuts.sh` in place of testing on a working branch.
- **Bootstrap:** run `mise run bootstrap:validate` only in a disposable checkout with a disposable
  home and isolated tool configs. Stub network, package, privilege and account operations. CI also
  exercises the runner's real home; don't replay that job on a personal Mac.
- **Desktop:** use synthetic files and stub app, Dock and system commands. Reserve live operations
  for the intended Mac with explicit approval and an independent backup.

`--dry-run` does not suppress shell startup or test commands. `BOOTSTRAP_HOME` redirects paths,
not all side effects. Inspect state before retrying: a rerun is not rollback. See the
[audit](https://github.com/ladislas/dotfiles/issues/76).
