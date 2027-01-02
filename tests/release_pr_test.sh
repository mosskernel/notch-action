#!/usr/bin/env bash
# Tests scripts/release-pr.sh with the notch on the PATH, which must know
# `notch version --json` and `main`.
set -euo pipefail

source "$(dirname "$0")/support.sh"

require_main_notch

# --- Helpers -----------------------------------------------------------------

remote_commit() {
    git -C "$remote" rev-parse "refs/heads/$1"
}

# Prints the files that the release commit changes, one per line.
released_files() {
    git -C "$remote" -c core.quotePath=false diff --name-only "$DEVELOPMENT_BRANCH" "$RELEASE_BRANCH"
}

# pull_request <number> <jq filter>: prints that part of the pull request.
pull_request() {
    jq -r --argjson number "$1" "map(select(.number == \$number)) | first | $2" "$FAKE_GITHUB/pull-requests.json"
}

# Checks that the release branch is the development branch plus one commit by GitHub's bot,
# and that the only pull request has the outputs' number, this title and the right body.
# assert_released <title>
assert_released() {
    local title=$1 number
    assert_succeeded
    assert_equal true "$(output changed)"

    assert_equal "$(remote_commit "$DEVELOPMENT_BRANCH")" "$(remote_commit "$RELEASE_BRANCH^")"
    assert_equal "$title" "$(git -C "$remote" log -1 --format=%s "$RELEASE_BRANCH")"
    assert_equal 'github-actions[bot] github-actions[bot]' \
        "$(git -C "$remote" log -1 --format='%an %cn' "$RELEASE_BRANCH")"

    number=$(output pull-request)
    assert_equal 1 "$(jq length "$FAKE_GITHUB/pull-requests.json")"
    assert_equal "$RELEASE_BRANCH $PRODUCTION_BRANCH open" "$(pull_request "$number" '"\(.head) \(.base) \(.state)"')"
    assert_equal "$title" "$(pull_request "$number" .title)"
    assert_equal "$(expected_body)" "$(pull_request "$number" .body)"
}

# Prints what pull_request_body makes of the development branch.
expected_body() {
    rm -rf "$test_dir/expected"
    git clone --quiet --branch "$DEVELOPMENT_BRANCH" "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" "$test_dir/expected"
    cd "$test_dir/expected"
    if [[ -f notch-workspace.toml ]]; then
        notch version --all --json > "$test_dir/document" 2> "$test_dir/notices"
    else
        notch version --json > "$test_dir/document" 2> "$test_dir/notices"
    fi

    source "$repo/scripts/common.sh"
    source "$repo/scripts/changelog.sh"
    source "$repo/scripts/pull-request-body.sh"
    pull_request_body "$test_dir/document" "$test_dir/notices"
}

# Checks that there is no release branch, pull request or output.
assert_nothing_changed() {
    ! git -C "$remote" rev-parse --verify --quiet "refs/heads/$RELEASE_BRANCH" > /dev/null ||
        fail "it pushed $RELEASE_BRANCH"
    assert_equal '[]' "$(cat "$FAKE_GITHUB/pull-requests.json")"
    assert_equal '' "$(cat "$GITHUB_OUTPUT")"
}

assert_nothing_to_release() {
    assert_succeeded
    assert_equal false "$(output changed)"
    assert_equal '[]' "$(output projects)"
    assert_equal '' "$(output pull-request)"
}

# Moves the development branch back to the production branch, so nothing is left to release.
undo_development() {
    git -C "$remote" update-ref "refs/heads/$DEVELOPMENT_BRANCH" "refs/heads/$PRODUCTION_BRANCH"
}

# Puts a notch on the PATH that doesn't know --json.
old_notch() {
    mkdir -p "$test_dir/old"
    cat > "$test_dir/old/notch" << 'NOTCH'
#!/bin/sh
[ "$*" != --version ] || { echo 'notch 0.1.0'; exit; }
echo "notch: version takes only --all as option" >&2
exit 2
NOTCH
    chmod +x "$test_dir/old/notch"
    export PATH="$test_dir/old:$PATH"
}

