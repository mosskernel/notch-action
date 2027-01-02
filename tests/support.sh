# shellcheck shell=bash
# Helpers for the tests of the actions. A test script sources this file, defines its
# test_* functions, and ends with run_tests, which runs each in its own subshell and folder.
#
# Git runs for real, against a bare repository at a file:// URL. GitHub is the fake
# tests/fakes/gh, whose state is in $FAKE_GITHUB.
#
# A test can use these variables:
#   repo        this repository
#   test_dir    the test's own folder, where it starts
#   remote      the bare repository
# The branch names are those of PRODUCTION_BRANCH, DEVELOPMENT_BRANCH and RELEASE_BRANCH.
# Export others before create_repository or create_workspace to test with those.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tests_dir=$(mktemp -d "${TMPDIR:-/tmp}/notch-action-test.XXXXXX")
trap 'rm -rf "$tests_dir"' EXIT

# --- Results -----------------------------------------------------------------

fail() {
    echo "    $1" >&2
    exit 1
}

# assert_equal <expected> <actual>
assert_equal() {
    [[ $1 == "$2" ]] || fail "expected '$1', got '$2'"
}

# Checks that the last run_action exited 0.
assert_succeeded() {
    [[ $exit_code == 0 ]] || fail "exited $exit_code: $(cat "$test_dir/stderr")"
}

# assert_failed <message>: checks that the last run_action exited 1 with this error annotation.
assert_failed() {
    [[ $exit_code == 1 ]] || fail "exited $exit_code, not 1: $(cat "$test_dir/stderr")"
    grep -qxF -- "::error::$1" "$test_dir/stderr" || fail "no error '$1' in: $(cat "$test_dir/stderr")"
}

# --- Repositories ------------------------------------------------------------

# Creates the remote and the clone `work`, with nothing committed.
create_remote() {
    git init --quiet --bare "$remote"
    git -C "$remote" symbolic-ref HEAD "refs/heads/$DEVELOPMENT_BRANCH"
    git clone --quiet "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" "$test_dir/work" 2> /dev/null

    cd "$test_dir/work"
    git symbolic-ref HEAD "refs/heads/$DEVELOPMENT_BRANCH"
    git config user.name 'A developer'
    git config user.email 'developer@example.com'
    cd "$test_dir"
}

# push_first_commit <tag>...: commits all files in `work`, and pushes both branches and the tags.
push_first_commit() {
    local tag
    cd "$test_dir/work"
    git add --all
    git commit --quiet -m 'chore: start'
    for tag in "$@"; do
        git tag -a "$tag" -m "$tag"
    done
    git push --quiet --tags origin "HEAD:$DEVELOPMENT_BRANCH" "HEAD:$PRODUCTION_BRANCH"
    git fetch --quiet origin
    cd "$test_dir"
}

# A repository with the root Project `example` 0.1.0, which has a Changelog.
create_repository() {
    create_remote
    cat > "$test_dir/work/notch.toml" << 'TOML'
[project]
name = "example"
version = "0.1.0"
TOML
    printf '# Changelog\n\n## 0.1.0 (2026-01-01)\n\n### Features\n\n- start\n\n' > "$test_dir/work/CHANGELOG.md"
    push_first_commit v0.1.0
}

# A Workspace without Changelogs, and with these Projects:
#   core  1.2.0  libs/core
#   api   1.4.0  services/my api  (bundles core)
#   docs  1.0.0  docs             (uses core)
create_workspace() {
    create_remote
    cd "$test_dir/work"
    mkdir -p libs/core 'services/my api' docs
    cat > notch-workspace.toml << 'TOML'
[workspace]
members = ["libs/core", "services/my api", "docs"]
TOML
    cat > libs/core/notch.toml << 'TOML'
[project]
name = "core"
version = "1.2.0"
tag = "core@{version}"
TOML
    cat > 'services/my api/notch.toml' << 'TOML'
[project]
name = "api"
version = "1.4.0"
tag = "api@{version}"

[project.bundles]
core = "1.2.0"
TOML
    cat > docs/notch.toml << 'TOML'
[project]
name = "docs"
version = "1.0.0"
tag = "docs@{version}"

[project.uses]
core = "1"
TOML
    push_first_commit core@1.2.0 api@1.4.0 docs@1.0.0
}

# Puts `work` on the development branch, as it is on the remote.
update_work() {
    git -C "$test_dir/work" fetch --quiet --tags origin
    git -C "$test_dir/work" checkout --quiet --force -B "$DEVELOPMENT_BRANCH" "origin/$DEVELOPMENT_BRANCH"
}

