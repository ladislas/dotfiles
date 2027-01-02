#!/usr/bin/env zsh

trap 'exit 1' INT HUP TERM

typeset -x DOTFILES_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
typeset -ga FAILED_COMMANDS=()
typeset -ga CAN_FAIL_COMMANDS=()
typeset -ga ARG_ARRAY=()

typeset -gx DRY_RUN=false
typeset -gx FORCE=false
typeset -gx BOOTSTRAP_HOME="${BOOTSTRAP_HOME:-}"
typeset -gx COMPUTER_NAME=""
typeset -gx BREW_PREFIX=""

typeset -g VERBOSE_LEVEL=0
typeset -g RUN_ALL=false
typeset -g RUN_CI=false

typeset -ga QUALIFIER_FLAGS=("-v" "-vv" "--verbose" "--force")
typeset -ga MAIN_FLAGS=("--all" "--ci" "--dry-run")
# Canonical execution order, independent of argument or preset order.
typeset -ga DOMAIN_FLAGS=(
	"--hello"
	"--brew"
	"--apps-install"
	"--apps-config"
	"--zsh"
	"--login-shell"
	"--git"
	"--nvim"
	"--data"
	"--dev"
	"--macos"
	"--rsync"
)
typeset -ga ALL_DOMAIN_FLAGS=(
	"--hello"
	"--zsh"
	"--git"
	"--nvim"
	"--data"
	"--macos"
	"--brew"
	"--apps-install"
	"--dev"
)
typeset -ga CI_DOMAIN_FLAGS=(
	"--hello"
	"--git"
	"--nvim"
	"--data"
	"--dev"
)

source "$DOTFILES_DIR/scripts/helpers/include.sh" || exit 1

function try {
	. "$DOTFILES_DIR/scripts/helpers/try.sh" "$@" || exit 1
}

function try_can_fail {
	try -x "$@"
}

function print_available_args {
	typeset -a available_args
	available_args=(
		"${QUALIFIER_FLAGS[@]}"
		"${MAIN_FLAGS[@]}"
		"${DOMAIN_FLAGS[@]}"
		"--computer_name=<value>"
	)
	printf '%s\n' "Choose --all, --ci, or explicit domains. Do not mix presets and domains."
	printf '%s\n' "--all excludes --login-shell and desktop state. Choose --apps-config (apply) or --rsync (export) explicitly."
	printf '%s\n' "--all and --macos require --computer_name=<value>."
	printf '%s\n' "Available arguments: ${available_args[*]}"
}

function fail_with_usage {
	printf '%s\n' "$1"
	print_available_args
	exit 1
}