# --- One Project -------------------------------------------------------------

test_a_feature_opens_a_pull_request() {
    create_repository
    commit_file a.txt 'feat: add a'

    run_action release-pr.sh

    assert_released 'chore(release): v0.2.0'
    assert_equal $'CHANGELOG.md\nnotch.toml' "$(released_files)"
    assert_equal '[{"name":"example","folder":".","previous_version":"0.1.0","version":"0.2.0","bump":"minor","tag":"v0.2.0","main":false}]' \
        "$(output projects)"
    assert_equal "chore(release): v0.2.0"$'\n\n'"Notch-Release: $(output projects)" \
        "$(git -C "$remote" log -1 --format=%B "$RELEASE_BRANCH")"
}

test_a_marked_root_project_has_main_true() {
    create_repository
    mark_main .
    commit_file a.txt 'feat: add a'

    run_action release-pr.sh

    assert_released 'chore(release): v0.2.0'
    assert_equal '[{"name":"example","folder":".","previous_version":"0.1.0","version":"0.2.0","bump":"minor","tag":"v0.2.0","main":true}]' \
        "$(output projects)"
    assert_equal "chore(release): v0.2.0"$'\n\n'"Notch-Release: $(output projects)" \
        "$(git -C "$remote" log -1 --format=%B "$RELEASE_BRANCH")"
}

test_a_second_push_updates_the_pull_request() {
    create_repository
    commit_file a.txt 'fix: correct a'
    run_action release-pr.sh
    assert_released 'chore(release): v0.1.1'

    commit_file b.txt 'feat: add b'
    run_action release-pr.sh

    assert_released 'chore(release): v0.2.0'
}

test_other_branch_names() {
    export PRODUCTION_BRANCH=main DEVELOPMENT_BRANCH=dev/next RELEASE_BRANCH=releases/coming
    create_repository
    commit_file a.txt 'feat: add a'

    run_action release-pr.sh

    assert_released 'chore(release): v0.2.0'
}

test_the_clone_is_removed() {
    create_repository
    commit_file a.txt 'feat: add a'

    run_action release-pr.sh

    assert_succeeded
    assert_equal '' "$(ls -A "$RUNNER_TEMP")"
}

# --- A Workspace -------------------------------------------------------------

test_only_the_changed_projects_of_a_workspace_are_released() {
    create_workspace
    commit_file docs/a.txt 'feat: add a'
    commit_file libs/core/b.txt 'docs: explain b'
    commit_file 'services/my api/c.txt' 'fix: correct c'

    run_action release-pr.sh

    assert_released 'chore(release): 2 projects'
    assert_equal $'docs/CHANGELOG.md\ndocs/notch.toml\nservices/my api/CHANGELOG.md\nservices/my api/notch.toml' \
        "$(released_files)"
    assert_equal '["services/my api","docs"]' "$(output projects | jq -c 'map(.folder)')"
    assert_equal "chore(release): 2 projects"$'\n\n- api@1.4.1\n- docs@1.1.0\n\n'"Notch-Release: $(output projects)" \
        "$(git -C "$remote" log -1 --format=%B "$RELEASE_BRANCH")"
}

test_one_changed_project_of_a_workspace_is_in_the_title() {
    create_workspace
    commit_file docs/a.txt 'feat: add a'

    run_action release-pr.sh

    assert_released 'chore(release): docs@1.1.0'
}

test_a_project_that_bundles_a_released_one_is_released_too() {
    create_workspace
    commit_file libs/core/a.txt 'feat: add a'

    run_action release-pr.sh

    assert_released 'chore(release): 2 projects'
    assert_equal '[{"name":"core","folder":"libs/core","previous_version":"1.2.0","version":"1.3.0","bump":"minor","tag":"core@1.3.0","main":false},{"name":"api","folder":"services/my api","previous_version":"1.4.0","version":"1.5.0","bump":"minor","tag":"api@1.5.0","main":false}]' \
        "$(output projects)"
}

