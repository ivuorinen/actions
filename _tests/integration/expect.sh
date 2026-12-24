# shellcheck shell=sh
# Sourced by the Verify the results step of each workflow in _tests/integration/workflows/, which
# runs under sh, so this is POSIX sh.
#
#   expect NAME GOT WANTED   prints an ::error:: naming the value when GOT is not WANTED
#   expectations_met         exits 0 when every expect matched, 1 otherwise
#
# Each expect runs whatever the ones before it found, so a run reports every mismatch at once.

expect_failed=0

# The value as a workflow command's data, encoded as the Actions toolkit's escapeData does: % as
# %25, CR as %0D and LF as %0A. A value of several lines, such as a file's contents, then stays in
# its annotation, and no line of it can be read as a command of its own.
command_data() {
  printf '%s\n' "$1" | awk '{ gsub(/%/, "%25"); gsub(/\r/, "%0D"); printf "%s%s", (NR > 1 ? "%0A" : ""), $0 }'
}

expect() {
  if [ "$2" != "$3" ]; then
    printf '::error::%s: got "%s", expected "%s"\n' "$1" "$(command_data "$2")" "$(command_data "$3")"
    expect_failed=1
  fi
}

expectations_met() {
  exit "$expect_failed"
}
