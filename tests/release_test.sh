#!/usr/bin/env bash
# Tests scripts/release.sh up to the draft GitHub releases. What follows without `draft` is
# tested in publish_test.sh and release_flow_test.sh.
set -euo pipefail

source "$(dirname "$0")/support.sh"

example='{"name":"example","folder":".","previous_version":"0.1.0","version":"0.2.0","bump":"minor","tag":"v0.2.0"}'
core='{"name":"core","folder":"libs/core","previous_version":"1.2.0","version":"1.3.0","bump":"minor","tag":"core@1.3.0"}'
api='{"name":"api","folder":"services/my api","previous_version":"1.4.0","version":"1.5.0","bump":"minor","tag":"api@1.5.0"}'

wrong_event='release must run when a pull request from release/next merges into master'
no_release_commit='the release pull request has no release commit made by release-pr'

release() {
    forbid_notch
    DRAFT=true run_action release.sh
}

# Merges a release pull request for the root Project.
merge_example() {
    create_repository
    push_release "[$example]"
    merge_release merge
}

# Merges a release pull request for two of the three Projects.
merge_two_projects() {
    create_workspace
    push_release "[$core,$api]"
    merge_release merge
}

# commit_on_release <message>: commits all changes in `work`, which start_on_release put on the
# release branch, and pushes them.
commit_on_release() {
    git -C work add --all
    git -C work commit --quiet --allow-empty -m "$1"
    git -C work push --quiet origin "HEAD:$RELEASE_BRANCH"
}

start_on_release() {
    git -C work fetch --quiet origin
    git -C work checkout --quiet --detach "origin/$RELEASE_BRANCH"
}

# Pushes the development branch as the release branch, so without a release commit.
push_without_release() {
    git -C work push --quiet --force origin "HEAD:refs/heads/$RELEASE_BRANCH"
}

remote_refs() {
    git -C "$remote" for-each-ref --format='%(refname) %(objectname)'
}

# assert_refused <message>: checks that releasing fails with it, and changes nothing.
assert_refused() {
    local refs releases
    refs=$(remote_refs)
    releases=$(cat "$FAKE_GITHUB/releases.json")

    release

    assert_failed "$1"
    assert_equal "$refs" "$(remote_refs)"
    assert_equal "$releases" "$(cat "$FAKE_GITHUB/releases.json")"
}

# assert_tagged <tag>...: checks that each is an annotated tag on the merge commit.
assert_tagged() {
    local tag merge_commit
    merge_commit=$(jq -r .pull_request.merge_commit_sha "$GITHUB_EVENT_PATH")
    for tag in "$@"; do
        assert_equal "tag $tag" "$(git -C "$remote" cat-file -t "refs/tags/$tag") $tag"
        assert_equal "$tag $merge_commit" "$tag $(git -C "$remote" rev-parse "refs/tags/$tag^{commit}")"
    done
}

# assert_drafts <tag>...: checks that these are all GitHub releases, and drafts.
assert_drafts() {
    local expected
    expected=$(printf '%s true\n' "$@" | sort)
    assert_equal "$expected" "$(jq -r '.[] | "\(.tagName) \(.isDraft)"' "$FAKE_GITHUB/releases.json" | sort)"
}

# release_field <tag> <key>
release_field() {
    jq -r --arg tag "$1" --arg key "$2" '.[] | select(.tagName == $tag) | .[$key]' "$FAKE_GITHUB/releases.json"
}

# --- Tags and drafts ---------------------------------------------------------

test_a_root_project_gets_a_tag_and_a_draft() {
    local develop
    merge_example
    develop=$(git -C "$remote" rev-parse develop)

    release

    assert_succeeded
    assert_tagged v0.2.0
    assert_equal 'github-actions[bot]' "$(git -C "$remote" for-each-ref --format='%(taggername)' refs/tags/v0.2.0)"
    assert_drafts v0.2.0
    assert_equal v0.2.0 "$(release_field v0.2.0 name)"
    assert_equal $'## 0.2.0 (2026-01-02)\n\n### Features\n\n- change example' "$(release_field v0.2.0 notes)"
    assert_equal false "$(release_field v0.2.0 isPrerelease)"
    assert_equal "$develop" "$(git -C "$remote" rev-parse develop)"
}

