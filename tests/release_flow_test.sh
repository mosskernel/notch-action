#!/usr/bin/env bash
# Tests the whole release flow: release-pr, the merge, release and publish, with all real
# scripts and the notch on the PATH, which must know `main`.
set -euo pipefail

source "$(dirname "$0")/support.sh"

require_main_notch

# --- Helpers -----------------------------------------------------------------

# Runs the action, which must succeed, and checks that it gives the `projects` of release-pr.
release() {
    run_action release.sh
    assert_succeeded
    assert_equal "$released" "$(output projects)"
}

# Runs release-pr, which must open or update a pull request, and keeps its `projects` in
# `released`.
propose() {
    run_action release-pr.sh
    assert_succeeded
    assert_equal true "$(output changed)"
    released=$(output projects)
}

# Runs publish with the `projects` that release gave.
publish() {
    PROJECTS=$released run_action publish.sh
    assert_succeeded
}

# Replaces today's date and the commits' hashes, which differ on each run.
without_dates_and_hashes() {
    sed -E 's/\([0-9]{4}-[0-9]{2}-[0-9]{2}\)/(date)/; s/\([0-9a-f]{7,40}\)$/(hash)/'
}

# pull_request <number> <key>
pull_request() {
    jq -r --argjson number "$1" --arg key "$2" '.[] | select(.number == $number) | .[$key]' \
        "$FAKE_GITHUB/pull-requests.json" | without_dates_and_hashes
}

# release_notes <tag>
release_notes() {
    jq -r --arg tag "$1" '.[] | select(.tagName == $tag).notes' "$FAKE_GITHUB/releases.json" |
        without_dates_and_hashes
}

# Prints what the remote and GitHub hold, one item per line: the new tags with the subject of
# their commit, the GitHub releases, the pull requests, the branches, and the back-merges.
state() {
    git -C "$remote" for-each-ref --format='%(refname:short) %(objecttype) on %(*subject)' refs/tags |
        sed '/ on chore: start$/d'
    jq -r 'sort_by(.tagName)[] | [
        "release", .tagName,
        (if .isDraft then "draft" else "published" end),
        (select(.isPrerelease) | "prerelease"),
        (select(.isLatest) | "latest")
    ] | join(" ")' "$FAKE_GITHUB/releases.json"
    jq -r 'sort_by(.number)[] | "pull request \(.number) \(.state): \(.title)"' "$FAKE_GITHUB/pull-requests.json"
    git -C "$remote" for-each-ref --format='branch %(refname:lstrip=2)' refs/heads
    git -C "$remote" log --first-parent --merges --format="$DEVELOPMENT_BRANCH: %s" "$DEVELOPMENT_BRANCH"
}

# Compares the state with stdin.
assert_state() {
    cat > expected-state
    state > actual-state

    diff expected-state actual-state >&2 || fail 'the state is not as expected'
}

# Checks that notch finds nothing to release on the development branch, and neither does
# release-pr.
assert_nothing_left() {
    local code=0 options=()
    update_work
    [[ ! -f work/notch-workspace.toml ]] || options=(--all)
    # Bash 3.2 refuses to expand an empty array.
    (cd work && notch version ${options[@]+"${options[@]}"} --dry-run) > /dev/null 2>&1 || code=$?
    assert_equal 'notch exits 4' "notch exits $code"

    run_action release-pr.sh
    assert_succeeded
    assert_equal false "$(output changed)"
    assert_equal '[]' "$(output projects)"
}

development_commit() {
    git -C "$remote" rev-parse "refs/heads/$DEVELOPMENT_BRANCH"
}

# --- One Project -------------------------------------------------------------

test_a_root_project_is_released_in_one_go() {
    local section=$'## 0.2.0 (date)\n\n### Features\n\n- add a (hash)'
    create_repository
    commit_file a.txt 'feat: add a'

    propose

    assert_equal 'chore(release): v0.2.0' "$(pull_request 1 title)"
    assert_equal "$section" "$(pull_request 1 body)"

    merge_release merge
    release

    assert_equal "$section" "$(release_notes v0.2.0)"
    assert_state << 'STATE'
v0.2.0 tag on Merge pull request #1 from release/next
release v0.2.0 published latest
pull request 1 merged: chore(release): v0.2.0
branch develop
branch master
branch release/next
develop: Merge v0.2.0 back into develop
STATE
    assert_nothing_left
}

