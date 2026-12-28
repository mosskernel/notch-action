#!/usr/bin/env bash
# Publishes the draft GitHub releases, and merges the production branch back.
#
# GH_TOKEN, PRODUCTION_BRANCH, DEVELOPMENT_BRANCH and PROJECTS are the inputs of
# publish/action.yml. It also reads what GitHub sets: GITHUB_SERVER_URL,
# GITHUB_REPOSITORY and RUNNER_TEMP.
set -euo pipefail

source "$(dirname "$0")/common.sh"
source "$(dirname "$0")/publishing.sh"

main() {
    local released
    # Slurped, so that a second document doesn't pass as part of the first.
    released=$(jq -ces '
        select(length == 1) | .[0]
        | select(type == "array" and all(.[];
            type == "object" and all(.version, .tag; type == "string")))' \
        <<< "$PROJECTS" 2> /dev/null) || fail "projects is not the output of the release action"
    [[ $released != '[]' ]] || exit 0

    open_repository "origin/$PRODUCTION_BRANCH"
    publish_releases "$released"
    merge_back "$released"
}

main "$@"