test_only_the_released_projects_get_tags_and_drafts() {
    merge_two_projects
    # The third Project never had a tag.
    git -C "$remote" tag -d docs@1.0.0 > /dev/null

    release

    assert_succeeded
    assert_tagged core@1.3.0 api@1.5.0
    assert_equal $'api@1.4.0\napi@1.5.0\ncore@1.2.0\ncore@1.3.0' "$(git -C "$remote" tag)"
    assert_drafts core@1.3.0 api@1.5.0
    assert_equal $'## 1.3.0 (2026-01-02)\n\n### Features\n\n- change core' "$(release_field core@1.3.0 notes)"
    assert_equal $'## 1.5.0 (2026-01-02)\n\n### Features\n\n- change api' "$(release_field api@1.5.0 notes)"
}

test_projects_is_what_the_release_commit_records() {
    merge_two_projects

    release

    assert_equal "[$core,$api]" "$(output projects)"
}

test_projects_keeps_the_main_mark_from_the_release_commit() {
    local released
    create_workspace
    released="[$(jq -c '.main = true' <<< "$core"),$(jq -c '.main = false' <<< "$api")]"
    push_release "$released"
    merge_release merge

    release

    assert_succeeded
    assert_equal "$released" "$(output projects)"
}

test_tags_and_drafts_keep_member_order_when_the_first_project_is_marked() {
    local released
    create_workspace
    released="[$(jq -c '.main = true' <<< "$core"),$(jq -c '.main = false' <<< "$api")]"
    push_release "$released"
    merge_release merge
    cat > "$remote/hooks/update" << 'HOOK'
#!/bin/sh
echo "$1" >> tag-order
HOOK
    chmod +x "$remote/hooks/update"

    release

    assert_succeeded
    assert_equal $'refs/tags/core@1.3.0\nrefs/tags/api@1.5.0' "$(cat "$remote/tag-order")"
    assert_equal $'core@1.3.0\napi@1.5.0' "$(jq -r 'reverse | .[].tagName' "$FAKE_GITHUB/releases.json")"
}