test_a_root_project_with_a_draft_is_finished_by_publish() {
    local before
    create_repository
    commit_file a.txt 'feat: add a'
    propose
    merge_release merge
    before=$(development_commit)

    DRAFT=true release

    assert_equal "$before" "$(development_commit)"
    assert_state << 'STATE'
v0.2.0 tag on Merge pull request #1 from release/next
release v0.2.0 draft
pull request 1 merged: chore(release): v0.2.0
branch develop
branch master
branch release/next
STATE

    publish

    assert_state << 'STATE'
v0.2.0 tag on Merge pull request #1 from release/next
release v0.2.0 published latest
pull request 1 merged: chore(release): v0.2.0
branch develop
branch master
branch release/next
develop: Merge v0.2.0 back into develop
STATE
    assert_nothing_left
}

test_the_next_release_has_only_what_is_new() {
    create_repository
    commit_file a.txt 'feat: add a'
    propose
    merge_release merge
    release
    commit_file b.txt 'fix: correct b'

    propose

    assert_equal $'## 0.2.1 (date)\n\n### Bug fixes\n\n- correct b (hash)' "$(pull_request 2 body)"

    merge_release merge
    release

    assert_equal $'## 0.2.1 (date)\n\n### Bug fixes\n\n- correct b (hash)' "$(release_notes v0.2.1)"
    assert_state << 'STATE'
v0.2.0 tag on Merge pull request #1 from release/next
v0.2.1 tag on Merge pull request #2 from release/next
release v0.2.0 published
release v0.2.1 published latest
pull request 1 merged: chore(release): v0.2.0
pull request 2 merged: chore(release): v0.2.1
branch develop
branch master
branch release/next
develop: Merge v0.2.1 back into develop
develop: Merge v0.2.0 back into develop
STATE
    assert_nothing_left
}

# notch makes no prereleases itself, so this release commit is made by hand.
test_a_prerelease_is_published_but_not_the_latest() {
    create_repository
    commit_file a.txt 'feat: add a'
    released='[{"name":"example","folder":".","previous_version":"0.1.0","version":"1.0.0-rc.1","bump":"major","tag":"v1.0.0-rc.1"}]'
    push_release "$released"
    merge_release merge

    release

    assert_equal 'release v1.0.0-rc.1 published prerelease' "$(state | grep '^release ')"
    assert_nothing_left
}

# --- A Workspace -------------------------------------------------------------

test_a_workspace_is_released_with_drafts() {
    local before
    create_workspace
    commit_file libs/core/a.txt 'feat!: replace a'
    commit_file docs/b.txt 'docs: explain b'

    propose

    assert_equal 'chore(release): 2 projects' "$(pull_request 1 title)"
    cat > expected-body << 'BODY'
> [!WARNING]
> docs uses core 1, but core is at 2.0.0; once docs works with it, set core = "2" in its [project.uses]

| Project | Version |
|---------|---------|
| core    | 1.2.0 → 2.0.0 |
| api     | 1.4.0 → 2.0.0 |

## core 2.0.0

### Breaking changes

- replace a (hash)

## api 2.0.0

### Bundled projects

- core 1.2.0 -> 2.0.0


BODY
    diff expected-body <(pull_request 1 body) >&2 || fail 'the body is not as expected'

    merge_release merge
    before=$(development_commit)
    DRAFT=true release

    assert_equal "$before" "$(development_commit)"
    assert_equal $'## 2.0.0 (date)\n\n### Breaking changes\n\n- replace a (hash)' "$(release_notes core@2.0.0)"
    assert_equal $'## 2.0.0 (date)\n\n### Bundled projects\n\n- core 1.2.0 -> 2.0.0' "$(release_notes api@2.0.0)"
    assert_equal $'release api@2.0.0 draft\nrelease core@2.0.0 draft' "$(state | grep '^release ')"

    publish

    assert_state << 'STATE'
api@2.0.0 tag on Merge pull request #1 from release/next
core@2.0.0 tag on Merge pull request #1 from release/next
release api@2.0.0 published
release core@2.0.0 published
pull request 1 merged: chore(release): 2 projects
branch develop
branch master
branch release/next
develop: Merge 2 releases back into develop
STATE
    assert_nothing_left
}

test_one_project_of_a_workspace_is_released_in_one_go() {
    create_workspace
    commit_file docs/a.txt 'feat: add a'

    propose

    assert_equal $'| Project | Version |\n|---------|---------|\n| docs    | 1.0.0 → 1.1.0 |\n\n## docs 1.1.0\n\n### Features\n\n- add a (hash)' \
        "$(pull_request 1 body)"

    merge_release merge
    release

    assert_state << 'STATE'
docs@1.1.0 tag on Merge pull request #1 from release/next
release docs@1.1.0 published
pull request 1 merged: chore(release): docs@1.1.0
branch develop
branch master
branch release/next
develop: Merge docs@1.1.0 back into develop
STATE
    assert_nothing_left
}

