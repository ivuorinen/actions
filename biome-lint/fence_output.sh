#!/bin/sh
# Run a command with its output fenced off from the runner's workflow commands. The runner reads a
# log line as a command when it starts with :: after any leading white space and names a command,
# and otherwise reads ##[...] anywhere in it; a carriage return ends a line as a newline does. So
# a tool that prints the names of the files it reads prints a command when a committed file name
# holds one.
# Between ::stop-commands::<token> and ::<token>:: the runner reads no command in either form, so
# the command's stdout and stderr both go to stdout, in order, between those two lines. The token
# is random and never leaves this script, so the output cannot close the fence early. The closing
# line starts with a newline of its own, so output whose last line has no line ending cannot run
# into it and hold the fence open. Exits with the command's exit status.
#
# Only for a tool that the repository's code cannot print through: code from the repository that
# can write to the log can print a command itself. security-scan and biome-lint each ship this
# file unchanged, as their specs check, and run it with sh.
set -eu

# 16 random bytes as 32 hex digits; anything else would fence with a guessable token.
token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
case "$token" in
*[!0-9a-f]*) token= ;;
esac
if [ "${#token}" -ne 32 ]; then
  echo "::error::could not read a random token to fence the output with" >&2
  exit 1
fi

printf '::stop-commands::%s\n' "$token"
status=0
"$@" 2>&1 || status=$?
printf '\n::%s::\n' "$token"
exit "$status"
