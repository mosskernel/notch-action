#!/usr/bin/env bash
# Tags the Versions of a merged release pull request, and creates their GitHub releases.
#
# GH_TOKEN, PRODUCTION_BRANCH, DEVELOPMENT_BRANCH, RELEASE_BRANCH and DRAFT are the inputs of
# release/action.yml. It also reads what GitHub sets: GITHUB_SERVER_URL,
# GITHUB_REPOSITORY, GITHUB_EVENT_PATH, GITHUB_OUTPUT and RUNNER_TEMP.
set -euo pipefail

source "$(dirname "$0")/common.sh"
source "$(dirname "$0")/release-commit.sh"
source "$(dirname "$0")/changelog.sh"
source "$(dirname "$0")/publishing.sh"

# GitHub refuses longer release notes.
notes_limit=125000

# Prints the head commit and the merge commit of the event's pull request, and fails when it
# isn't a merged release pull request.
read_event() {
    # The head repository is null when a fork was deleted.
    jq -er --arg head "$RELEASE_BRANCH" --arg base "$PRODUCTION_BRANCH" --arg repository "$GITHUB_REPOSITORY" '
        select(.action == "closed") | .pull_request
        | select(.merged == true and .head.ref == $head and .base.ref == $base
            and .head.repo.full_name == $repository)
        | "\(.head.sha) \(.merge_commit_sha)"' "$GITHUB_EVENT_PATH" ||
        fail "release must run when a pull request from $RELEASE_BRANCH merges into $PRODUCTION_BRANCH"
}

# check_merge_commit <head>: checks that HEAD merges that commit into one other.
check_merge_commit() {
    local parents
    parents=$(git rev-list --parents --max-count 1 HEAD)

    # The commit itself, and its parents.
    [[ $parents == *' '*" $1" && $parents != *' '*' '*' '* ]] ||
        fail "the release pull request must be merged with a merge commit"
}

# Prints the released projects of the newest release commit that HEAD merged. Earlier
# releases are in its first parent.
find_released_projects() {
    local commits commit code
    commits=$(git rev-list --first-parent 'HEAD^1..HEAD^2')

    while IFS= read -r commit; do
        [[ -n $commit ]] || break

        code=0
        read_release_commit "$commit" || code=$?
        [[ $code != 0 ]] || return 0
        [[ $code == 1 ]] || break
    done <<< "$commits"

    fail "the release pull request has no release commit made by release-pr"
}

# create_tags <released projects>: tags HEAD with each Version tag that doesn't exist yet, and
# pushes those all at once.
create_tags() {
    local tags tag names='' refs=()
    tags=$(jq -r '.[].tag' <<< "$1")

    while IFS= read -r tag; do
        if git show-ref --verify --quiet "refs/tags/$tag"; then
            [[ $(git rev-parse "refs/tags/$tag^{}") == "$(git rev-parse HEAD)" ]] ||
                fail "$tag already marks another commit"
        else
            refs+=("refs/tags/$tag")
            names+="${names:+, }$tag"
        fi
    done <<< "$tags"
    [[ ${#refs[@]} -gt 0 ]] || return 0

    for tag in "${refs[@]#refs/tags/}"; do
        git tag -a "$tag" -m "$tag" || fail "cannot create the tag $tag"
    done
    git push --quiet --atomic origin "${refs[@]}" || fail "cannot push the tags $names"
}

# changelog_section <file> <version>: prints that Version's section, heading included, or
# nothing when there is none.
changelog_section() {
    [[ -f $1 ]] || return 0

    # The added "" makes awk compare text, not numbers.
    awk -v version="$2" '
        { sub(/\r$/, "") }
        /^## / { if (found) exit; found = ($2 "" == version "") }
        found' "$1"
}

# release_notes <folder> <version> <tag>
release_notes() {
    local section length
    section=$(changelog_section "./$1/CHANGELOG.md" "$2")
    length=$(printf '%s' "$section" | character_count)

    if [[ -n $section && $length -le $notes_limit ]]; then
        printf '%s' "$section"
    else
        changelog_link "$1" "$3"
    fi
}

# create_drafts <released projects>: creates a draft GitHub release for each tag without a
# GitHub release.
create_drafts() {
    local releases missing project folder version tag options
    releases=$(list_releases) || fail "cannot list the GitHub releases"
    # The list can be too long for an argument.
    missing=$(jq -c --argjson released "$1" \
        'map(.tagName) as $tags | $released[] | select(.tag | IN($tags[]) | not)' <<< "$releases")
    [[ -n $missing ]] || return 0

    while IFS= read -r project; do
        folder=$(jq -r .folder <<< "$project")
        version=$(jq -r .version <<< "$project")
        tag=$(jq -r .tag <<< "$project")
        release_notes "$folder" "$version" "$tag" > "$temp_dir/notes.md"

        options=(--draft --verify-tag --title "$tag" --notes-file "$temp_dir/notes.md")
        ! is_prerelease "$version" || options+=(--prerelease)
        gh release create "$tag" "${options[@]}" < /dev/null || fail "cannot create a GitHub release for $tag"
    done <<< "$missing"
}

main() {
    local commits released
    commits=$(read_event)

    open_repository "${commits#* }"
    check_merge_commit "${commits% *}"

    released=$(find_released_projects)
    set_output projects "$released"

    create_tags "$released"
    create_drafts "$released"
    [[ $DRAFT != true ]] || return 0

    publish_releases "$released"
    merge_back "$released"
}

main
