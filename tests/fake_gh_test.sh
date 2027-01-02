#!/usr/bin/env bash
# Tests the test support: the fake tests/fakes/gh, and the helpers of support.sh that
# play the part of GitHub, of notch and of someone else who pushes.
set -euo pipefail

source "$(dirname "$0")/support.sh"

core='{"name":"core","folder":"libs/core","previous_version":"1.2.0","version":"1.3.0","bump":"minor","tag":"core@1.3.0"}'
api='{"name":"api","folder":"services/my api","previous_version":"1.4.0","version":"1.5.0","bump":"minor","tag":"api@1.5.0"}'
root='{"name":"example","folder":".","previous_version":"0.1.0","version":"0.2.0","bump":"minor","tag":"v0.2.0"}'

# A repository with a release branch, and texts to give to gh.
set_up_github() {
    export GH_REPO=$GITHUB_REPOSITORY
    create_repository
    push_release "[$root]"
    git -C work tag -a v0.2.0 -m v0.2.0
    git -C work push --quiet origin v0.2.0
    printf 'the é text\n\n' > text
}

create_pull_request() {
    gh pr create --head release/next --base master --title "${1:-title}" --body-file text
}

list_pull_requests() {
    gh pr list --head release/next --base master --state open --limit 1000 --json number,isCrossRepository
}

# edit_pull_request <number> <title>
edit_pull_request() {
    gh api --method PATCH "repos/{owner}/{repo}/pulls/$1" -f "title=$2" -F body=@text
}

# create_draft <tag> [--prerelease]
create_draft() {
    gh release create "$1" --draft --verify-tag --title "$1" --notes-file text ${2:+"$2"} > /dev/null
}

list_releases() {
    gh release list --limit 1000 --json tagName,isDraft,isPrerelease,isLatest |
        jq -r '.[] | [.tagName, (if .isDraft then "draft" else "published" end),
            (select(.isPrerelease) | "prerelease"), (select(.isLatest) | "latest")] | join(" ")'
}

# assert_refused <reason> <command>...
assert_refused() {
    local reason=$1
    shift
    ! "$@" > /dev/null 2> refusal || fail "it accepted: $*"
    grep -qF -- "$reason" refusal || fail "no '$reason' in: $(cat refusal)"
}

# --- Pull requests -----------------------------------------------------------

test_a_pull_request_is_created_and_listed() {
    set_up_github
    assert_equal '[]' "$(list_pull_requests)"

    assert_equal "$GITHUB_SERVER_URL/octo/example/pull/1" "$(create_pull_request)"

    assert_equal '[{"number":1,"isCrossRepository":false}]' "$(list_pull_requests)"
    assert_equal '["title","the é text\n\n"]' "$(jq -c '.[0] | [.title, .body]' "$FAKE_GITHUB/pull-requests.json")"
    assert_equal '[]' "$(gh pr list --head other --base master --state open --limit 1000 --json number,isCrossRepository)"
    assert_equal '[]' "$(gh pr list --head release/next --base develop --state open --limit 1000 --json number,isCrossRepository)"
}

test_a_second_pull_request_for_a_branch_is_refused() {
    set_up_github
    create_pull_request > /dev/null

    assert_refused 'already exists' create_pull_request
}

test_a_pull_request_of_a_missing_branch_is_refused() {
    set_up_github

    assert_refused 'no branch missing' gh pr create --head missing --base master --title t --body-file text
}

test_a_pull_request_is_edited() {
    set_up_github
    create_pull_request > /dev/null
    echo 'new text' > text

    edit_pull_request 1 'new title' > /dev/null

    assert_equal '["new title","new text\n","open"]' "$(jq -c '.[0] | [.title, .body, .state]' "$FAKE_GITHUB/pull-requests.json")"
    assert_refused 'no pull request 2' edit_pull_request 2 t
}