function parse_args {
	if [ $# -eq 0 ]; then
		fail_with_usage "💥 No arguments have been passed."
	fi

	while [ $# -gt 0 ]; do
		case "$1" in
			-v|--verbose)
				VERBOSE_LEVEL=1
				;;
			-vv)
				VERBOSE_LEVEL=2
				;;
			--force)
				FORCE=true
				;;
			--dry-run)
				DRY_RUN=true
				;;
			--all)
				RUN_ALL=true
				;;
			--ci)
				RUN_CI=true
				;;
			--computer_name=*)
				COMPUTER_NAME="${1#--computer_name=}"
				if [ -z "$COMPUTER_NAME" ]; then
					fail_with_usage "💥 --computer_name requires a non-empty value."
				fi
				;;
			*)
				if ! array_contains "$1" "${DOMAIN_FLAGS[@]}"; then
					fail_with_usage "💥 Unrecognized argument: $1"
				fi
				ARG_ARRAY+=("$1")
				;;
		esac
		shift
	done

	if [[ "$RUN_ALL" == true && "$RUN_CI" == true ]]; then
		fail_with_usage "💥 Cannot combine --all and --ci."
	fi
	if [[ "$RUN_ALL" == true || "$RUN_CI" == true ]] && (( ${#ARG_ARRAY} )); then
		fail_with_usage "💥 Cannot combine a preset with explicit domains."
	fi
	if args_contain '--apps-config' && args_contain '--rsync'; then
		fail_with_usage "💥 Cannot combine desktop apply (--apps-config) and export (--rsync)."
	fi

	if [[ "$RUN_ALL" == true ]]; then
		ARG_ARRAY=("${ALL_DOMAIN_FLAGS[@]}")
	elif [[ "$RUN_CI" == true ]]; then
		ARG_ARRAY=("${CI_DOMAIN_FLAGS[@]}")
	fi

	if array_is_empty "${ARG_ARRAY[@]}"; then
		fail_with_usage "💥 No setup domains were selected."
	fi

	# Intersect in DOMAIN_FLAGS order so each selected domain runs once.
	ARG_ARRAY=("${(@)DOMAIN_FLAGS:*ARG_ARRAY}")
}

function confirm_preset {
	if [[ "$RUN_ALL" == true ]]; then
		if [[ "$FORCE" != true ]]; then
			echo ""
			echo "🔥 🔥 🔥"
			echo "You are about to run the --all preset (no desktop apply or export). This is NOT recommended"
			echo "unless you know what you are doing! Unexpected behaviors can occur!"
			echo "🔥 🔥 🔥"
			echo ""
			echo "Please confirm that you have read the source files and are okay with that."
			printf '👀 Are you sure you want to continue? (y/n) '
			read
			if [[ ! "$REPLY" =~ ^[Yy]$ ]]; then
				echo ""
				echo "Goodbye, come again!..."
				exit 0
			fi
		fi

		echo ""
		echo "⚠️   Running bootstrap with --all! ⚠️"
		echo "	${ARG_ARRAY[*]}"
	fi

	if [[ "$RUN_CI" == true ]]; then
		echo ""
		echo "🔬 Running bootstrap for testing with the following args: 🧪"
		echo "	${ARG_ARRAY[*]}"
	fi
}

function configure_runtime_paths {
	if in_sandbox; then
		export HOME="${BOOTSTRAP_HOME:a}"
		export XDG_CONFIG_HOME="$HOME/.config"
		export XDG_DATA_HOME="$HOME/.local/share"
		export XDG_STATE_HOME="$HOME/.local/state"
		export XDG_CACHE_HOME="$HOME/.cache"
		export GH_CONFIG_DIR="$XDG_CONFIG_HOME/gh"

		# Check before mkdir, chmod or an external tool can follow a parent.
		check_redirected_paths "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" || exit 1
		if args_contain --git; then
			check_redirected_paths "$HOME/.gnupg" || exit 1
		fi
		if args_contain --dev; then
			check_redirected_paths "$HOME/dev" "$XDG_CONFIG_HOME/worktrunk" \
				"$GH_CONFIG_DIR"/{config,hosts}.yml "$XDG_STATE_HOME/gh/device-id" "$XDG_CACHE_HOME/gh" || exit 1
		fi
	fi
}

function detect_brew_prefix {
	if command -v brew >/dev/null 2>&1; then
		BREW_PREFIX="$(brew --prefix)" || return 1
	elif [[ -x /opt/homebrew/bin/brew ]]; then
		BREW_PREFIX=/opt/homebrew
	fi
}

function add_brew_paths {
	if [ -z "$BREW_PREFIX" ]; then
		return 0
	fi

	print_action "Add brew to path"
	fake_try "export PATH=\"$BREW_PREFIX/bin:\$PATH\""
	export PATH="$BREW_PREFIX/bin:$PATH"

	if [ -d "$BREW_PREFIX/opt/coreutils/libexec/gnubin" ]; then
		print_action "Add gnubin to path"
		fake_try "export PATH=\"$BREW_PREFIX/opt/coreutils/libexec/gnubin:\$PATH\""
		export PATH="$BREW_PREFIX/opt/coreutils/libexec/gnubin:$PATH"
	fi
}

function selection_requires_brew_bootstrap {
	for arg in "${ARG_ARRAY[@]}"; do
		case "$arg" in
			--brew|--apps-install|--apps-config)
				return 0
				;;
		esac
	done

	return 1
}

function install_prerequisites {
	# --dev also needs gh on PATH, but must never trigger installation.
	selection_requires_brew_bootstrap || args_contain --dev || return 0
	detect_brew_prefix || {
		print -u2 'Could not determine Homebrew prefix.'
		exit 1
	}
	add_brew_paths
	selection_requires_brew_bootstrap || return 0

	print_section "Checking for brew & coreutils"
	if ! command -v brew >/dev/null 2>&1; then
		print_action "Install brew"
		local installer
		installer="$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" &&
			/bin/bash -c "$installer" && detect_brew_prefix && add_brew_paths &&
			command -v brew >/dev/null 2>&1 || {
				print -u2 'Could not install Homebrew. Check /opt/homebrew/bin/brew.'
				exit 1
			}
	fi

	if ! command -v gls >/dev/null 2>&1; then
		print_action "Install coreutils"
		brew install coreutils && command -v gls >/dev/null 2>&1 || {
			print -u2 'Could not install coreutils. Check gls on PATH.'
			exit 1
		}
		add_brew_paths
	fi
}

function validate_execution_plan {
	if args_contain '--macos' && [ -z "$COMPUTER_NAME" ]; then
		echo "💥 --macos requires a computer name to be set with --computer_name=YOUR_NAME"
		exit 1
	fi

	if ! in_sandbox; then
		return 0
	fi

	typeset -a sandbox_unsupported=()
	for arg in "${ARG_ARRAY[@]}"; do
		case "$arg" in
			--zsh|--login-shell|--brew|--apps-install|--apps-config|--macos|--rsync)
				sandbox_unsupported+=("$arg")
				;;
		esac
	done

	if ! array_is_empty "${sandbox_unsupported[@]}"; then
		echo "💥 Sandbox mode only supports user-scoped setup domains. Unsupported args: ${sandbox_unsupported[*]}"
		exit 1
	fi
}

