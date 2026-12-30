#!/usr/bin/env bash
# Checks that the notch on the PATH is the one that the install action put there, and
# that it has the given Version. The CI job `install` runs this on every system. It is
# no test for `notch run test`, because it needs a notch installed by the action.
#
# check-install.sh <version>
#
# RUNNER_TEMP is the folder in which the action made the folder `notch`.
set -euo pipefail

fail() {
    echo "check-install: $1" >&2
    exit 1
}

[[ $# -eq 1 && -n $1 ]] || fail "usage: check-install.sh <version>"
[[ -n ${RUNNER_TEMP:-} ]] || fail "RUNNER_TEMP is not set"

version=$1
installed=$RUNNER_TEMP/notch/notch

found=$(command -v notch) || fail "no notch on the PATH"
# Windows writes the same path in two ways, so this compares the files.
[[ $found -ef $installed ]] || fail "the notch on the PATH is $found, not $installed"

output=$(notch --version) || fail "notch --version failed"
output=${output//$'\r'/}
[[ $output == "notch $version" ]] || fail "notch --version printed '$output', not 'notch $version'"

echo "$output in $found"
