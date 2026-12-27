# shellcheck shell=bash
# Links to Changelogs, and the length of texts that GitHub limits. Source this file; it only
# defines functions.
#
# changelog_link reads GITHUB_SERVER_URL and GITHUB_REPOSITORY.

# changelog_link <folder> <ref>: prints a Markdown link to the CHANGELOG.md of the Project in
# that folder, at a branch or tag.
changelog_link() {
    local path
    path=$(jq -nr --arg folder "$1" --arg ref "$2" '
        [$ref, ($folder | select(. != ".")), "CHANGELOG.md"]
        | map(split("/")[] | @uri) | join("/")') || return

    echo "[CHANGELOG.md]($GITHUB_SERVER_URL/$GITHUB_REPOSITORY/blob/$path)"
}

# Prints the number of characters, not bytes, of stdin. GitHub's limits count those.
character_count() {
    # Not `jq -Rs length`: jq 1.7, on GitHub's runners, reads long lines in parts and counts a
    # character that is split between two parts more than once.
    # shellcheck disable=SC2016 # This is a variable of jq.
    jq -n --rawfile text /dev/stdin '$text | length'
}
