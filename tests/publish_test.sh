#!/usr/bin/env bash
# Tests scripts/publish.sh, and through it scripts/publishing.sh.
set -euo pipefail

source "$(dirname "$0")/support.sh"

core='{"name":"core","folder":"libs/core","previous_version":"1.2.0","version":"1.3.0","bump":"minor","tag":"core@1.3.0"}'
api='{"name":"api","folder":"services/my api","previous_version":"1.4.0","version":"1.5.0","bump":"minor","tag":"api@1.5.0"}'
docs='{"name":"docs","folder":"docs","previous_version":"1.0.0","version":"1.1.0","bump":"minor","tag":"docs@1.1.0"}'
root='{"name":"example","folder":".","previous_version":"0.1.0","version":"0.2.0","bump":"minor","tag":"v0.2.0"}'

# --- Helpers -----------------------------------------------------------------

github() {
    GH_REPO=$GITHUB_REPOSITORY gh "$@" > /dev/null
}

# create_draft <tag> [--prerelease]: also creates the tag, on the production branch.
create_draft() {
    echo "notes of $1" > notes
    git -C work tag -a "$1" -m "$1" "origin/$PRODUCTION_BRANCH"
    git -C work push --quiet origin "$1"
    github release create "$1" --draft --verify-tag --title "$1" --notes-file notes ${2:+"$2"}
}

# release_as_drafts <released projects>: does what `release` does with `draft: true`, and gives
# the projects to publish.sh. Prereleases are recognised by the - in their Version.
release_as_drafts() {
    local tag prerelease
    push_release "$1"
    merge_release merge
    while IFS=$'\t' read -r tag prerelease; do
        create_draft "$tag" "$prerelease"
    done < <(jq -r '.[] | [.tag, if .version | contains("-") then "--prerelease" else "" end] | @tsv' <<< "$1")

    export PROJECTS=$1
}

# commit_to_production <path> <text>: replaces that file on the production branch.
commit_to_production() {
    git -C work checkout --quiet --detach "origin/$PRODUCTION_BRANCH"
    printf '%s\n' "$2" > "work/$1"
    git -C work add -- "$1"
    git -C work commit --quiet -m "$2"
    git -C work push --quiet origin "HEAD:$PRODUCTION_BRANCH"
    update_work
}

# Prints the state of each GitHub release, sorted by tag.
releases() {
    jq -r 'sort_by(.tagName)[] | [.tagName, (if .isDraft then "draft" else "published" end),
        (select(.isLatest) | "latest")] | join(" ")' "$FAKE_GITHUB/releases.json"
}

# with_main <project> <json value>: returns the project with `main` set to that JSON value.
with_main() {
    jq -c --argjson main "$2" '.main = $main' <<< "$1"
}

# publish_earlier_latest <tag>: creates a published latest release for an earlier Version.
publish_earlier_latest() {
    create_draft "$1"
    github release edit "$1" --draft=false --latest
}

# remote_commit <branch>
remote_commit() {
    git -C "$remote" rev-parse "refs/heads/$1"
}

assert_merged_back() {
    git -C "$remote" merge-base --is-ancestor "$PRODUCTION_BRANCH" "$DEVELOPMENT_BRANCH" ||
        fail "$DEVELOPMENT_BRANCH does not contain $PRODUCTION_BRANCH"
}

# assert_on_development <path>
assert_on_development() {
    git -C "$remote" cat-file -e "$DEVELOPMENT_BRANCH:$1" || fail "$1 is not on $DEVELOPMENT_BRANCH"
}

# --- The input ---------------------------------------------------------------

test_without_projects_it_succeeds_and_does_nothing() {
    # There is no repository, so cloning one would fail.
    PROJECTS=' [ ] ' run_action publish.sh

    assert_succeeded
}

test_projects_that_release_did_not_write_are_refused() {
    local projects
    create_repository
    for projects in '' 'text' 'null' '{}' '[] []' '["v0.2.0"]' '[{"tag":"v0.2.0"}]' '[{"tag":1,"version":"1"}]'; do
        PROJECTS=$projects run_action publish.sh

        assert_failed 'projects is not the output of the release action'
    done
}

# --- Publishing --------------------------------------------------------------

test_every_draft_is_published() {
    create_workspace
    forbid_notch
    release_as_drafts "[$core,$api]"

    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.3.0 published' "$(releases)"
}

