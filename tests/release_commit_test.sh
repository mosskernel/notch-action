#!/usr/bin/env bash
# Tests scripts/release-commit.sh.
set -euo pipefail

source "$(dirname "$0")/support.sh"
source "$(dirname "$0")/../scripts/release-commit.sh"

core='{"name":"core","folder":"libs/core","previous_version":"1.2.0","version":"1.3.0","bump":"minor","tag":"core@1.3.0"}'
api='{"name":"api","folder":"services/my api","previous_version":"1.4.0","version":"1.5.0","bump":"minor","tag":"api@1.5.0"}'

# commit_message <message>: makes a commit with it in a new repository.
commit_message() {
    [[ -d work ]] || create_repository
    printf '%s\n' "$1" > message
    git -C work commit --quiet --allow-empty -F "$test_dir/message"
}

# Keeps the exit code of read_release_commit in `exit_code`, and what it prints in `stdout`.
read_head() {
    exit_code=0
    (cd work && read_release_commit HEAD) > stdout 2> stderr || exit_code=$?
}

assert_unreadable() {
    commit_message $'chore(release): core@1.3.0\n\nNotch-Release:'"$1"
    read_head
    assert_equal "$1 gives 2" "$1 gives $exit_code"
    assert_equal '' "$(cat stdout stderr)"
}

# --- Released projects -------------------------------------------------------

test_released_projects_are_the_seven_keys_in_member_order() {
    local core_main='{"name":"core","folder":"libs/core","previous_version":"1.2.0","version":"1.3.0","bump":"minor","tag":"core@1.3.0","main":true}'
    local api_unmarked='{"name":"api","folder":"services/my api","previous_version":"1.4.0","version":"1.5.0","bump":"minor","tag":"api@1.5.0","main":false}'
    local docs_absent='{"name":"docs","folder":"docs","previous_version":"1.0.0","version":"1.0.1","bump":"patch","tag":"docs@1.0.1","main":false}'
    local docs='{"name":"docs","folder":"docs","previous_version":"1.0.0","version":"1.0.1","bump":"patch","tag":"docs@1.0.1"}'
    jq -n --argjson core "$core_main" --argjson api "$api_unmarked" --argjson docs "$docs" '{projects: [
        $core + {changelog: "## 1.3.0\n", commits: [], bundles: [], release_commit: null, tagged: false, later: 1},
        ({changelog: "", commits: []} + $api),
        $docs
    ], later: 1}' > document.json

    assert_equal "[$core_main,$api_unmarked,$docs_absent]" "$(released_projects document.json)"
}

test_nothing_released_is_an_empty_list() {
    echo '{"projects":[]}' > document.json

    assert_equal '[]' "$(released_projects document.json)"
}

test_a_broken_document_is_an_error() {
    echo '{"projects":' > document.json

    ! released_projects document.json 2> /dev/null || fail "it accepted the document"
}

# --- The message -------------------------------------------------------------

test_the_message_for_one_project_has_no_list() {
    release_commit_message "[$core]" > message

    printf 'chore(release): core@1.3.0\n\nNotch-Release: [%s]\n' "$core" > expected
    cmp expected message
}

test_the_message_for_two_projects_lists_their_tags() {
    release_commit_message "[$core,$api]" > message

    printf 'chore(release): 2 projects\n\n- core@1.3.0\n- api@1.5.0\n\nNotch-Release: [%s,%s]\n' "$core" "$api" > expected
    cmp expected message
}

# --- The round trip ----------------------------------------------------------

test_any_folder_survives_the_commit() {
    local released
    released=$(jq -nc --argjson core "$core" --argjson api "$api" '[
        $core + {folder: "libs/a b \"c\" é: d # \\ %"}, $api, ($core + {folder: "."})
    ]')

    commit_message "$(release_commit_message "$released")"
    read_head

    assert_equal 0 "$exit_code"
    assert_equal "$released" "$(cat stdout)"
}

test_a_trailer_with_and_without_main_is_read_back_unchanged() {
    local with_main='[{"name":"core","folder":"libs/core","previous_version":"1.2.0","version":"1.3.0","bump":"minor","tag":"core@1.3.0","main":true},{"name":"api","folder":"services/my api","previous_version":"1.4.0","version":"1.5.0","bump":"minor","tag":"api@1.5.0","main":false}]'
    local without_main="[$core,$api]"

    commit_message "$(release_commit_message "$with_main")"
    read_head
    assert_equal 0 "$exit_code"
    assert_equal "$with_main" "$(cat stdout)"

    commit_message "$(release_commit_message "$without_main")"
    read_head
    assert_equal 0 "$exit_code"
    assert_equal "$without_main" "$(cat stdout)"
}

test_keys_of_a_later_version_are_kept() {
    commit_message $'chore(release): x\n\nNotch-Release: [{"name":"x","folder":".","version":"1.0.0","tag":"v1.0.0","later":[1]}]'
    read_head

    assert_equal 0 "$exit_code"
    assert_equal '[{"name":"x","folder":".","version":"1.0.0","tag":"v1.0.0","later":[1]}]' "$(cat stdout)"
}

test_other_trailers_may_surround_it() {
    commit_message $'chore(release): core@1.3.0\n\nReviewed-by: A\nNotch-Release: ['"$core"$']\nCo-Authored-By: B'
    read_head

    assert_equal 0 "$exit_code"
    assert_equal "[$core]" "$(cat stdout)"
}

test_only_the_given_commit_is_read() {
    commit_message "$(release_commit_message "[$core]")"
    commit_message 'docs: correct the changelog'
    read_head

    assert_equal 1 "$exit_code"
    assert_equal "[$core]" "$(cd work && read_release_commit HEAD^)"
}

test_a_commit_without_the_trailer_gives_1() {
    commit_message $'chore(release): core@1.3.0\n\nNotch-Release in the text is no trailer.\n\nReviewed-by: A'
    read_head

    assert_equal 1 "$exit_code"
    assert_equal '' "$(cat stdout)"
}

test_an_unreadable_trailer_gives_2() {
    assert_unreadable ''
    assert_unreadable ' [{"name":'
    assert_unreadable ' text'
    assert_unreadable ' null'
    assert_unreadable ' {}'
    assert_unreadable ' []'
    assert_unreadable ' ["core"]'
    assert_unreadable " [$core,{}]"
    assert_unreadable " [$core]"$'\nNotch-Release: '"[$api]"
}

test_each_needed_key_must_be_a_string() {
    local key
    for key in name folder version tag; do
        assert_unreadable " $(jq -c --arg key "$key" '[del(.[$key])]' <<< "$core")"
        assert_unreadable " $(jq -c --arg key "$key" '[.[$key] = 1]' <<< "$core")"
    done
}

run_tests