# commit_file <path> <message>: adds a line with the message to that file on the
# development branch, and pushes it.
commit_file() {
    update_work
    cd "$test_dir/work"
    mkdir -p "$(dirname "$1")"
    printf '%s\n' "$2" >> "$1"
    git add -- "$1"
    git commit --quiet -m "$2"
    git push --quiet origin "HEAD:$DEVELOPMENT_BRANCH"
    cd "$test_dir"
}

# mark_main <folder>: adds `main = true` below `version` in that folder's notch.toml on
# the development branch, and pushes it.
mark_main() {
    local project_file=$1/notch.toml
    update_work
    cd "$test_dir/work"
    awk '{ print } /^version = / { print "main = true" }' "$project_file" > "$test_dir/file.new"
    mv "$test_dir/file.new" "$project_file"
    git add -- "$project_file"
    git commit --quiet -m 'chore: mark the main project'
    git push --quiet origin "HEAD:$DEVELOPMENT_BRANCH"
    cd "$test_dir"
}

# write_release <folder> <name> <version> <released>: writes the Version, those of the
# released projects it bundles, and its Changelog section, which is:
#   ## <version> (2026-01-02)
#
#   ### Features
#
#   - change <name>
write_release() {
    local project_file=$1/notch.toml changelog=$1/CHANGELOG.md sections='' edits
    edits=$(jq -r '.[] | "/^\\[project.bundles\\]/,/^\\[/s/^\(.name) = .*/\(.name) = \"\(.version)\"/"' <<< "$4")
    sed -e "s/^version = .*/version = \"$3\"/" -e "$edits" "$project_file" > "$test_dir/file.new"
    mv "$test_dir/file.new" "$project_file"

    [[ ! -f $changelog ]] || sections=$(sed -n '/^## /,$p' "$changelog")
    {
        printf '# Changelog\n\n## %s (2026-01-02)\n\n### Features\n\n- change %s\n\n' "$3" "$2"
        [[ -z $sections ]] || printf '%s\n\n' "$sections"
    } > "$test_dir/file.new"
    mv "$test_dir/file.new" "$changelog"
}

# push_release <released>: pushes the release branch as release-pr would: the development
# branch plus a release commit for these released projects.
push_release() {
    local released=$1 folder name version
    update_work
    cd "$test_dir/work"
    git checkout --quiet --detach
    while IFS=$'\t' read -r folder name version; do
        write_release "$folder" "$name" "$version" "$released"
    done < <(jq -r '.[] | [.folder, .name, .version] | @tsv' <<< "$released")
    (
        # shellcheck source=../scripts/release-commit.sh
        source "$repo/scripts/release-commit.sh"
        release_commit_message "$released"
    ) > "$test_dir/message"
    git add --all
    git commit --quiet -F "$test_dir/message"
    git push --quiet --force origin "HEAD:refs/heads/$RELEASE_BRANCH"
    cd "$test_dir"
    update_work
}

# merge_release <merge|squash|rebase>: merges the release branch into the production branch
# as GitHub does, marks its pull request in the fake as merged, and writes the event file.
merge_release() {
    local method=$1 head merge_commit number
    update_work
    cd "$test_dir/work"
    head=$(git rev-parse "origin/$RELEASE_BRANCH")
    number=$(jq --arg head "$RELEASE_BRANCH" --arg base "$PRODUCTION_BRANCH" 'map(select(
        .head == $head and .base == $base and .state == "open" and (.isCrossRepository | not)
    ).number) | first // 1' "$FAKE_GITHUB/pull-requests.json")

    # GitHub makes new commits, also where git could fast-forward.
    export GIT_COMMITTER_NAME=GitHub GIT_COMMITTER_EMAIL=noreply@github.com
    case $method in
        merge)
            git checkout --quiet --detach "origin/$PRODUCTION_BRANCH"
            git merge --quiet --no-ff -m "Merge pull request #$number from $RELEASE_BRANCH" "$head"
            ;;
        squash)
            git checkout --quiet --detach "origin/$PRODUCTION_BRANCH"
            git merge --quiet --squash "$head" > /dev/null
            git log -1 --format=%B "$head" | git commit --quiet -F -
            ;;
        rebase)
            git checkout --quiet --detach "$head"
            git rebase --quiet --force-rebase "origin/$PRODUCTION_BRANCH"
            ;;
        *) fail "no merge method $method" ;;
    esac
    unset GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
    merge_commit=$(git rev-parse HEAD)
    git push --quiet origin "HEAD:$PRODUCTION_BRANCH"
    cd "$test_dir"
    update_work

    jq --argjson number "$number" 'map(if .number == $number then .state = "merged" else . end)' \
        "$FAKE_GITHUB/pull-requests.json" > "$test_dir/file.new"
    mv "$test_dir/file.new" "$FAKE_GITHUB/pull-requests.json"

    jq -n --argjson number "$number" --arg merge_commit "$merge_commit" --arg head "$head" \
        --arg head_ref "$RELEASE_BRANCH" --arg base_ref "$PRODUCTION_BRANCH" --arg repository "$GITHUB_REPOSITORY" '{
            action: "closed",
            $number,
            pull_request: {
                $number,
                state: "closed",
                merged: true,
                merge_commit_sha: $merge_commit,
                head: {ref: $head_ref, sha: $head, repo: {full_name: $repository}},
                base: {ref: $base_ref, repo: {full_name: $repository}}
            },
            repository: {full_name: $repository}
        }' > "$GITHUB_EVENT_PATH"
}

