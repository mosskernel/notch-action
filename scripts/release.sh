#!/usr/bin/env bash
# Tags the Versions of a merged release pull request, and creates their GitHub releases.
#
# GH_TOKEN, PRODUCTION_BRANCH, DEVELOPMENT_BRANCH, RELEASE_BRANCH and DRAFT are the inputs of
# release/action.yml. It also reads what GitHub sets: GITHUB_SERVER_URL,
# GITHUB_REPOSITORY, GITHUB_EVENT_PATH, GITHUB_OUTPUT and RUNNER_TEMP.
set -euo pipefail

source "$(dirname "$0")/common.sh"
source "$(dirname "$0")/release-commit.sh"
source "$(dirname "$0")/changelog.sh"
source "$(dirname "$0")/publishing.sh"

# Stub.
fail "release is not built yet"