test_a_root_project_becomes_the_latest_release() {
    create_repository
    create_draft v0.1.1
    github release edit v0.1.1 --draft=false --latest
    release_as_drafts "[$root]"

    run_action publish.sh

    assert_succeeded
    assert_equal $'v0.1.1 published\nv0.2.0 published latest' "$(releases)"
}

test_the_main_project_becomes_the_latest_release() {
    create_workspace
    forbid_notch
    publish_earlier_latest core@1.2.1
    release_as_drafts "[$(with_main "$core" true),$(with_main "$api" false)]"

    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.2.1 published\ncore@1.3.0 published latest' "$(releases)"
}

test_release_without_draft_makes_the_main_project_the_latest() {
    create_workspace
    forbid_notch
    publish_earlier_latest core@1.2.1
    push_release "[$(with_main "$core" true),$(with_main "$api" false)]"
    merge_release merge

    run_action release.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.2.1 published\ncore@1.3.0 published latest' "$(releases)"
}

test_releasing_another_project_leaves_the_latest_release() {
    create_workspace
    publish_earlier_latest core@1.2.1
    release_as_drafts "[$(with_main "$api" false)]"

    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.2.1 published latest' "$(releases)"
}

test_a_prerelease_of_the_main_project_leaves_the_latest_release() {
    create_workspace
    publish_earlier_latest core@1.2.1
    release_as_drafts "$(jq -c '[.version = "2.0.0-rc.1" | .tag = "core@2.0.0-rc.1" | .main = true]' <<< "$core")"

    run_action publish.sh

    assert_succeeded
    assert_equal $'core@1.2.1 published latest\ncore@2.0.0-rc.1 published' "$(releases)"
}

test_only_a_boolean_true_marks_the_main_project() {
    local core_number
    create_workspace
    core_number=$(jq -c '.version = "1.3.1" | .tag = "core@1.3.1" | .main = 1' <<< "$core")
    release_as_drafts "[$(with_main "$core" false),$api,$(with_main "$docs" '"true"'),$core_number]"

    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.3.0 published\ncore@1.3.1 published\ndocs@1.1.0 published' "$(releases)"
}

test_a_root_project_with_main_true_becomes_the_latest_release() {
    create_repository
    publish_earlier_latest v0.1.1
    release_as_drafts "[$(with_main "$root" true)]"

    run_action publish.sh

    assert_succeeded
    assert_equal $'v0.1.1 published\nv0.2.0 published latest' "$(releases)"
}

test_a_root_project_with_main_false_becomes_the_latest_release() {
    create_repository
    publish_earlier_latest v0.1.1
    release_as_drafts "[$(with_main "$root" false)]"

    run_action publish.sh

    assert_succeeded
    assert_equal $'v0.1.1 published\nv0.2.0 published latest' "$(releases)"
}

test_a_prerelease_of_a_marked_root_project_does_not_become_the_latest() {
    create_repository
    publish_earlier_latest v0.1.1
    release_as_drafts "$(jq -c '[.version = "1.0.0-rc.1" | .tag = "v1.0.0-rc.1" | .main = true]' <<< "$root")"

    run_action publish.sh

    assert_succeeded
    assert_equal $'v0.1.1 published latest\nv1.0.0-rc.1 published' "$(releases)"
}

test_when_another_project_fails_the_main_project_is_never_published() {
    create_workspace
    publish_earlier_latest core@1.2.1
    release_as_drafts "[$(with_main "$core" true),$(with_main "$api" false)]"
    fail_gh 'release edit api@1.5.0 --draft=false'
    fail_gh 'release edit core@1.3.0 --draft=false'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release api@1.5.0'
    assert_equal $'api@1.5.0 draft\ncore@1.2.1 published latest\ncore@1.3.0 draft' "$(releases)"
    assert_equal 'release edit core@1.3.0 --draft=false' "$(cat "$FAKE_GITHUB/failures")"

    rm "$FAKE_GITHUB/failures"
    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.2.1 published\ncore@1.3.0 published latest' "$(releases)"
    assert_merged_back
}

test_when_publishing_the_main_project_fails_all_are_drafts_again() {
    create_workspace
    release_as_drafts "[$(with_main "$core" true),$(with_main "$api" false)]"
    fail_gh 'release edit core@1.3.0 --draft=false'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release core@1.3.0'
    assert_equal $'api@1.5.0 draft\ncore@1.3.0 draft' "$(releases)"

    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.3.0 published latest' "$(releases)"
    assert_merged_back
}

