# shellcheck shell=bash
# The two steps of publish, which release also does without a draft. Source this file after
# common.sh; it only defines functions.

# publish_releases <released projects>: publishes their draft GitHub releases, all or none.
# Those that are published already stay as they are. The current folder must hold the
# released files.
publish_releases() {
    local released=$1 releases tag version is_draft latest draft
    local drafts=() published=()
    releases=$(list_releases) || fail "cannot list the GitHub releases"

    # Check every Project before the first change.
    while IFS=$'\t' read -r tag version; do
        is_draft=$(jq -r --arg tag "$tag" \
            'map(select(.tagName == $tag)) | if length == 0 then "missing" else all(.[]; .isDraft) end' <<< "$releases")
        [[ $is_draft != missing ]] || fail "no GitHub release for $tag; run release again"
        [[ $is_draft == true ]] || continue

        latest=--latest=false
        is_workspace || is_prerelease "$version" || latest=--latest
        drafts+=("$tag $latest")
    done < <(jq -r '.[] | [.tag, .version] | @tsv' <<< "$released")

    [[ ${#drafts[@]} -gt 0 ]] || return 0

    for draft in "${drafts[@]}"; do
        # A tag holds no spaces.
        tag=${draft% *}
        if ! gh release edit "$tag" --draft=false "${draft##* }"; then
            report_error "cannot publish the GitHub release $tag"
            # Bash 3.2 refuses to expand an empty array.
            [[ ${#published[@]} == 0 ]] || make_drafts_again "${published[@]}"
            exit 1
        fi

        published+=("$tag")
    done
}

# make_drafts_again <tag>...: reports each GitHub release that stays published.
make_drafts_again() {
    local tag
    for tag in "$@"; do
        gh release edit "$tag" --draft=true || report_error "cannot make $tag a draft again"
    done
}

# merge_back <released projects>: merges the production branch into the development branch.
# Stub.
merge_back() {
    :
}
