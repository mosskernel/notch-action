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

# run_notch <document file> <stderr file>: versions the Projects of the repository in the
# current folder, and keeps what notch prints in these files. Returns notch's exit code.
run_notch() {
    local code=0
    if is_workspace; then
        notch version --all --json > "$1" 2> "$2" || code=$?
    else
        notch version --json > "$1" 2> "$2" || code=$?
    fi
    cat "$2" >&2

    return "$code"
}

# Prints the number of the open release pull request, or nothing. A fork can have a branch
# with the same name, but its pull request isn't ours.
find_pull_request() {
    local pull_requests
    pull_requests=$(gh pr list --head "$RELEASE_BRANCH" --base "$PRODUCTION_BRANCH" --state open --limit 1000 \
        --json number,isCrossRepository) || fail "cannot list the pull requests from $RELEASE_BRANCH"

    jq -r 'map(select(.isCrossRepository | not).number) | first // empty' <<< "$pull_requests"
}

# Closes the release pull request, which is out of date when there is nothing to release.
close_pull_request() {
    local number
    number=$(find_pull_request)
    if [[ -n $number ]]; then
        gh pr close "$number" --comment "Closed, because \`$DEVELOPMENT_BRANCH\` has nothing to release any more." ||
            fail "cannot close pull request $number"
    fi

    set_output changed false
    set_output pull-request ''
    set_output projects '[]'
}

# update_pull_request <document file> <notch's stderr file>: commits the new Versions, and
# points the release branch and its pull request at them.
update_pull_request() {
    local released title number url
    released=$(released_projects "$1")
    release_commit_message "$released" > "$temp_dir/message"
    pull_request_body "$1" "$2" > "$temp_dir/body"
    IFS= read -r title < "$temp_dir/message"

    git add --all
    git commit --quiet -F "$temp_dir/message"
    git push --quiet --force origin "HEAD:refs/heads/$RELEASE_BRANCH" || fail "cannot push $RELEASE_BRANCH"

    number=$(find_pull_request)
    if [[ -n $number ]]; then
        # Not `gh pr edit`, which also reads who must review, and needs `read:org` for that with a
        # classic token.
        gh api --method PATCH "repos/{owner}/{repo}/pulls/$number" \
            -f "title=$title" -F "body=@$temp_dir/body" > /dev/null ||
            fail "cannot update pull request $number"
    else
        url=$(gh pr create --head "$RELEASE_BRANCH" --base "$PRODUCTION_BRANCH" --title "$title" \
            --body-file "$temp_dir/body") || fail "cannot open a pull request from $RELEASE_BRANCH"
        number=${url##*/}
        echo "$url"
    fi

    set_output changed true
    set_output pull-request "$number"
    set_output projects "$released"
}

main() {
    local code=0 version
    open_repository "origin/$DEVELOPMENT_BRANCH"
    [[ -f notch.toml || -f notch-workspace.toml ]] ||
        fail "no notch.toml or notch-workspace.toml in the repository root"

    local document=$temp_dir/document.json notices=$temp_dir/notch-stderr
    run_notch "$document" "$notices" || code=$?
    case $code in
        0) update_pull_request "$document" "$notices" ;;
        4) close_pull_request ;;
        2)
            version=$(notch --version)
            fail "notch ${version#notch } is too old: it has no 'notch version --all --json'"
            ;;
        *) fail "notch version failed with exit code $code: $(cat "$notices")" ;;
    esac
}

main
