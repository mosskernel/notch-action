#!/usr/bin/env bash
# Rebuilds the release branch with the new Versions, and opens or updates its pull request.
#
# GH_TOKEN, PRODUCTION_BRANCH, DEVELOPMENT_BRANCH and RELEASE_BRANCH are the inputs of
# release-pr/action.yml. It also reads what GitHub sets: GITHUB_SERVER_URL,
# GITHUB_REPOSITORY, GITHUB_OUTPUT and RUNNER_TEMP.
set -euo pipefail

source "$(dirname "$0")/common.sh"
source "$(dirname "$0")/release-commit.sh"
source "$(dirname "$0")/changelog.sh"
source "$(dirname "$0")/pull-request-body.sh"

# Stub.
fail "release-pr is not built yet"
