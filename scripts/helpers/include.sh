#!/usr/bin/env zsh

#
# Helpers
#

function array_is_empty {
	if [ $# -eq 0 ] || { [ $# -eq 1 ] && [ -z "$1" ]; }; then
		return 0
	fi

	return 1
}

function array_contains {
	local needle="$1"
	shift

	local value
	for value in "$@"; do
		if [ "$value" = "$needle" ]; then
			return 0
		fi
	done

	return 1
}

function print_section {
	echo "\n"
	echo "👷 $@ 🚧"
}

function print_action {
	echo ""
	echo "› $@"
}

function fake_try {
	echo "Running $@ ... ✅ (-)"
}

function is_ci {
	if [[ -n $CI ]]; then
		return 0
	else
		return 1
	fi
}

function args_contain {
	array_contains "$1" "${ARG_ARRAY[@]}"
}

function in_sandbox {
	if [ -n "$BOOTSTRAP_HOME" ]; then
		return 0
	fi

	return 1
}

# A redirected home is a fixture tree. Reject even dangling symlinks in
# writable parents; only the final links managed by safe_link may point out.
function check_redirected_paths {
	local candidate
	for candidate in "$@"; do
		while true; do
			if [[ -L "$candidate" || ( "$candidate" != "$HOME" && "$candidate" != "$HOME"/* ) ]]; then
				print -u2 -- "Unsafe redirected path: $candidate"
				return 1
			fi
			[[ "$candidate" == "$HOME" ]] && break
			candidate="${candidate:h}"
		done
	done
}

function preserve_zsh_override {
	local config="${XDG_CONFIG_HOME:-$HOME/.config}"
	local legacy="$config/zsh/local.zsh" dest="$config/zsh-local/local.zsh"
	[[ -e "$legacy" || -L "$legacy" ]] || return 0
	[[ ! -L "$dest" && ! -L "${dest:h}" && "${dest:A}" != "${DOTFILES_DIR:A}"/* ]] || return 1
	[[ ! -f "$dest" ]] || return 0
	[[ -f "$legacy" && ! -L "$legacy" && ! -e "$dest" ]] || return 1
	if in_sandbox; then
		check_redirected_paths "${dest:h}" || return 1
	fi
	install_entry "$legacy" "$dest" zsh-local
}

function link_zsh_config {
	try preserve_zsh_override
	try safe_link "$DOTFILES_DIR/symlink/.zshenv" "$HOME/.zshenv"
	try safe_link "$DOTFILES_DIR/zsh" "${XDG_CONFIG_HOME:-$HOME/.config}/zsh"
}

function write_git_config {
	printf '%s\n' '# dotfiles: shared Git defaults' '[include]' '    path = dotfiles.inc' || return 1
	if [[ -f "$1" ]]; then cat "$1"; fi
}

function check_git_include {
	local file="$1"
	[[ "$(/usr/bin/head -n 3 "$file")" == "$(write_git_config '')" ]] || return 1
	# Git must parse exactly one managed include, before any user overrides.
	[[ "$(managed_git_includes "$file")" == dotfiles.inc ]]
}

function managed_git_includes {
	/usr/bin/git config --file "$1" --no-includes --get-all include.path '^(\./)*dotfiles\.inc$' 2>/dev/null
}

function prepare_git_dir {
	local shared="$1" dir="$2" item
	mkdir -m 700 "$dir" || return 1
	ln -s "$shared/config" "$dir/dotfiles.inc" || return 1
	for item in shortcuts.sh ignore gitattributes; do
		[[ -f "$shared/$item" ]] && ln -s "$shared/$item" "$dir/$item" &&
			[[ "$dir/$item" -ef "$shared/$item" ]] || return 1
	done
	write_git_config '' > "$dir/config" && chmod 600 "$dir/config" &&
		[[ "$dir/dotfiles.inc" -ef "$shared/config" ]] && check_git_include "$dir/config" &&
		/usr/bin/git config --file "$dir/config" --includes --list >/dev/null 2>&1
}

# A real XDG config keeps global writes local. Git reads ~/.gitconfig afterwards.
function install_git_config {
	local shared="$1" dir="$2" file="$2/config" global="$HOME/.gitconfig" item first
	local managed=false
	if in_sandbox; then
		check_redirected_paths "${dir:h}" || return 1
	fi
	[[ "${dir:h:A}" != "${DOTFILES_DIR:A}"/* && "${dir:h:A}" != "${DOTFILES_DIR:A}" ]] || return 1
	[[ "${global:A}" != "${DOTFILES_DIR:A}"/* ]] || return 1
	[[ -f "$shared/config" && -r "$shared/config" && -s "$shared/config" ]] || {
		print -ru2 -- "Restore the shared git/config before installing dotfiles.inc."
		return 1
	}
	if [[ -L "$dir" ]]; then
		[[ "$dir" -ef "$shared" ]] || return 1
		install_entry "$shared" "$dir" git-dir || return 1
		return 0
	fi
	mkdir -p "$dir" || return 1
	[[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || return 1
	if [[ -f "$file" ]]; then
		IFS= read -r first < "$file" || true
		if [[ "$first" == '# dotfiles: shared Git defaults' ]] ||
			managed_git_includes "$file" >/dev/null; then
			if ! check_git_include "$file"; then
				print -ru2 -- "Restore this header exactly once before local settings, then retry:"
				write_git_config '' >&2
				return 1
			fi
			managed=true
		fi
	fi
	safe_link "$shared/config" "$dir/dotfiles.inc" || return 1
	[[ "$dir/dotfiles.inc" -ef "$shared/config" ]] || return 1
	for item in shortcuts.sh ignore gitattributes; do
		if [[ ( "$item" == ignore || "$item" == gitattributes ) && -f "$dir/$item" ]]; then
			continue
		fi
		safe_link "$shared/$item" "$dir/$item" || return 1
	done
	if ! $managed; then
		install_entry "$shared/config" "$file" git-config || return 1
	fi
	/usr/bin/git config --file "$file" --includes --list >/dev/null 2>&1 || {
		print -ru2 -- "Check the local Git config and dotfiles.inc for syntax or include errors."
		return 1
	}
}

function safe_link {
	install_entry "$1" "$2" link
}

function install_entry {
	local source_path="$1" target_path="$2" parent="${2:h}" kind="$3"
	local template="$parent/.bootstrap-link.XXXXXXXX" slot
	local conflict=false

	if [[ ! -e "$source_path" ]]; then
		print -ru2 -- "Missing link source: $source_path"
		return 1
	fi
	if in_sandbox; then
		check_redirected_paths "$parent" || return 1
	fi
	# Keep trailing newlines in link text significant during command substitution.
	if [[ "$kind" == link && -L "$target_path" && "$(readlink -n "$target_path" && print .)" == "$source_path." ]]; then
		return 0
	fi

	if [[ -L "$target_path" || -e "$target_path" ]]; then
		conflict=true
		local backups="$parent/.bootstrap-backup"
		if in_sandbox; then
			check_redirected_paths "$backups" || return 1
		fi
		template="$backups/${target_path:t}.XXXXXXXX"
	fi
	mkdir -p "${template:h}" || return 1
	slot="$(mktemp -d "$template")" || return 1
	{
		case "$kind" in
			link) ln -s "$source_path" "$slot/new" || return 1 ;;
			git-dir) prepare_git_dir "$source_path" "$slot/new" || return 1 ;;
			zsh-local)
				cat "$source_path" > "$slot/new" && chmod 600 "$slot/new" || return 1 ;;
			git-config)
				write_git_config "$target_path" > "$slot/new" || return 1
				chmod 600 "$slot/new" || return 1 ;;
		esac
		if $conflict; then
			mv "$target_path" "$slot/original" || return 1
		fi
		if [[ ! -e "$target_path" && ! -L "$target_path" ]] && mv "$slot/new" "$target_path"; then
			return 0
		fi

		# Never restore over a new occupant or move into its directory.
		if $conflict; then
			if [[ -e "$target_path" || -L "$target_path" ]] || ! mv "$slot/original" "$target_path"; then
				print -ru2 -- "Could not restore $target_path. Recover from: $slot/original"
			fi
		fi
		return 1
	} always {
		if [[ -L "$slot/new" || -f "$slot/new" ]]; then
			rm -f "$slot/new"
		elif [[ -d "$slot/new" ]]; then
			if [[ "$kind" == git-dir ]]; then
				rm -f "$slot/new"/{config,dotfiles.inc,shortcuts.sh,ignore,gitattributes}
			fi
			rmdir "$slot/new"
		fi
		if [[ ! -e "$slot/original" && ! -L "$slot/original" ]]; then
			rmdir "$slot"
		fi
	}
}

function ask_for_sudo {
	echo "Please enter your password."
	if ! sudo -v; then
		echo "💥 sudo authorization failed." >&2
		exit 1
	fi
}

function list_failed_commands {
	ret=0
	echo ""
	if array_is_empty "${FAILED_COMMANDS[@]}" && array_is_empty "${CAN_FAIL_COMMANDS[@]}" ; then
		echo "🎉 The bootstrap process completed successfully! 💪"
	else
		if ! array_is_empty "${CAN_FAIL_COMMANDS[@]}" ; then
			echo "⚠️ The following commands have failed but it's okay: ⚠️"
			for cmd in "${CAN_FAIL_COMMANDS[@]}"; do
				echo "\t- $cmd"
			done
		fi

		if ! array_is_empty "${FAILED_COMMANDS[@]}" ; then
			echo "💥 The following commands have failed: 💥"
			for cmd in "${FAILED_COMMANDS[@]}"; do
				echo "\t- $cmd"
			done
			ret=1
		fi
	fi

	echo ""
	echo "💡 Note that some of these changes require a logout/restart 💻 to take effect 🚀"

	exit $ret
}