test_a_marked_project_of_a_workspace_has_main_true() {
    create_workspace
    mark_main libs/core
    commit_file libs/core/a.txt 'feat: add a'

    run_action release-pr.sh

    assert_released 'chore(release): 2 projects'
    assert_equal '[{"name":"core","folder":"libs/core","previous_version":"1.2.0","version":"1.3.0","bump":"minor","tag":"core@1.3.0","main":true},{"name":"api","folder":"services/my api","previous_version":"1.4.0","version":"1.5.0","bump":"minor","tag":"api@1.5.0","main":false}]' \
        "$(output projects)"
    assert_equal "$(output projects)" \
        "$(git -C "$remote" log -1 --format='%(trailers:key=Notch-Release,valueonly)' "$RELEASE_BRANCH")"
}

test_warnings_of_notch_are_in_the_log() {
    create_workspace
    commit_file libs/core/a.txt 'feat!: replace a'

    run_action release-pr.sh

    assert_released 'chore(release): 2 projects'
    grep -q '^notch: warning: docs uses core 1, ' stderr || fail "no warning in: $(cat stderr)"
}

test_the_trailer_keeps_unusual_folders() {
    local folder='libs/a "b" é'
    create_workspace
    mkdir -p "work/$folder"
    printf '[project]\nname = "odd"\nversion = "1.0.0"\ntag = "odd@{version}"\n' > "work/$folder/notch.toml"
    printf "[workspace]\nmembers = ['%s']\n" "$folder" > work/notch-workspace.toml
    git -C work add --all
    git -C work commit --quiet -m 'chore: add odd'
    git -C work tag -a odd@1.0.0 -m odd@1.0.0
    git -C work push --quiet --tags origin "HEAD:$DEVELOPMENT_BRANCH"
    commit_file "$folder/a.txt" 'feat: add a'

    run_action release-pr.sh

    assert_released 'chore(release): odd@1.1.0'
    assert_equal "$folder" "$(output projects | jq -r '.[].folder')"
    assert_equal "$(output projects)" \
        "$(git -C "$remote" log -1 --format='%(trailers:key=Notch-Release,valueonly)' "$RELEASE_BRANCH")"
}

# --- Nothing to release ------------------------------------------------------

test_only_docs_commits_change_nothing() {
    create_repository
    commit_file a.txt 'docs: explain a'

    run_action release-pr.sh

    assert_nothing_to_release
    ! git -C "$remote" rev-parse --verify --quiet "refs/heads/$RELEASE_BRANCH" > /dev/null || fail "it pushed"
    assert_equal '[]' "$(cat "$FAKE_GITHUB/pull-requests.json")"
}

test_only_docs_commits_in_a_workspace_change_nothing() {
    create_workspace
    commit_file docs/a.txt 'docs: explain a'

    run_action release-pr.sh

    assert_nothing_to_release
}

test_an_out_of_date_pull_request_is_closed() {
    create_repository
    commit_file a.txt 'feat: add a'
    run_action release-pr.sh
    assert_succeeded
    undo_development

    run_action release-pr.sh

    assert_nothing_to_release
    assert_equal 'closed 1' "$(pull_request 1 '"\(.state) \(.comments | length)"')"
}

# --- Pull requests of a fork -------------------------------------------------

# A fork's open pull request 1 from a branch with the same name.
fork_pull_request() {
    jq -n --arg head "$RELEASE_BRANCH" --arg base "$PRODUCTION_BRANCH" '[{
        number: 1, $head, $base, title: "mine", body: "", state: "open", isCrossRepository: true, comments: []
    }]' > "$FAKE_GITHUB/pull-requests.json"
}

