# shellcheck shell=bash
# The two steps of publish, which release also does without a draft. Source this file after
# common.sh; it only defines functions.
#
# merge_back reads PRODUCTION_BRANCH and DEVELOPMENT_BRANCH. publish_releases runs gh, which reads
# GH_TOKEN and GH_REPO.

# publish_releases <released projects>: publishes their draft GitHub releases, all or none,
# with the Main Project last. A release becomes the latest when its Version isn't a
# prerelease and either the repository isn't a Workspace or the Project has `main: true`.
# Those that are published already stay as they are. The current folder must hold the
# released files.
publish_releases() {
    local released=$1 releases tag version is_main is_draft latest tag_and_mark
    local drafts=() tried=()
    releases=$(list_releases) || fail "cannot list the GitHub releases"

    # Check every Project before the first change.
    while IFS=$'\t' read -r tag version is_main; do
        is_draft=$(jq -r --arg tag "$tag" \
            'map(select(.tagName == $tag)) | if length == 0 then "missing" else all(.[]; .isDraft) end' <<< "$releases")
        [[ $is_draft != missing ]] || fail "no GitHub release for $tag; run release again"
        [[ $is_draft == true ]] || continue

        latest=--latest=false
        if ! is_prerelease "$version" && { ! is_workspace || [[ $is_main == true ]]; }; then
            latest=--latest
        fi
        drafts+=("$tag $latest")
    done < <(jq -r 'sort_by(.main == true)[] | [.tag, .version, (.main == true)] | @tsv' <<< "$released")

    [[ ${#drafts[@]} -gt 0 ]] || return 0

    for tag_and_mark in "${drafts[@]}"; do
        # A tag holds no spaces.
        tag=${tag_and_mark% *}
        tried+=("$tag")
        if ! gh release edit "$tag" --draft=false "${tag_and_mark##* }"; then
            report_error "cannot publish the GitHub release $tag"
            # With this tag too: GitHub may have published it although gh failed, as after a timeout.
            make_drafts_again "${tried[@]}"
            exit 1
        fi
    done
}

# make_drafts_again <tag>...: reports each GitHub release that may have stayed published.
make_drafts_again() {
    local tag
    for tag in "$@"; do
        gh release edit "$tag" --draft=true || report_error "cannot make $tag a draft again"
    done
}

# merge_back <released projects>: merges the production branch into the development branch,
# unless that has been done. It checks out other files in the current folder.
merge_back() {
    local message files
    message=$(jq -r --arg branch "$DEVELOPMENT_BRANCH" '
        "Merge \(if length == 1 then .[0].tag else "\(length) releases" end) back into \($branch)"' <<< "$1")

    # When someone else pushes first, the push fails. Three more tries follow the first.
    for _ in 1 2 3 4; do
        git fetch --quiet origin || fail "cannot fetch the branches"
        ! git merge-base --is-ancestor "origin/$PRODUCTION_BRANCH" "origin/$DEVELOPMENT_BRANCH" || return 0

        git checkout --quiet --force --detach "origin/$DEVELOPMENT_BRANCH" -- ||
            fail "cannot check out $DEVELOPMENT_BRANCH"
        if ! git merge --quiet --no-ff -m "$message" "origin/$PRODUCTION_BRANCH"; then
            files=$(git -c core.quotePath=false diff --name-only --diff-filter=U | jq -Rrn '[inputs] | join(", ")')
            fail "cannot merge $PRODUCTION_BRANCH into $DEVELOPMENT_BRANCH${files:+: conflicts in $files}"
        fi

        ! git push --quiet origin "HEAD:refs/heads/$DEVELOPMENT_BRANCH" || return 0
    done

    fail "cannot push the merge of $PRODUCTION_BRANCH into $DEVELOPMENT_BRANCH"
}