test_when_the_main_project_is_published_with_an_error_all_are_drafts_again() {
    create_workspace
    release_as_drafts "[$(with_main "$core" true),$(with_main "$api" false)]"
    fail_gh_late 'release edit core@1.3.0 --draft=false'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release core@1.3.0'
    assert_equal $'api@1.5.0 draft\ncore@1.3.0 draft' "$(releases)"

    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.3.0 published latest' "$(releases)"
    assert_merged_back
}

test_in_a_workspace_no_release_becomes_the_latest() {
    create_workspace
    release_as_drafts "[$core]"

    run_action publish.sh

    assert_succeeded
    assert_equal 'core@1.3.0 published' "$(releases)"
}

test_a_prerelease_does_not_become_the_latest() {
    create_repository
    create_draft v0.1.1
    github release edit v0.1.1 --draft=false --latest
    release_as_drafts "$(jq -c '[.version = "1.0.0-rc.1" | .tag = "v1.0.0-rc.1"]' <<< "$root")"

    run_action publish.sh

    assert_succeeded
    assert_equal $'v0.1.1 published latest\nv1.0.0-rc.1 published' "$(releases)"
}

test_a_missing_draft_publishes_nothing() {
    local before
    create_workspace
    release_as_drafts "[$core]"
    before=$(remote_commit develop)

    PROJECTS="[$core,$api]" run_action publish.sh

    assert_failed 'no GitHub release for api@1.5.0; run release again'
    assert_equal 'core@1.3.0 draft' "$(releases)"
    assert_equal "$before" "$(remote_commit develop)"
}

test_nothing_is_published_when_the_releases_cannot_be_listed() {
    create_repository
    release_as_drafts "[$root]"
    fail_gh 'release list'

    run_action publish.sh

    assert_failed 'cannot list the GitHub releases'
    assert_equal 'v0.2.0 draft' "$(releases)"
}

test_when_one_fails_all_are_drafts_again_and_a_rerun_publishes_them() {
    local before
    create_workspace
    release_as_drafts "[$core,$api]"
    before=$(remote_commit develop)
    fail_gh 'release edit api@1.5.0 --draft=false'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release api@1.5.0'
    assert_equal $'api@1.5.0 draft\ncore@1.3.0 draft' "$(releases)"
    assert_equal "$before" "$(remote_commit develop)"

    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.3.0 published' "$(releases)"
    assert_merged_back
}

test_when_the_first_fails_it_stays_a_draft() {
    create_repository
    release_as_drafts "[$root]"
    fail_gh 'release edit v0.2.0 --draft=false'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release v0.2.0'
    assert_equal 1 "$(grep -c '^::error::' stderr)"
    assert_equal 'v0.2.0 draft' "$(releases)"
}

# GitHub can publish a release although gh reports a failure, for example after a timeout.
test_a_release_published_with_an_error_becomes_a_draft_again() {
    create_workspace
    release_as_drafts "[$core,$api,$docs]"
    github release edit core@1.3.0 --draft=false --latest=false
    fail_gh_late 'release edit docs@1.1.0 --draft=false'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release docs@1.1.0'
    assert_equal $'api@1.5.0 draft\ncore@1.3.0 published\ndocs@1.1.0 draft' "$(releases)"

    run_action publish.sh

    assert_succeeded
    assert_equal $'api@1.5.0 published\ncore@1.3.0 published\ndocs@1.1.0 published' "$(releases)"
}

test_a_first_release_published_with_an_error_becomes_a_draft_again() {
    create_repository
    release_as_drafts "[$root]"
    fail_gh_late 'release edit v0.2.0 --draft=false'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release v0.2.0'
    assert_equal 'v0.2.0 draft' "$(releases)"
}

test_a_release_published_earlier_stays_published_when_another_fails() {
    create_workspace
    release_as_drafts "[$core,$api,$docs]"
    github release edit core@1.3.0 --draft=false --latest=false
    fail_gh 'release edit docs@1.1.0 --draft=false'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release docs@1.1.0'
    assert_equal $'api@1.5.0 draft\ncore@1.3.0 published\ndocs@1.1.0 draft' "$(releases)"
}

