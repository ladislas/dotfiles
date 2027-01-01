# Home Sweet Home !["Github Actions Status Badge](https://github.com/ladislas/dotfiles/workflows/CI/badge.svg)

## About

These dotfiles and setup scripts target **macOS 27 on Apple Silicon only**.
Older macOS releases, Intel Macs and Touch Bar hardware are outside the supported scope.

I try to keep `$HOME` as clean as possible by using [XDG Base Directory Specification](https://standards.freedesktop.org/basedir-spec/basedir-spec-latest.html).

⚠️ Make sure you review the code before blindly using it.

## Install & Use

Make sure you have Xcode and/or the Command Line Tools are installed first:

```console
xcode-select --install
```

Install [Homebrew](https://brew.sh/):

```console
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

Clone the repo where you want, I usually do the following:

```console
mkdir -p ~/dev/ladislas
cd ~/dev/ladislas
git clone https://github.com/ladislas/dotfiles
cd dotfiles
```

or run the following (only if you are me):

```console
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/ladislas/dotfiles/main/install.sh)"
```

Then run the bootstrap process:

```console
zsh bootstrap.sh [arguments]
```

Choose one preset or one or more explicit domains. Don't mix presets with each other or with domains.
`--all` no longer applies or exports desktop state. Use `--rsync` on the main Mac or `--apps-config`
on the receiving Mac, never both in one run. See the [desktop workflow](#desktop-state-workflow).

Use `zsh bootstrap.sh --dry-run --all --computer_name=example` to validate the selection and print
the ordered domains. Preview exits before confirmation, temporary files, directory creation, Homebrew
discovery, sudo or setup. It does not check whether individual commands will succeed.

Bootstrap exits 0 after a valid preview or if you decline the `--all` prompt. Invalid selections and
failed sudo authorization exit 1. `BOOTSTRAP_HOME` redirects selected paths; it does not isolate a
real run. Check the [runtime limits](scripts/bootstrap-runtime.md#validation-limits) before retrying.

## Local Tooling

This repository also defines repo-local tooling for docs and workflow validation.

```console
mise trust
mise install
mise run hooks
mise run lint
```

- `mise trust` marks the repo-local mise configuration as trusted on your machine
- `mise install` installs the pinned local tools used by this repo
- `mise run hooks` installs git hooks through `hk`
- `mise run lint` runs the Markdown and YAML checks used locally and in CI
- `mise run lint:fix` applies autofixable Markdown changes
- `mise run bootstrap:validate` runs the same offline Bash validator as CI. Use a disposable checkout
  and home with isolated tool settings and `gh` installed. See [validation limits](scripts/bootstrap-runtime.md#validation-limits).

CI separately checks links and original backup bytes twice in a GitHub-hosted runner's real home,
with and without `gls` on the fixture PATH. **Never run that job on your Mac.** It tests the zsh
links, not package installation or login-shell changes. Check the logged `sw_vers` and `uname -m`:
a pass on another image is fixture evidence, not verification on macOS 27 Apple Silicon.

Available arguments are:

- `--all --computer_name=xxx` - run every domain except `--apps-config` and `--rsync`
- `--dry-run` - validate and print the ordered plan without running it
- `--force` - skip only the `--all` confirmation, not validation
- `--ci` - run `--hello --git --nvim --data --dev`. This preset does not set the `CI` environment
  variable, and setting `CI` does not select the preset.
- `--verbose` or `-v` - print `stderr` message of failed commands
- `-vv` - print `stdout` & `stderr` messages

Selected domains run once in this fixed order, regardless of argument order or repeated flags:

`--hello` → `--brew` → `--apps-install` → `--apps-config` → `--zsh` → `--git` → `--nvim` →
`--data` → `--dev` → `--macos --computer_name=xxx` → `--rsync`

> <https://github.com/ladislas/dotfiles/blob/main/bootstrap.sh>

### Recommended Order

```bash
# check if things work
zsh bootstrap.sh --hello

# then zsh + git
zsh bootstrap.sh --zsh --git

# start with brew + apps
zsh bootstrap.sh --brew --apps-install

# finally macos
zsh bootstrap.sh --macos --computer_name=xxx

# the rest is only needed if you are me
zsh bootstrap.sh --apps-config --dev --data --nvim
```

## Brew casks/formulae

I've removed some of the heavy casks & formulae from the script as they were taking way too much time...

To instatll them, run the following:

```bash
# swiftlint needs xcode installed
brew install swiftlint

# mandatory for signing commits — also provides pinentry-mac for Keychain passphrase storage
brew install --no-quarantine gpg-suite-no-mail

# Formulae
brew install imagemagick

# Casks
brew install --no-quarantine adoptopenjdk
brew install --no-quarantine mactex-no-gui
```

## Apps Settings

Apps must be launched first before syncronizing the settings. The script takes care of that but sometimes it might take a little longer or you might need to accept a dialog box.

## App Switcher Display

To keep the app switcher (`⌘Tab`) on the Dock's display instead of following the active window:

```sh
defaults write com.apple.dock appswitcher-dock-display -bool true && killall Dock
```

Keep the Dock on the main display to show the app switcher there. This is a manual setting; the bootstrap does not apply it.

## Desktop State Workflow

Back up local state independently before syncing. Export and apply can replace or delete files,
and the next sync can overwrite the previous backup. Run only the direction for this Mac:

1. Make desktop preference and Dock changes on the main machine.
2. Run `zsh bootstrap.sh --rsync` on the main machine to export the managed desktop roots back into the repo.
3. Review and commit the resulting `Library/**` updates plus `config/dock.tsv`.
4. Run `zsh bootstrap.sh --apps-config` on another machine to apply the managed desktop state and Dock manifest.
5. Run `zsh bootstrap.sh --macos --computer_name=<name>` to apply the explicit macOS defaults and stable machine name.

### Source-of-Truth Rules

- The main machine is the source of truth for managed desktop state.
- `Library/**` tracked desktop files and directories are exported from the main machine with `--rsync`, then applied elsewhere with `--apps-config`.
- `config/dock.tsv` is the canonical Dock manifest. Do not treat `com.apple.dock.plist` as a tracked source of truth.
- `com.apple.symbolichotkeys.plist` remains part of the managed desktop export/apply flow.
- Brave Browser and iTerm Dock entries are conditional and are only applied when those apps are installed.