function ensure_sudo_if_needed {
	if args_contain '--macos' || args_contain '--brew'; then
		if ! sudo -n true 2>/dev/null; then
			echo ""
			echo "🔐 Args --macos & --brew require sudo to run. 🔐"
			ask_for_sudo
		fi
	fi
}

typeset -g sudo_keepalive_pid=""
function stop_sudo_keepalive {
	if [[ -n "$sudo_keepalive_pid" ]]; then
		kill "$sudo_keepalive_pid" 2>/dev/null
		wait "$sudo_keepalive_pid" 2>/dev/null
		sudo_keepalive_pid=""
	fi
}

function select_login_shell {
	local shell=/opt/homebrew/bin/zsh user account
	if [[ ! -f "$shell" || ! -x "$shell" ]]; then
		print -u2 "Missing executable $shell. Install Homebrew zsh first."
		return 1
	fi
	user="$(id -un)" && account="$(dscl . -read "/Users/$user" UserShell)" &&
		[[ "$account" == 'UserShell: /'* ]] || {
			print -u2 'Cannot determine the current account login shell.'
			return 1
		}

	grep -Fxq "$shell" /etc/shells
	local registration=$?
	if (( registration > 1 )); then
		print -u2 'Cannot read /etc/shells.'
		return 1
	elif (( registration == 1 )); then
		print_action "Register $shell"
		printf '\n%s\n' "$shell" | sudo tee -a /etc/shells >/dev/null &&
			grep -Fxq "$shell" /etc/shells || {
				print -u2 "Could not register $shell in /etc/shells."
				return 1
			}
	fi
	if [[ "$account" != "UserShell: $shell" ]]; then
		print_action "Change login shell to $shell"
		chsh -s "$shell" && account="$(dscl . -read "/Users/$user" UserShell)" &&
			[[ "$account" == "UserShell: $shell" ]] || {
				print -u2 "Could not verify $shell as the login shell for $user. Retry --login-shell."
				return 1
			}
	fi
}

function clone_nvim {
	local target="$1" stage
	mkdir -p "${target:h}" || return 1
	stage="$(mktemp -d "${target:h}/.nvim.XXXXXXXX")" || return 1
	{
		git clone --recursive https://github.com/ladislas/nvim "$stage" || return $?
		[[ -d "$stage/.git" && ! -e "$target" && ! -L "$target" ]] || {
			print -u2 "Cannot publish Neovim config. Check the clone and $target."
			return 1
		}
		mv -n "$stage" "$target" && [[ ! -e "$stage" && -d "$target/.git" ]]
	} always {
		[[ ! -d "$stage" ]] || rm -rf "$stage"
	}
}