test_a_closed_pull_request_is_no_longer_listed() {
    set_up_github
    create_pull_request > /dev/null

    gh pr close 1 --comment 'out of date'

    assert_equal '[]' "$(list_pull_requests)"
    assert_equal '["closed",["out of date"]]' "$(jq -c '.[0] | [.state, .comments]' "$FAKE_GITHUB/pull-requests.json")"
    assert_equal "$GITHUB_SERVER_URL/octo/example/pull/2" "$(create_pull_request)"
}

test_a_body_may_have_65536_characters() {
    set_up_github
    printf 'é%.0s' {1..65536} > text
    create_pull_request > /dev/null

    printf 'x' >> text

    assert_refused 'body is too long' edit_pull_request 1 t
}

# --- Releases ----------------------------------------------------------------

test_a_draft_is_created() {
    set_up_github

    create_draft v0.2.0
    create_draft v0.1.0 --prerelease

    assert_equal $'v0.1.0 draft prerelease\nv0.2.0 draft' "$(list_releases)"
    assert_equal '["v0.2.0","the é text\n\n"]' "$(jq -c '.[1] | [.name, .notes]' "$FAKE_GITHUB/releases.json")"
}

test_a_release_needs_its_tag_in_the_remote() {
    set_up_github
    git -C work tag v9.0.0

    assert_refused "tag v9.0.0 doesn't exist" create_draft v9.0.0
    assert_equal '' "$(list_releases)"
}

test_a_published_release_becomes_the_latest_unless_told_otherwise() {
    set_up_github
    create_draft v0.1.0
    create_draft v0.2.0

    gh release edit v0.1.0 --draft=false > /dev/null
    assert_equal $'v0.2.0 draft\nv0.1.0 published latest' "$(list_releases)"

    gh release edit v0.2.0 --draft=false --latest=false > /dev/null
    assert_equal $'v0.2.0 published\nv0.1.0 published latest' "$(list_releases)"

    gh release edit v0.2.0 --draft=false --latest > /dev/null
    assert_equal $'v0.2.0 published latest\nv0.1.0 published' "$(list_releases)"

    gh release edit v0.2.0 --draft=true > /dev/null
    assert_equal $'v0.2.0 draft\nv0.1.0 published' "$(list_releases)"
}

test_a_draft_or_prerelease_cannot_be_the_latest() {
    set_up_github
    create_draft v0.1.0
    create_draft v0.2.0 --prerelease

    assert_refused 'latest release cannot be' gh release edit v0.1.0 --draft=true --latest
    assert_refused 'latest release cannot be' gh release edit v0.2.0 --draft=false --latest
    assert_equal $'v0.2.0 draft prerelease\nv0.1.0 draft' "$(list_releases)"

    gh release edit v0.2.0 --draft=false > /dev/null
    assert_equal $'v0.2.0 published prerelease\nv0.1.0 draft' "$(list_releases)"
}

test_a_missing_release_cannot_be_edited() {
    set_up_github

    assert_refused 'release not found' gh release edit v0.1.0 --draft=false --latest
}

# --- Failing -----------------------------------------------------------------

test_other_commands_are_refused() {
    set_up_github

    assert_refused 'unknown command: gh' gh
    assert_refused 'unknown command: gh release view v0.1.0' gh release view v0.1.0
    assert_refused 'unknown command' gh release list
    assert_refused 'unknown command' gh release create v0.1.0 --title v0.1.0 --notes-file text
    assert_refused 'unknown command' gh release create v0.1.0 --draft --verify-tag --title t --notes-file text --latest
    assert_refused 'unknown command' gh release edit v0.1.0 --draft=false --prerelease
    assert_refused 'unknown command' gh pr list --head release/next --json number
    assert_refused 'unknown command' gh pr create --head release/next --base master --title t --body b
    assert_refused 'unknown command' gh pr edit 1 --title t --body-file text
    assert_refused 'unknown command' gh api --method PATCH 'repos/{owner}/{repo}/pulls/1' -f title=t
    assert_refused 'unknown command' gh api --method PATCH 'repos/{owner}/{repo}/issues/1' -f title=t -F body=@text
    assert_refused 'unknown command' gh pr close 1
}

