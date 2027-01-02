#!/usr/bin/env zsh

# Run one leaf command, never another try or a whole domain script.
local can_fail=false
if [[ "$1" == -x ]]; then
	can_fail=true
	shift
fi

local command_display="$*" start_seconds cmd_result duration
printf 'Running %s ... ' "$command_display"
start_seconds=$(date +%s)
"$@" > "$TEMP_FILE" 2>&1
cmd_result=$?
duration="$(( $(date +%s) - start_seconds ))s"

if (( cmd_result == 0 )); then
	echo "✅ ($duration)"
	if (( VERBOSE_LEVEL >= 2 )); then
		cat "$TEMP_FILE"
	fi
	return 0
fi

echo "❌ (exit $cmd_result, $duration)"
if [[ "$can_fail" == false ]] || (( VERBOSE_LEVEL >= 1 )); then
	cat "$TEMP_FILE" >&2
fi

if [[ "$can_fail" == true ]]; then
	CAN_FAIL_COMMANDS+=("$command_display")
	return 0
fi

FAILED_COMMANDS+=("$command_display")
list_failed_commands