function run_domain {
	if [[ "$1" == --hello ]]; then
		print_section 'Starting Hello, World! script'
		print_action "Make sure we're good to go"
		try echo 'Hello, World!'
		try echo "Let's get moving!"
		try_can_fail false
	elif [[ "$1" == --brew ]]; then
		print_section 'Starting brew configuration script'
		source "$DOTFILES_DIR/scripts/brew.sh"
	elif [[ "$1" == --apps-install ]]; then
		print_section 'Starting applications installation script'
		source "$DOTFILES_DIR/scripts/apps.sh"
	elif [[ "$1" == --apps-config ]]; then
		print_section 'Starting applications configuration script'
		source "$DOTFILES_DIR/scripts/apps_config.sh"
	elif [[ "$1" == --zsh ]]; then
		print_section 'Starting zsh configuration script'

		print_action 'Clean up zcompdump'
		try rm -f ~/.zcompdump
		try rm -f "$DOTFILES_DIR/zsh/.zcompdump"
		try rm -f "$DOTFILES_DIR/zsh/.zcompdump.zwc"

		print_action 'Symlink config files'
		link_zsh_config
	elif [[ "$1" == --login-shell ]]; then
		print_section 'Selecting Homebrew zsh as login shell'
		select_login_shell
	elif [[ "$1" == --git ]]; then
		print_section 'Starting git configuration script'
		print_action 'Include shared Git defaults'
		try install_git_config "$DOTFILES_DIR/git" "${XDG_CONFIG_HOME:-$HOME/.config}/git"
		print_action 'Symlink GPG agent config'
		try mkdir -p "$HOME/.gnupg"
		try chmod 700 "$HOME/.gnupg"
		try safe_link "$DOTFILES_DIR/gnupg/gpg-agent.conf" "$HOME/.gnupg/gpg-agent.conf"
	elif [[ "$1" == --nvim ]]; then
		local nvim_config_path="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"

		print_section 'Starting neovim configuration script'
		if [[ -d "$nvim_config_path" ]]; then
			print_action "Skipping existing Neovim directory (unverified): $nvim_config_path"
		elif [[ -e "$nvim_config_path" || -L "$nvim_config_path" ]]; then
			print -u2 "Not a directory: $nvim_config_path. Inspect and move it aside before retrying --nvim."
			return 1
		else
			print_action 'git clone --recursive https://github.com/ladislas/nvim'
			try clone_nvim "$nvim_config_path"
		fi
	elif [[ "$1" == --data ]]; then
		print_section 'Starting XDG Data configuration script'
		print_action 'Symlink config files'
		for source_path in "$DOTFILES_DIR"/data/*; do
			try safe_link "$source_path" "${XDG_DATA_HOME:-$HOME/.local/share}/$(basename -- "$source_path")"
		done
	elif [[ "$1" == --dev ]]; then
		print_section 'Starting personnal dev configuration script'
		source "$DOTFILES_DIR/scripts/dev.sh"
	elif [[ "$1" == --macos ]]; then
		print_section 'Starting macOS configuration script'
		source "$DOTFILES_DIR/scripts/macos.sh" || return 1
		stop_sudo_keepalive
	elif [[ "$1" == --rsync ]]; then
		print_section 'Starting rsync configuration script'
		source "$DOTFILES_DIR/scripts/rsync_config.sh"
	fi
}

parse_args "$@"
validate_execution_plan
configure_runtime_paths
if [[ "$DRY_RUN" == true ]]; then
	printf 'Execution plan: %s\n' "${ARG_ARRAY[*]}"
	exit 0
fi

confirm_preset
ensure_sudo_if_needed

typeset -gx TEMP_FILE
TEMP_FILE="$(mktemp)" || exit 1
trap 'stop_sudo_keepalive; rm -f "$TEMP_FILE"' EXIT
if in_sandbox; then
	mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" || exit 1
	echo ""
	echo "🧪 Running bootstrap with redirected home: $HOME"
fi
install_prerequisites
for domain in "${ARG_ARRAY[@]}"; do
	run_domain "$domain" || {
		FAILED_COMMANDS+=("$domain")
		list_failed_commands
	}
done
list_failed_commands