test_the_main_project_becomes_and_stays_the_latest() {
    create_workspace
    mark_main libs/core
    commit_file libs/core/a.txt 'feat: add a'

    propose
    merge_release merge
    release

    assert_state << 'STATE'
api@1.5.0 tag on Merge pull request #1 from release/next
core@1.3.0 tag on Merge pull request #1 from release/next
release api@1.5.0 published
release core@1.3.0 published latest
pull request 1 merged: chore(release): 2 projects
branch develop
branch master
branch release/next
develop: Merge 2 releases back into develop
STATE
    assert_nothing_left

    commit_file docs/b.txt 'feat: add b'
    propose
    merge_release merge
    release

    assert_state << 'STATE'
api@1.5.0 tag on Merge pull request #1 from release/next
core@1.3.0 tag on Merge pull request #1 from release/next
docs@1.1.0 tag on Merge pull request #2 from release/next
release api@1.5.0 published
release core@1.3.0 published latest
release docs@1.1.0 published
pull request 1 merged: chore(release): 2 projects
pull request 2 merged: chore(release): docs@1.1.0
branch develop
branch master
branch release/next
develop: Merge docs@1.1.0 back into develop
develop: Merge 2 releases back into develop
STATE
    assert_nothing_left
}

test_an_unusual_folder_survives_the_whole_flow() {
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

    propose
    merge_release merge
    release

    assert_equal "$folder" "$(jq -r '.[].folder' <<< "$released")"
    assert_equal $'## 1.1.0 (date)\n\n### Features\n\n- add a (hash)' "$(release_notes odd@1.1.0)"
    assert_nothing_left
}

# --- Other branch names ------------------------------------------------------

test_other_branch_names_work_in_the_whole_flow() {
    export PRODUCTION_BRANCH=main DEVELOPMENT_BRANCH=dev/next RELEASE_BRANCH=releases/coming
    create_repository
    commit_file a.txt 'feat: add a'
    propose
    merge_release merge
    release
    commit_file b.txt 'feat: add b'
    propose
    merge_release merge

    DRAFT=true release
    publish

    assert_state << 'STATE'
v0.2.0 tag on Merge pull request #1 from releases/coming
v0.3.0 tag on Merge pull request #2 from releases/coming
release v0.2.0 published
release v0.3.0 published latest
pull request 1 merged: chore(release): v0.2.0
pull request 2 merged: chore(release): v0.3.0
branch dev/next
branch main
branch releases/coming
dev/next: Merge v0.3.0 back into dev/next
dev/next: Merge v0.2.0 back into dev/next
STATE
    assert_nothing_left
}

# --- Running again -----------------------------------------------------------

# watch_steps <number>: puts a gh and a git on the PATH of run_step that write each gh command
# and each push, a step, to the file `steps`. The step with that number fails, and so do its
# repetitions until the action has ended. With 0 none fails.
watch_steps() {
    local tool
    mkdir watched
    : > steps
    for tool in gh git; do
        cat > "watched/$tool" << TOOL
#!/usr/bin/env bash
set -euo pipefail
folder='$test_dir' real='$(command -v "$tool")' failing_step=$1
TOOL
        cat >> "watched/$tool" << 'TOOL'
case ${0##*/}:$1 in
    git:push) step="git push ${!#}" ;;
    git:*) exec "$real" "$@" ;;
    gh:api) step="gh $3 $4" ;;
    gh:*)
        step="gh $1 $2"
        [[ $3 == --* ]] || step+=" $3"
        ;;
esac

if [[ -f $folder/failing ]]; then
    [[ $step != "$(cat "$folder/failing")" ]] || exit 1
else
    echo "$step" >> "$folder/steps"
    if [[ $(wc -l < "$folder/steps") -eq $failing_step ]]; then
        echo "$step" > "$folder/failing"
        exit 1
    fi
fi

exec "$real" "$@"
TOOL
        chmod +x "watched/$tool"
    done
}

# run_step <script>: runs the action, and once more when the failing step was in it.
run_step() {
    PATH="$test_dir/watched:$PATH" run_action "$1"
    if [[ -f failing ]]; then
        assert_equal "exit 1 after $(cat failing)" "exit $exit_code after $(cat failing)"
        mv failing failed
        PATH="$test_dir/watched:$PATH" run_action "$1"
    fi

    assert_succeeded
}

# The flow without drafts, for a root Project.
root_flow() {
    create_repository
    commit_file a.txt 'feat: add a'
    run_step release-pr.sh
    released=$(output projects)
    merge_release merge

    run_step release.sh
    assert_equal "$released" "$(output projects)"
}

