# Bootstrap Runtime Contract

This document defines what sourced setup scripts under `scripts/*.sh` may rely on
when they are executed by `bootstrap.sh`.

## Runtime inputs

Bootstrap exports or initializes the following values before domain scripts run:

- `DOTFILES_DIR`: absolute path to the repository root
- `HOME`: active target home directory
- `XDG_CONFIG_HOME`: config root for user-scoped files
- `XDG_DATA_HOME`: data root for user-scoped files
- `BREW_PREFIX`: Homebrew prefix when Homebrew is installed or detected
- `COMPUTER_NAME`: machine name provided through `--computer_name=<value>`
- `DRY_RUN`: `true` when `--dry-run` was requested
- `BOOTSTRAP_HOME`: optional target home for user-scoped paths
- `ARG_ARRAY`: normalized list of selected setup domain flags

## Validation limits

`BOOTSTRAP_HOME` redirects `HOME`, XDG config, data, cache and state roots, and `GH_CONFIG_DIR`.
Use a fresh private directory. Bootstrap rejects symlinks in redirected write parents (including
backup directories), but the links it creates intentionally point into the checkout. It rejects
`--zsh`, `--brew`, `--apps-install`, `--apps-config`, `--macos` and `--rsync` in this mode.

Redirection happens **after** shell startup. It does not isolate the checkout, temporary files,
credentials, PATH, other tool settings or network access. For example, `--nvim` can still clone
from GitHub. Do not rely on path checks against concurrent changes to the tree.

Local and CI validation use `mise run bootstrap:validate`. The Bash task clears the inherited
environment except PATH for locating `gh`, and denies network access with macOS `sandbox-exec`.
The tests launch `/bin/zsh -f` with disposable home, startup and tool paths, only fixture commands,
a clone stub and the real offline gh alias commands. The separate runner-home job never sets
`BOOTSTRAP_HOME` to a test directory. Both check link targets and exact backup bytes after each
pass. Failures report the phase and check or command status in CI logs, not raw tool output.

`--dev` adds missing gh aliases and preserves existing definitions, even with `--force`.
To explicitly replace matching aliases, review the file and run
`gh alias import config/gh/aliases.yml --clobber` yourself from the checkout.

`--dry-run` only previews commands that honor it. Test in a disposable checkout and home with
isolated tool configuration and stubs for external side effects. Inspect targets and backups
before retrying a failed step; bootstrap does not roll back earlier changes.

## Logging and command helpers

Sourced scripts may use these helpers from `scripts/helpers/include.sh`:

- `print_section <message>`: print a section header
- `print_action <message>`: print a step within a section
- `fake_try <command>`: print a dry-run style command preview
- `is_ci`: true when `CI` is set
- `is_dry_run`: true when bootstrap is running in dry-run mode
- `in_sandbox`: true when bootstrap is running with redirected user-scoped paths
- `args_contain <flag>`: true when the normalized execution plan includes a flag
- `safe_link <source> <target>`: links the source at the target, moving conflicting
  non-symlinks into a sibling `.bootstrap-backup/` directory first

Command execution goes through these helpers from `bootstrap.sh`:

- `try <command...>`: fatal command helper; bootstrap stops immediately on failure
- `try_can_fail <command...>`: recoverable command helper; bootstrap records the
  failure and continues

Use `try` for operations that must succeed for the current domain to remain
trustworthy. Use `try_can_fail` only for optional or best-effort work.

## Sudo expectations

- `bootstrap.sh` acquires sudo before running `--brew` and `--macos`
- `scripts/macos.sh` may assume sudo has already been acquired
- Other domains must request sudo explicitly if they perform privileged work

## Script boundaries

Sourced domain scripts should:

- treat `HOME` and XDG paths as the only valid user-scoped destinations
- avoid re-parsing raw CLI arguments
- rely on the normalized execution plan and shared helpers instead of regex checks
- avoid writing outside user-scoped paths unless the domain is explicitly
  system-scoped

If a script needs stronger guarantees than this contract provides, update the
contract in the same change instead of relying on hidden globals or side effects.
