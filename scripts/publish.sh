#!/usr/bin/env bash
# Publishes the draft GitHub releases, and merges the production branch back.
#
# GH_TOKEN, PRODUCTION_BRANCH, DEVELOPMENT_BRANCH and PROJECTS are the inputs of
# publish/action.yml. It also reads what GitHub sets: GITHUB_SERVER_URL,
# GITHUB_REPOSITORY and RUNNER_TEMP.
set -euo pipefail

source "$(dirname "$0")/common.sh"
source "$(dirname "$0")/publishing.sh"

# Stub.
fail "publish is not built yet"