# The flow with drafts, for a Workspace. Someone pushes before the merge, and between the
# merge and the back-merge. The last push opens a pull request that the back-merge closes.
workspace_flow() {
    create_workspace
    mark_main libs/core
    commit_file libs/core/a.txt 'feat: add a'
    run_step release-pr.sh
    commit_file docs/b.txt 'fix: correct b'
    run_step release-pr.sh
    released=$(output projects)
    merge_release merge

    DRAFT=true run_step release.sh
    assert_equal "$released" "$(output projects)"

    commit_file c.txt 'docs: explain c'
    run_step release-pr.sh
    PROJECTS=$released run_step publish.sh
    run_step release-pr.sh
}

# run_flow <flow> <number of the failing step>: runs it in a folder of its own, and leaves the
# state and the release notes in the file `result`.
run_flow() {
    mkdir "$test_dir/$2"
    set_up "$test_dir/$2"
    watch_steps "$2"

    "$1"

    {
        state
        jq -r 'sort_by(.tagName)[].notes' "$FAKE_GITHUB/releases.json" | without_dates_and_hashes
    } > result
    assert_nothing_left
}

# assert_every_step_can_fail <flow>: checks that the steps of the flow are those on stdin, and
# that its result stays the same when any one of them fails.
assert_every_step_can_fail() {
    local flow=$1 count number pids=() failed=''
    cat > expected-steps
    (run_flow "$flow" 0)
    diff expected-steps 0/steps >&2 || fail 'the steps are not as expected'
    count=$(wc -l < expected-steps)

    for ((number = 1; number <= count; number++)); do
        (run_flow "$flow" "$number") 2> "errors-$number" &
        pids+=($!)
    done

    for ((number = 1; number <= count; number++)); do
        if ! wait "${pids[number - 1]}" ||
            [[ $(sed -n "${number}p" expected-steps) != "$(cat "$number/failed")" ]] ||
            ! diff 0/result "$number/result" >&2; then
            echo "    step $number, $(sed -n "${number}p" expected-steps):" >&2
            cat "errors-$number" >&2
            failed=1
        fi
    done
    [[ -z $failed ]] || fail 'a rerun did not complete the release'
}

test_a_rerun_after_any_failed_step_completes_the_release() {
    assert_every_step_can_fail root_flow << 'STEPS'
git push HEAD:refs/heads/release/next
gh pr list
gh pr create
git push refs/tags/v0.2.0
gh release list
gh release create v0.2.0
gh release list
gh release edit v0.2.0
git push HEAD:refs/heads/develop
STEPS

    cat > expected << 'RESULT'
v0.2.0 tag on Merge pull request #1 from release/next
release v0.2.0 published latest
pull request 1 merged: chore(release): v0.2.0
branch develop
branch master
branch release/next
develop: Merge v0.2.0 back into develop
## 0.2.0 (date)

### Features

- add a (hash)
RESULT
    diff expected 0/result >&2 || fail 'the result is not as expected'
}

test_a_rerun_after_any_failed_step_completes_the_release_of_a_workspace() {
    assert_every_step_can_fail workspace_flow << 'STEPS'
git push HEAD:refs/heads/release/next
gh pr list
gh pr create
git push HEAD:refs/heads/release/next
gh pr list
gh PATCH repos/{owner}/{repo}/pulls/1
git push refs/tags/docs@1.0.1
gh release list
gh release create core@1.3.0
gh release create api@1.5.0
gh release create docs@1.0.1
git push HEAD:refs/heads/release/next
gh pr list
gh pr create
gh release list
gh release edit api@1.5.0
gh release edit docs@1.0.1
gh release edit core@1.3.0
git push HEAD:refs/heads/develop
gh pr list
gh pr close 2
STEPS

    cat > expected << 'RESULT'
api@1.5.0 tag on Merge pull request #1 from release/next
core@1.3.0 tag on Merge pull request #1 from release/next
docs@1.0.1 tag on Merge pull request #1 from release/next
release api@1.5.0 published
release core@1.3.0 published latest
release docs@1.0.1 published
pull request 1 merged: chore(release): 3 projects
pull request 2 closed: chore(release): 3 projects
branch develop
branch master
branch release/next
develop: Merge 3 releases back into develop
RESULT
    diff expected <(sed '/^## /,$d' 0/result) >&2 || fail 'the result is not as expected'
}

test_a_rerun_after_a_failed_rollback_publishes_the_rest() {
    create_workspace
    commit_file libs/core/a.txt 'feat: add a'
    propose
    merge_release merge
    fail_gh 'release edit api@1.5.0 --draft=false'
    fail_gh 'release edit core@1.3.0 --draft=true'

    run_action release.sh

    assert_failed 'cannot make core@1.3.0 a draft again'
    assert_equal $'release api@1.5.0 draft\nrelease core@1.3.0 published' "$(state | grep '^release ')"

    release

    assert_equal $'release api@1.5.0 published\nrelease core@1.3.0 published' "$(state | grep '^release ')"
    assert_nothing_left
}

run_tests
