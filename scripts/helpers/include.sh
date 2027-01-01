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

function link_zsh_config {
	try safe_link "$DOTFILES_DIR/symlink/.zshenv" "$HOME/.zshenv"
	try safe_link "$DOTFILES_DIR/zsh" "${XDG_CONFIG_HOME:-$HOME/.config}/zsh"
}

function safe_link {
	local source_path="$1" target_path="$2" parent="${2:h}"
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
	if [[ -L "$target_path" && "$(readlink -n "$target_path" && print .)" == "$source_path." ]]; then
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
		ln -s "$source_path" "$slot/new" || return 1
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
		[[ ! -L "$slot/new" ]] || rm -f "$slot/new"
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