# write_event <jq filter> [<jq option>...]: changes the event file of merge_release.
write_event() {
    jq "$@" "$GITHUB_EVENT_PATH" > "$test_dir/file.new"
    mv "$test_dir/file.new" "$GITHUB_EVENT_PATH"
}

# race_pushes <count>: for that many pushes to the development branch, someone else's
# commit lands first, so the push fails. Each adds a file raced-<n>, with n counting down
# from <count> to 1. Call it right before run_action: it counts pushes of helpers too.
race_pushes() {
    echo "$1" > "$remote/races"
    # Git runs this in the remote after receiving the commits, before it moves the branch.
    cat > "$remote/hooks/update" << HOOK
#!/usr/bin/env bash
set -euo pipefail
[[ \$1 == 'refs/heads/$DEVELOPMENT_BRANCH' ]] || exit 0

HOOK
    cat >> "$remote/hooks/update" << 'HOOK'
left=$(cat races)
[[ $left -gt 0 ]] || exit 0

echo $((left - 1)) > races

export GIT_INDEX_FILE=$PWD/race-index
export GIT_AUTHOR_NAME='Someone else' GIT_AUTHOR_EMAIL=else@example.com
export GIT_COMMITTER_NAME='Someone else' GIT_COMMITTER_EMAIL=else@example.com
parent=$(git rev-parse "$1")
file=$(echo "$left" | git hash-object -w --stdin)
git read-tree "$parent"
git update-index --add --cacheinfo "100644,$file,raced-$left"
tree=$(git write-tree)
commit=$(git commit-tree "$tree" -p "$parent" -m 'docs: win the race')
git update-ref "$1" "$commit" "$parent"
HOOK
    chmod +x "$remote/hooks/update"
}

# --- Actions -----------------------------------------------------------------

# run_action <script>: runs scripts/<script>, such as release-pr.sh, with the variables its
# action.yml gives it. It keeps the exit code in `exit_code`, and stdout, stderr and the
# outputs in files of $test_dir with those names. DRAFT and PROJECTS are `false` and `[]`;
# give others like this: DRAFT=true run_action release.sh
run_action() {
    : > "$GITHUB_OUTPUT"
    exit_code=0
    (
        case $1 in
            release-pr.sh) unset DRAFT PROJECTS ;;
            release.sh) unset PROJECTS ;;
            publish.sh) unset DRAFT RELEASE_BRANCH ;;
            *) fail "no action runs $1" ;;
        esac
        "$repo/scripts/$1"
    ) > "$test_dir/stdout" 2> "$test_dir/stderr" < /dev/null || exit_code=$?
}

# output <name>: prints that output of the last run_action, and fails when it has none.
output() {
    grep -q "^$1=" "$GITHUB_OUTPUT" || fail "no output $1"

    sed -n "s/^$1=//p" "$GITHUB_OUTPUT" | tail -n 1
}

# --- notch and gh ------------------------------------------------------------

# Puts a notch on the PATH that fails and leaves a mark. A test with that mark fails.
forbid_notch() {
    mkdir -p "$test_dir/forbidden"
    cat > "$test_dir/forbidden/notch" << MARK
#!/bin/sh
echo "notch \$*" >> '$test_dir/notch-was-run'
echo 'notch must not run here' >&2
exit 1
MARK
    chmod +x "$test_dir/forbidden/notch"
    export PATH="$test_dir/forbidden:$PATH"
}