test_a_prerelease_version_makes_a_prerelease() {
    local released
    create_workspace
    released=$(jq -c '
        .[0] += {version: "2.0.0-rc.1", tag: "core@2.0.0-rc.1"}
        | .[1] += {version: "1.5.0+build-1", tag: "api@1.5.0+build-1"}' <<< "[$core,$api]")
    push_release "$released"
    merge_release merge

    release

    assert_succeeded
    assert_drafts core@2.0.0-rc.1 api@1.5.0+build-1
    assert_equal true "$(release_field core@2.0.0-rc.1 isPrerelease)"
    assert_equal false "$(release_field api@1.5.0+build-1 isPrerelease)"
}

test_other_branch_names_work() {
    export PRODUCTION_BRANCH=main DEVELOPMENT_BRANCH=next RELEASE_BRANCH=releases/new
    merge_example

    release

    assert_succeeded
    assert_tagged v0.2.0
    assert_drafts v0.2.0
}

test_a_later_push_to_production_is_not_released() {
    merge_example
    git -C work checkout --quiet --detach origin/master
    git -C work commit --quiet --allow-empty -m 'fix: something urgent'
    git -C work push --quiet origin HEAD:master

    release

    assert_succeeded
    assert_tagged v0.2.0
}

# --- The release commit ------------------------------------------------------

test_commits_on_top_of_the_release_commit_are_released() {
    create_repository
    push_release "[$example]"
    start_on_release
    # Also with the line ends of Windows.
    awk '{ sub(/- change example/, "- a better text"); printf "%s\r\n", $0 }' work/CHANGELOG.md > corrected
    mv corrected work/CHANGELOG.md
    sed 's/0\.2\.0/0.9.0/' work/notch.toml > changed
    mv changed work/notch.toml
    commit_on_release 'docs: correct the changelog'
    merge_release merge

    release

    assert_succeeded
    assert_equal "[$example]" "$(output projects)"
    assert_tagged v0.2.0
    assert_drafts v0.2.0
    assert_equal $'## 0.2.0 (2026-01-02)\n\n### Features\n\n- a better text' "$(release_field v0.2.0 notes)"
}

test_the_newest_release_commit_counts() {
    create_workspace
    push_release "[$core]"
    start_on_release
    commit_on_release "$(printf 'chore(release): 2 projects\n\nNotch-Release: [%s,%s]' "$core" "$api")"
    merge_release merge

    release

    assert_succeeded
    assert_equal "[$core,$api]" "$(output projects)"
}

test_a_pull_request_without_a_release_commit_is_refused() {
    create_repository
    commit_file code 'feat: add code'
    push_without_release
    merge_release merge

    assert_refused "$no_release_commit"
}

test_an_unreadable_trailer_is_refused_also_above_a_good_one() {
    create_repository
    push_release "[$example]"
    start_on_release
    commit_on_release $'chore(release): v0.2.0\n\nNotch-Release: [{"name":'
    merge_release merge

    assert_refused "$no_release_commit"
}

test_a_release_commit_of_a_merged_branch_does_not_count() {
    create_repository
    git -C work checkout --quiet -b side
    git -C work commit --quiet --allow-empty -m "$(printf 'chore(release): v0.2.0\n\nNotch-Release: [%s]' "$example")"
    git -C work checkout --quiet develop
    git -C work merge --quiet --no-ff -m 'Merge side' side
    git -C work push --quiet origin develop
    push_without_release
    merge_release merge

    assert_refused "$no_release_commit"
}

test_an_earlier_release_is_not_released_again() {
    local next
    merge_example
    release
    assert_succeeded
    git -C work merge --quiet --no-ff -m 'Merge v0.2.0 back into develop' origin/master
    git -C work push --quiet origin develop
    commit_file code 'feat: add code'
    push_without_release
    merge_release merge

    assert_refused "$no_release_commit"

    # The next real release then has only its own Version.
    next=$(jq -c '. + {previous_version: "0.2.0", version: "0.3.0", tag: "v0.3.0"}' <<< "$example")
    push_release "[$next]"
    merge_release merge

    release

    assert_succeeded
    assert_equal "[$next]" "$(output projects)"
    assert_tagged v0.3.0
    assert_drafts v0.2.0 v0.3.0
    assert_equal $'## 0.3.0 (2026-01-02)\n\n### Features\n\n- change example' "$(release_field v0.3.0 notes)"
}

# --- Release notes -----------------------------------------------------------

test_a_missing_changelog_section_becomes_a_link() {
    create_workspace
    push_release "[$core,$api]"
    start_on_release
    # Another Version that starts with this one is not its section.
    printf '# Changelog\n\n## 1.3.0-rc.1 (2026-01-01)\n\n- early\n' > work/libs/core/CHANGELOG.md
    rm 'work/services/my api/CHANGELOG.md'
    commit_on_release 'docs: remove the changelogs'
    merge_release merge

    release

    assert_succeeded
    assert_equal "[CHANGELOG.md]($GITHUB_SERVER_URL/octo/example/blob/core%401.3.0/libs/core/CHANGELOG.md)" \
        "$(release_field core@1.3.0 notes)"
    assert_equal "[CHANGELOG.md]($GITHUB_SERVER_URL/octo/example/blob/api%401.5.0/services/my%20api/CHANGELOG.md)" \
        "$(release_field api@1.5.0 notes)"
}

# release_notes_of <characters>: releases a Changelog section of that many characters, heading
# included and most of them multi-byte, and keeps that section in the file `section`.
release_notes_of() {
    local heading='## 0.2.0 (2026-01-02)'
    create_repository
    push_release "[$example]"
    start_on_release
    jq -nj --arg heading "$heading" --argjson length "$1" \
        '"\($heading)\n\n" | . + "é" * ($length - length)' > section
    {
        printf '# Changelog\n\n'
        cat section
        printf '\n\n## 0.1.0 (2026-01-01)\n\n- start\n'
    } > work/CHANGELOG.md
    commit_on_release 'docs: write a long changelog'
    merge_release merge

    release
    assert_succeeded
}

test_notes_of_125000_characters_are_kept() {
    release_notes_of 125000

    jq -j '.[0].notes' "$FAKE_GITHUB/releases.json" > notes
    cmp section notes
}

test_longer_notes_become_a_link() {
    release_notes_of 125001

    assert_equal "[CHANGELOG.md]($GITHUB_SERVER_URL/octo/example/blob/v0.2.0/CHANGELOG.md)" \
        "$(release_field v0.2.0 notes)"
}

# --- The event ---------------------------------------------------------------

test_a_pull_request_closed_without_merging_is_refused() {
    merge_example
    write_event '.pull_request.merged = false'

    assert_refused "$wrong_event"
}

test_a_pull_request_that_is_not_closed_is_refused() {
    merge_example
    write_event '.action = "opened"'

    assert_refused "$wrong_event"
}

test_another_head_branch_is_refused() {
    merge_example
    write_event '.pull_request.head.ref = "feat/x"'

    assert_refused "$wrong_event"
}

test_another_base_branch_is_refused() {
    merge_example
    write_event '.pull_request.base.ref = "develop"'

    assert_refused "$wrong_event"
}

test_a_pull_request_from_a_fork_is_refused() {
    merge_example
    write_event '.pull_request.head.repo.full_name = "someone/example"'

    assert_refused "$wrong_event"
}

test_a_pull_request_from_a_deleted_fork_is_refused() {
    merge_example
    write_event '.pull_request.head.repo = null'

    assert_refused "$wrong_event"
}

test_an_event_without_a_pull_request_is_refused() {
    merge_example
    echo '{"ref":"refs/heads/master"}' > "$GITHUB_EVENT_PATH"

    assert_refused "$wrong_event"
}

test_a_squash_merge_is_refused() {
    create_repository
    push_release "[$example]"
    merge_release squash

    assert_refused 'the release pull request must be merged with a merge commit'
}

test_a_rebase_merge_is_refused() {
    create_repository
    push_release "[$example]"
    merge_release rebase

    assert_refused 'the release pull request must be merged with a merge commit'
}

test_a_merge_of_another_commit_is_refused() {
    merge_example
    write_event '.pull_request.head.sha = .pull_request.merge_commit_sha'

    assert_refused 'the release pull request must be merged with a merge commit'
}

# --- Existing tags, and running again ----------------------------------------

test_a_tag_on_another_commit_stops_all_tags() {
    merge_two_projects
    git -C "$remote" tag api@1.5.0 develop

    assert_refused 'api@1.5.0 already marks another commit'
}

test_a_rerun_after_a_failed_push_completes_the_release() {
    merge_two_projects
    cat > "$remote/hooks/update" << 'HOOK'
#!/bin/sh
[ "$1" != refs/tags/api@1.5.0 ]
HOOK
    chmod +x "$remote/hooks/update"

    # The remote takes the first tag, but not without the second.
    assert_refused 'cannot push the tags core@1.3.0, api@1.5.0'

    rm "$remote/hooks/update"
    release

    assert_succeeded
    assert_equal "[$core,$api]" "$(output projects)"
    assert_tagged core@1.3.0 api@1.5.0
    assert_drafts core@1.3.0 api@1.5.0
}

test_a_rerun_after_a_failed_second_draft_creates_only_that() {
    merge_two_projects
    fail_gh 'release create api@1.5.0'

    release

    assert_failed 'cannot create a GitHub release for api@1.5.0'
    assert_drafts core@1.3.0

    release

    assert_succeeded
    assert_equal "[$core,$api]" "$(output projects)"
    assert_tagged core@1.3.0 api@1.5.0
    assert_drafts core@1.3.0 api@1.5.0
}

test_only_missing_tags_are_pushed() {
    merge_two_projects
    git -C "$remote" tag core@1.3.0 master

    release

    assert_succeeded
    assert_equal commit "$(git -C "$remote" cat-file -t refs/tags/core@1.3.0)"
    assert_tagged api@1.5.0
    assert_drafts core@1.3.0 api@1.5.0
}

test_a_rerun_after_success_changes_nothing() {
    local refs releases
    merge_two_projects
    release
    # Publishing may have been done since.
    jq '.[0].isDraft = false' "$FAKE_GITHUB/releases.json" > published
    mv published "$FAKE_GITHUB/releases.json"
    refs=$(remote_refs)
    releases=$(cat "$FAKE_GITHUB/releases.json")

    release

    assert_succeeded
    assert_equal "$refs" "$(remote_refs)"
    assert_equal "$releases" "$(cat "$FAKE_GITHUB/releases.json")"
}

test_a_failing_release_list_creates_no_drafts() {
    merge_example
    fail_gh 'release list'

    release

    assert_failed 'cannot list the GitHub releases'
    assert_equal '[]' "$(cat "$FAKE_GITHUB/releases.json")"
}

run_tests
