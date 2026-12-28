#!/usr/bin/env bash
# Tests scripts/common.sh.
set -euo pipefail

source "$(dirname "$0")/support.sh"

# Runs the shell code on stdin after sourcing common.sh, as an entry script would,
# and keeps the exit code, stdout and stderr like run_action.
run_common() {
    exit_code=0
    {
        printf 'set -euo pipefail\nsource %q\n' "$repo/scripts/common.sh"
        cat
    } > "$test_dir/code.sh"
    bash "$test_dir/code.sh" > "$test_dir/stdout" 2> "$test_dir/stderr" < /dev/null || exit_code=$?
}

# --- Errors and outputs ------------------------------------------------------

test_fail_prints_an_annotation_and_exits_1() {
    run_common << 'CODE'
fail "no such thing"
echo "still here"
CODE

    assert_failed 'no such thing'
    assert_equal '' "$(cat stdout)"
}

test_an_error_of_several_lines_is_escaped() {
    run_common << 'CODE'
fail "100%"$'\r\n'"done"
CODE

    assert_equal 1 "$exit_code"
    assert_equal '::error::100%25%0D%0Adone' "$(cat stderr)"
}

test_report_error_goes_on() {
    run_common << 'CODE'
report_error "one"
report_error "two"
echo "still here"
CODE

    assert_equal 0 "$exit_code"
    assert_equal $'::error::one\n::error::two' "$(cat stderr)"
    assert_equal 'still here' "$(cat stdout)"
}

test_outputs_are_added_to_the_output_file() {
    : > "$GITHUB_OUTPUT"

    run_common << 'CODE'
set_output changed true
set_output pull-request ""
set_output projects "[{\"a\":\"b=c\"}]"
CODE

    assert_succeeded
    assert_equal true "$(output changed)"
    assert_equal '' "$(output pull-request)"
    assert_equal '[{"a":"b=c"}]' "$(output projects)"
}

# --- The clone ---------------------------------------------------------------

test_a_repository_is_a_full_clone_with_all_tags_at_the_ref() {
    create_repository
    commit_file one.txt 'feat: one'
    commit_file two.txt 'feat: two'
    git -C work tag side "$(git -C work commit-tree 'HEAD^{tree}' -m 'chore: aside')"
    git -C work push --quiet origin side

    run_common << 'CODE'
open_repository origin/develop
git rev-parse HEAD
git rev-list --count HEAD
git tag
git status --short
git symbolic-ref --quiet HEAD || echo detached
CODE

    assert_succeeded
    assert_equal "$(git -C work rev-parse HEAD)"$'\n3\nside\nv0.1.0\ndetached' "$(grep -v '^::add-mask::' stdout)"
}

test_a_repository_opens_at_a_commit() {
    create_repository
    local commit
    commit=$(git -C work rev-parse HEAD)
    commit_file one.txt 'feat: one'

    run_common <<< "open_repository $commit; git rev-parse HEAD"

    assert_succeeded
    assert_equal "$commit" "$(tail -n 1 stdout)"
}

