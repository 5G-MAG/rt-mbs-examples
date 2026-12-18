#!/usr/bin/env bash
# Runs every test, one after the other, and prints a summary.
cd "$(dirname "$0")" || exit 1
summary=() code=0
run() {
  if "tests/$1.sh" ${2:+"$2"}; then summary+=("PASS  $*"); else summary+=("FAIL  $*"); code=1; fi
}
run broadcast
run multicast
run multicast-harq 4_1
run multicast-harq 4_2
run multicast-ptp
run multicast-late-join
run multicast-inactive
run multicast-release session
run multicast-release deregistration
printf '\n== Summary\n'; printf '%s\n' "${summary[@]}"
exit $code