test_a_release_that_cannot_become_a_draft_again_is_named() {
    create_workspace
    release_as_drafts "[$core,$api,$docs]"
    fail_gh 'release edit docs@1.1.0 --draft=false'
    fail_gh 'release edit core@1.3.0 --draft=true'

    run_action publish.sh

    assert_failed 'cannot publish the GitHub release docs@1.1.0'
    assert_failed 'cannot make core@1.3.0 a draft again'
    assert_equal $'api@1.5.0 draft\ncore@1.3.0 published\ndocs@1.1.0 draft' "$(releases)"
}

test_a_published_release_is_left_alone() {
    create_repository
    release_as_drafts "[$root]"
    github release edit v0.2.0 --draft=false --latest
    create_draft v0.3.0
    github release edit v0.3.0 --draft=false --latest

    run_action publish.sh

    assert_succeeded
    assert_equal $'v0.2.0 published\nv0.3.0 published latest' "$(releases)"
}

# --- The back-merge ----------------------------------------------------------

test_one_release_is_merged_back_with_a_merge_commit() {
    local before
    create_repository
    release_as_drafts "[$root]"
    before=$(remote_commit develop)

    run_action publish.sh

    assert_succeeded
    assert_equal 'Merge v0.2.0 back into develop' "$(git -C "$remote" log -1 --format=%B develop)"
    assert_equal "$before $(remote_commit master)" "$(git -C "$remote" log -1 --format=%P develop)"
    assert_equal 'github-actions[bot]' "$(git -C "$remote" log -1 --format=%an develop)"
}

test_several_releases_are_counted_in_the_merge_message() {
    create_workspace
    release_as_drafts "[$core,$api]"

    run_action publish.sh

    assert_succeeded
    assert_equal 'Merge 2 releases back into develop' "$(git -C "$remote" log -1 --format=%B develop)"
    assert_merged_back
}

test_a_commit_pushed_during_the_release_is_kept() {
    create_repository
    release_as_drafts "[$root]"
    commit_file later.txt 'feat: come later'

    run_action publish.sh

    assert_succeeded
    assert_merged_back
    assert_on_development later.txt
}

test_a_finished_back_merge_is_not_repeated() {
    local before
    create_repository
    release_as_drafts "[$root]"
    run_action publish.sh
    before=$(remote_commit develop)

    run_action publish.sh

    assert_succeeded
    assert_equal "$before" "$(remote_commit develop)"
}

test_a_conflict_names_the_files_and_leaves_develop_alone() {
    local before
    create_workspace
    release_as_drafts "[$core,$api]"
    commit_to_production 'é.md' 'docs: one text'
    commit_file 'é.md' 'docs: another text'
    commit_file 'services/my api/CHANGELOG.md' 'docs: write a changelog by hand'
    before=$(remote_commit develop)

    run_action publish.sh

    assert_failed 'cannot merge master into develop: conflicts in services/my api/CHANGELOG.md, é.md'
    assert_equal "$before" "$(remote_commit develop)"
}

test_a_lost_race_is_tried_again() {
    create_repository
    release_as_drafts "[$root]"
    race_pushes 1

    run_action publish.sh

    assert_succeeded
    assert_merged_back
    assert_on_development raced-1
}

test_three_lost_races_are_survived() {
    create_repository
    release_as_drafts "[$root]"
    race_pushes 3

    run_action publish.sh

    assert_succeeded
    assert_merged_back
    assert_on_development raced-3
    assert_on_development raced-1
}

test_after_four_lost_races_it_fails_and_a_rerun_finishes() {
    create_repository
    release_as_drafts "[$root]"
    race_pushes 4

    run_action publish.sh

    assert_failed 'cannot push the merge of master into develop'
    assert_equal 'docs: win the race' "$(git -C "$remote" log -1 --format=%s develop)"

    run_action publish.sh

    assert_succeeded
    assert_merged_back
    assert_equal 'v0.2.0 published latest' "$(releases)"
}

test_other_branch_names_work() {
    export PRODUCTION_BRANCH=main DEVELOPMENT_BRANCH=work/next RELEASE_BRANCH=releases
    create_repository
    release_as_drafts "[$root]"

    run_action publish.sh

    assert_succeeded
    assert_merged_back
    assert_equal 'Merge v0.2.0 back into work/next' "$(git -C "$remote" log -1 --format=%B work/next)"
}

run_tests