test_gh_needs_the_token_and_the_repository() {
    set_up_github

    GH_TOKEN='' assert_refused 'set the GH_TOKEN' list_releases
    GH_REPO='' assert_refused 'GH_REPO is not the repository' list_releases
}

test_a_chosen_command_fails_once() {
    set_up_github
    create_draft v0.1.0
    create_draft v0.2.0
    fail_gh 'release edit v0.2* --draft=false'
    fail_gh 'pr create'

    gh release edit v0.1.0 --draft=false > /dev/null
    assert_refused 'as the test asked' gh release edit v0.2.0 --draft=false --latest
    assert_equal $'v0.2.0 draft\nv0.1.0 published latest' "$(list_releases)"
    assert_refused 'as the test asked' create_pull_request

    gh release edit v0.2.0 --draft=false --latest > /dev/null
    create_pull_request > /dev/null
    assert_equal $'v0.2.0 published latest\nv0.1.0 published' "$(list_releases)"
}

test_a_chosen_command_fails_after_it_is_done() {
    set_up_github
    create_draft v0.1.0
    fail_gh_late 'release edit'

    assert_refused 'as the test asked' gh release edit v0.1.0 --draft=false --latest
    assert_equal 'v0.1.0 published latest' "$(list_releases)"

    gh release edit v0.1.0 --draft=true > /dev/null
    assert_equal 'v0.1.0 draft' "$(list_releases)"
}

# --- Releases in the repository ----------------------------------------------

test_a_release_branch_holds_the_versions_sections_and_message() {
    create_workspace
    commit_file libs/core/code.txt 'feat: stream'

    push_release "[$core,$api]"

    cd work
    assert_equal "$(git rev-parse origin/develop)" "$(git rev-parse origin/release/next^)"
    assert_equal $'libs/core/CHANGELOG.md\nlibs/core/notch.toml\nservices/my api/CHANGELOG.md\nservices/my api/notch.toml' \
        "$(git diff --name-only origin/develop origin/release/next)"
    assert_equal 'version = "1.5.0"' "$(git show 'origin/release/next:services/my api/notch.toml' | grep '^version')"
    assert_equal 'core = "1.3.0"' "$(git show 'origin/release/next:services/my api/notch.toml' | grep '^core')"
    assert_equal $'# Changelog\n\n## 1.3.0 (2026-01-02)\n\n### Features\n\n- change core' \
        "$(git show origin/release/next:libs/core/CHANGELOG.md)"
    assert_equal "[$core,$api]" "$(git log -1 --format='%(trailers:key=Notch-Release,valueonly)' origin/release/next)"
    assert_equal develop "$(git branch --show-current)"
}

test_earlier_changelog_sections_are_kept() {
    create_repository

    push_release "[$root]"

    assert_equal $'## 0.2.0 (2026-01-02)\n## 0.1.0 (2026-01-01)' \
        "$(git -C work show origin/release/next:CHANGELOG.md | grep '^## ')"
}

test_a_merge_commit_has_the_release_branch_as_second_parent() {
    set_up_github
    create_pull_request > /dev/null

    merge_release merge

    cd work
    assert_equal "$(git rev-parse origin/master)" "$(jq -r .pull_request.merge_commit_sha "$GITHUB_EVENT_PATH")"
    assert_equal "$(git rev-parse origin/release/next)" "$(git rev-parse origin/master^2)"
    assert_equal '["closed",true,"release/next","master","octo/example"]' "$(jq -c '[.action, .pull_request.merged,
        .pull_request.head.ref, .pull_request.base.ref, .pull_request.head.repo.full_name]' "$GITHUB_EVENT_PATH")"
    assert_equal "$(git rev-parse origin/release/next)" "$(jq -r .pull_request.head.sha "$GITHUB_EVENT_PATH")"
    assert_equal merged "$(jq -r '.[0].state' "$FAKE_GITHUB/pull-requests.json")"
}