# Ends the test script when the notch on the PATH doesn't know --json. Call it at the top of the
# script, outside the tests.
require_json_notch() {
    local code=0
    # In an empty folder a notch that knows --json fails on the missing Project file.
    mkdir "$tests_dir/empty"
    (cd "$tests_dir/empty" && notch version --dry-run --json) > /dev/null 2>&1 || code=$?
    [[ $code != 127 ]] || fail "these tests need notch on the PATH; run make dev-setup"
    [[ $code != 2 ]] ||
        fail "these tests need a notch with 'notch version --json', not $(notch --version); run make dev-setup"
}

# Ends the test script when the notch on the PATH doesn't know `main`. Call it at the top of the
# script, outside the tests.
require_main_notch() {
    local code=0
    mkdir "$tests_dir/main-check"
    cat > "$tests_dir/main-check/notch.toml" << 'TOML'
[project]
name = "example"
version = "0.1.0"
main = true
TOML
    (cd "$tests_dir/main-check" && notch project) > /dev/null 2>&1 || code=$?
    [[ $code != 127 ]] || fail "these tests need notch on the PATH; run make dev-setup"
    [[ $code == 0 ]] ||
        fail "these tests need a notch that knows 'main', not $(notch --version); run make dev-setup"
}

# fail_gh <pattern>: makes the first gh call that holds the pattern fail, once. It is matched
# against the arguments joined by spaces: fail_gh 'release edit core@* --draft=false'.
fail_gh() {
    printf '%s\n' "$1" >> "$FAKE_GITHUB/failures"
}

# fail_gh_late <pattern>: the same, but GitHub has done what the call asked, as when its answer
# gets lost.
fail_gh_late() {
    printf '%s\n' "$1" >> "$FAKE_GITHUB/late-failures"
}

# --- Runner ------------------------------------------------------------------

# set_up <folder>: enters the test's folder, with an empty GitHub and the variables that GitHub
# and the action files set.
set_up() {
    test_dir=$1
    exit_code=
    mkdir -p "$test_dir/home" "$test_dir/github" "$test_dir/runner-temp" "$test_dir/server/octo"
    cd "$test_dir"

    # The caller's git settings, or those of a git hook, must not reach the tests.
    local variable
    while IFS= read -r variable; do
        unset "$variable"
    done < <(env | sed -n 's/^\(GIT_[A-Z0-9_]*\)=.*/\1/p')
    unset XDG_CONFIG_HOME GH_REPO GH_HOST GITHUB_TOKEN
    export HOME=$test_dir/home GIT_CONFIG_NOSYSTEM=1

    export GITHUB_SERVER_URL=file://$test_dir/server GITHUB_REPOSITORY=octo/example
    export GITHUB_EVENT_PATH=$test_dir/event.json GITHUB_OUTPUT=$test_dir/outputs
    export RUNNER_TEMP=$test_dir/runner-temp
    export GH_TOKEN=test-token
    export PRODUCTION_BRANCH=master DEVELOPMENT_BRANCH=develop RELEASE_BRANCH=release/next
    export DRAFT=false PROJECTS='[]'
    remote=$test_dir/server/$GITHUB_REPOSITORY

    export FAKE_GITHUB=$test_dir/github PATH="$repo/tests/fakes:$PATH"
    echo '[]' > "$FAKE_GITHUB/pull-requests.json"
    echo '[]' > "$FAKE_GITHUB/releases.json"
}

# Runs every function named test_*, and returns 1 when one fails.
run_tests() {
    local test status passed=0 failed=0
    # Not on stdin, which the tests could read from.
    while IFS= read -r test <&3; do
        # Not in an `if`, which would turn off `set -e` inside the test.
        set +e
        (
            set -e
            mkdir "$tests_dir/$test"
            set_up "$tests_dir/$test"
            "$test"
            [[ ! -e $test_dir/notch-was-run ]] || fail "it ran $(cat "$test_dir/notch-was-run")"
        )
        status=$?
        set -e

        if [[ $status == 0 ]]; then
            echo "ok   $test"
            passed=$((passed + 1))
        else
            echo "FAIL $test"
            failed=$((failed + 1))
        fi
    done 3< <(declare -F | sed -n 's/^declare -f \(test_.*\)$/\1/p')

    echo "$passed passed, $failed failed"
    [[ $failed == 0 ]]
}