test_a_pull_request_of_a_fork_is_not_updated() {
    create_repository
    fork_pull_request
    commit_file a.txt 'feat: add a'

    run_action release-pr.sh

    assert_succeeded
    assert_equal 2 "$(output pull-request)"
    assert_equal 'mine open' "$(pull_request 1 '"\(.title) \(.state)"')"
    assert_equal 'chore(release): v0.2.0 open' "$(pull_request 2 '"\(.title) \(.state)"')"
}

test_a_pull_request_of_a_fork_is_not_closed() {
    create_repository
    fork_pull_request

    run_action release-pr.sh

    assert_nothing_to_release
    assert_equal open "$(pull_request 1 .state)"
}

# --- Errors ------------------------------------------------------------------

test_a_repository_without_a_project_file_fails() {
    create_repository
    git -C work rm --quiet notch.toml
    git -C work commit --quiet -m 'feat: remove the project'
    git -C work push --quiet origin "HEAD:$DEVELOPMENT_BRANCH"

    run_action release-pr.sh

    assert_failed 'no notch.toml or notch-workspace.toml in the repository root'
    assert_nothing_changed
}

test_an_invalid_project_file_fails_with_the_message_of_notch() {
    create_repository
    commit_file notch.toml 'feat: = ['

    run_action release-pr.sh

    assert_equal 1 "$exit_code"
    grep -q '^::error::.*notch.toml:4:' stderr || fail "no message of notch in: $(cat stderr)"
    assert_nothing_changed
}

test_two_marked_projects_fail_with_the_message_of_notch() {
    create_workspace
    mark_main libs/core
    mark_main docs
    commit_file libs/core/a.txt 'feat: add a'

    run_action release-pr.sh

    assert_equal 1 "$exit_code"
    grep -q "^::error::.*projects 'core' and 'docs' are both marked as main in one repository" stderr ||
        fail "no message of notch in: $(cat stderr)"
    assert_nothing_changed
}

test_a_notch_without_json_fails() {
    create_repository
    commit_file a.txt 'feat: add a'
    old_notch

    run_action release-pr.sh

    assert_failed "notch 0.1.0 is too old: it has no 'notch version --all --json'"
    assert_nothing_changed
}

# --- Running again -----------------------------------------------------------

# assert_rerun_completes <failing gh command>: fails it once, and runs the action twice.
assert_rerun_completes() {
    fail_gh "$1"

    run_action release-pr.sh
    assert_equal 1 "$exit_code"
    run_action release-pr.sh
}

test_a_rerun_after_a_failed_list() {
    create_repository
    commit_file a.txt 'feat: add a'

    assert_rerun_completes 'pr list'

    assert_released 'chore(release): v0.2.0'
}

test_a_rerun_after_a_failed_create() {
    create_repository
    commit_file a.txt 'feat: add a'

    assert_rerun_completes 'pr create'

    assert_released 'chore(release): v0.2.0'
}

test_a_rerun_after_a_failed_edit() {
    create_repository
    commit_file a.txt 'fix: correct a'
    run_action release-pr.sh
    commit_file b.txt 'feat: add b'

    assert_rerun_completes 'api --method PATCH'

    assert_released 'chore(release): v0.2.0'
}

test_a_rerun_after_a_failed_close() {
    create_repository
    commit_file a.txt 'feat: add a'
    run_action release-pr.sh
    undo_development

    assert_rerun_completes 'pr close'

    assert_nothing_to_release
    assert_equal closed "$(pull_request 1 .state)"
}

test_a_rerun_after_a_failed_push() {
    create_repository
    commit_file a.txt 'feat: add a'
    printf '#!/bin/sh\nexit 1\n' > "$remote/hooks/pre-receive"
    chmod +x "$remote/hooks/pre-receive"

    run_action release-pr.sh

    assert_failed 'cannot push release/next'
    assert_nothing_changed

    rm "$remote/hooks/pre-receive"
    run_action release-pr.sh

    assert_released 'chore(release): v0.2.0'
}

run_tests
