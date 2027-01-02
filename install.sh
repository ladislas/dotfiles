#!/usr/bin/env zsh

mkdir -p "$HOME/dev/ladislas" || exit 1
git clone https://github.com/ladislas/dotfiles "$HOME/dev/ladislas/dotfiles" || exit $?
echo 'Clone complete. In your shell, run: cd ~/dev/ladislas/dotfiles'