test_the_clone_is_under_runner_temp_and_removed_on_exit() {
    create_repository

    run_common << 'CODE'
open_repository origin/develop
pwd -P
ls -d "$temp_dir" > "$RUNNER_TEMP/seen"
fail stop
CODE

    assert_failed stop
    [[ $(tail -n 1 stdout) == "$(cd "$RUNNER_TEMP" && pwd -P)"/* ]] || fail "the clone is in $(tail -n 1 stdout)"
    [[ $(cat "$RUNNER_TEMP/seen") == "$RUNNER_TEMP"/* ]] || fail "temp_dir is $(cat "$RUNNER_TEMP/seen")"
    assert_equal seen "$(ls -A "$RUNNER_TEMP")"
}

test_the_bot_makes_the_commits_and_tags() {
    create_repository

    run_common << 'CODE'
open_repository origin/develop
git commit --quiet --allow-empty -m "chore: test"
git tag -a new -m new
git log -1 --format="%an <%ae>, %cn <%ce>"
git for-each-ref --format="%(taggername)" refs/tags/new
CODE

    assert_succeeded
    local bot='github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>'
    assert_equal "$bot, $bot"$'\ngithub-actions[bot]' "$(tail -n 2 stdout)"
}

test_git_gets_the_token_for_this_server_only_and_never_on_disk() {
    create_repository
    local encoded url
    encoded=$(printf 'x-access-token:%s' "$GH_TOKEN" | base64)
    export ENCODED=$encoded
    url=$GITHUB_SERVER_URL
    # Git reads the settings for https://github.example, but fetches from the test's folder.
    git config --global "url.$url/.insteadOf" https://github.example/
    export GITHUB_SERVER_URL=https://github.example

    run_common << 'CODE'
open_repository origin/develop
git config --get-urlmatch http.extraheader https://github.example/octo/example
git config --get-urlmatch http.extraheader https://elsewhere.example/octo/example || echo none
! grep -rlF -e "$GH_TOKEN" -e "$ENCODED" "$RUNNER_TEMP"
CODE

    assert_succeeded
    assert_equal "::add-mask::$encoded"$'\n'"AUTHORIZATION: basic $encoded"$'\nnone' "$(cat stdout)"
}

test_a_long_token_is_masked_on_one_line() {
    create_repository
    GH_TOKEN=$(printf 'x%.0s' {1..300})
    local encoded
    encoded=$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')

    run_common << 'CODE'
open_repository origin/develop
CODE

    assert_succeeded
    assert_equal "::add-mask::$encoded" "$(cat stdout)"
}

test_git_settings_of_the_environment_are_kept() {
    create_repository
    export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=test.kept GIT_CONFIG_VALUE_0=yes

    run_common << 'CODE'
open_repository origin/develop
git config test.kept
CODE

    assert_succeeded
    assert_equal yes "$(tail -n 1 stdout)"
}

test_gh_works_on_this_repository() {
    create_repository

    run_common << 'CODE'
open_repository origin/develop
list_releases
CODE

    assert_succeeded
    assert_equal '[]' "$(tail -n 1 stdout)"
}

test_a_missing_repository_is_an_error() {
    run_common << 'CODE'
open_repository origin/develop
echo "still here"
CODE

    assert_failed "cannot clone $GITHUB_SERVER_URL/octo/example"
}

test_a_missing_ref_is_an_error() {
    create_repository

    run_common << 'CODE'
open_repository origin/missing
echo "still here"
CODE

    assert_failed 'cannot check out origin/missing'
}

# --- Projects and releases ---------------------------------------------------

test_a_workspace_file_makes_a_workspace() {
    create_workspace

    run_common << 'CODE'
cd work
is_workspace
CODE
    assert_equal 0 "$exit_code"

    run_common << 'CODE'
cd work/libs/core
is_workspace
CODE
    assert_equal 1 "$exit_code"
}

test_releases_are_listed() {
    create_repository
    echo notes > notes
    GH_REPO=$GITHUB_REPOSITORY gh release create v0.1.0 --draft --verify-tag --title v0.1.0 --notes-file notes > /dev/null

    run_common << 'CODE'
export GH_REPO=$GITHUB_REPOSITORY
list_releases
CODE

    assert_succeeded
    assert_equal '[{"tagName":"v0.1.0","isDraft":true,"isPrerelease":false,"isLatest":false}]' "$(cat stdout)"
}

test_only_a_prerelease_part_makes_a_prerelease() {
    local version
    for version in 1.0.0-rc.1 1.0.0-0 1.0.0-rc.1+build.5; do
        run_common <<< "is_prerelease $version"
        assert_equal "$version 0" "$version $exit_code"
    done

    for version in 1.0.0 1.0.0+build 1.0.0+build-5; do
        run_common <<< "is_prerelease $version"
        assert_equal "$version 1" "$version $exit_code"
    done
}

run_tests
