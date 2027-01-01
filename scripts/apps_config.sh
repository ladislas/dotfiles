#!/usr/bin/env zsh

# Keep the setup prompt and recovery directory visible, even on interruption.
if ! /usr/bin/python3 -B "$DOTFILES_DIR/scripts/desktop_state.py" apply "$DOTFILES_DIR"; then
	FAILED_COMMANDS+=("desktop apply")
	list_failed_commands
fi