test_squash_and_rebase_make_other_commits_with_one_parent() {
    local method
    create_repository
    for method in squash rebase; do
        commit_file code.txt "feat: $method"
        push_release "[$root]"

        merge_release "$method"

        assert_equal "$(git -C work rev-parse origin/master)" "$(jq -r .pull_request.merge_commit_sha "$GITHUB_EVENT_PATH")"
        assert_equal 2 "$(git -C work rev-list --parents -n 1 origin/master | wc -w | tr -d ' ')"
        [[ $(git -C work rev-parse origin/master) != "$(git -C work rev-parse origin/release/next)" ]] ||
            fail "$method kept the commit"
        git -C work push --quiet --force origin v0.1.0^{}:refs/heads/master
    done
}

test_the_event_can_be_changed() {
    create_repository
    push_release "[$root]"
    merge_release merge

    # shellcheck disable=SC2016  # jq expands it
    write_event '.pull_request.head.repo = null | .action = $action' --arg action opened

    assert_equal '["opened",null,true]' \
        "$(jq -c '[.action, .pull_request.head.repo, .pull_request.merged]' "$GITHUB_EVENT_PATH")"
}

test_the_helpers_use_other_branch_names() {
    export PRODUCTION_BRANCH=main DEVELOPMENT_BRANCH=dev RELEASE_BRANCH=next
    create_repository
    commit_file code.txt 'feat: one'
    push_release "[$root]"
    merge_release merge

    assert_equal $'dev\nmain\nnext' "$(git -C "$remote" for-each-ref --format='%(refname:short)' refs/heads)"
    assert_equal '["next","main"]' "$(jq -c '.pull_request | [.head.ref, .base.ref]' "$GITHUB_EVENT_PATH")"
}

# --- Racing and notch --------------------------------------------------------

test_someone_else_wins_the_first_pushes() {
    create_repository
    race_pushes 2
    cd work
    git commit --quiet --allow-empty -m 'feat: mine'
    git push --quiet origin HEAD:other 2> /dev/null

    local try
    for try in 1 2; do
        ! git push --quiet origin HEAD:develop 2> /dev/null || fail "push $try succeeded"
        git pull --quiet --rebase origin develop
    done
    git push --quiet origin HEAD:develop

    assert_equal $'raced-1\nraced-2' "$(git ls-tree --name-only origin/develop | grep raced)"
    assert_equal $'feat: mine\ndocs: win the race\ndocs: win the race' "$(git log -3 --format=%s origin/develop)"
}

test_a_forbidden_notch_fails_and_leaves_a_mark() {
    forbid_notch

    assert_refused 'notch must not run here' notch version

    assert_equal 'notch version' "$(cat notch-was-run)"
    rm notch-was-run
}

# assert_main_notch <exit code of notch> <expected exit code>
assert_main_notch() {
    local code=0
    mkdir -p old
    # shellcheck disable=SC2016  # the old notch expands it
    printf '#!/bin/sh\n[ "$1" = --version ] && echo "notch 0.4.0" && exit\nexit %s\n' "$1" > old/notch
    chmod +x old/notch
    PATH="$PWD/old:$PATH" bash -c 'source "$1/tests/support.sh"; require_main_notch' test "$repo" 2> refusal || code=$?
    assert_equal "$2" "$code"
}

test_a_notch_without_main_ends_the_test_script() {
    assert_main_notch 0 0
    assert_main_notch 3 1
    grep -qF 'not notch 0.4.0' refusal || fail "it said: $(cat refusal)"
    grep -qF 'bash scripts/install-notch.sh' refusal || fail "it said: $(cat refusal)"
}

run_tests
