# shellcheck shell=bash
# The body of the release pull request. Source this file after common.sh and changelog.sh;
# it only defines functions.
#
# pull_request_body reads RELEASE_BRANCH, and what changelog_link reads.

# notch_warnings <notch's stderr file>: prints the warnings as lines of a Markdown quote,
# without `notch: ` and `warning: `. The second line of a missing tag warning has no
# `warning: ` of its own.
notch_warnings() {
    # In the C locale, BSD sed accepts bytes that aren't valid UTF-8.
    LC_ALL=C sed -nE \
        "s/^notch: ([a-z0-9][a-z0-9_-]*: )?(warning: |(if .* is this project's tag, ))/> \1\3/p" "$1"
}

# changelog_links <document file>: prints the link of each Project, one per line.
changelog_links() {
    local folder
    jq -r '.projects[].folder' "$1" | while IFS= read -r folder; do
        changelog_link "$folder" "$RELEASE_BRANCH" || return
    done
}

# pull_request_body <document file> <notch's stderr file>: prints the body, for the
# repository in the current folder. When it is longer than GitHub allows, links replace
# Changelog sections, from the last one up, until it fits.
pull_request_body() {
    local document=$1 notices=$2 warnings links workspace=false
    warnings=$(notch_warnings "$notices") || return
    links=$(changelog_links "$document") || return
    ! is_workspace || workspace=true

    # jq's length counts characters, as GitHub does. A Changelog section ends with a blank line.
    # shellcheck disable=SC2016 # These are variables of jq.
    jq -j --arg warnings "$warnings" --arg links "$links" --argjson workspace "$workspace" '
        def warning_block:
            if $warnings == "" then "" else "> [!WARNING]\n\($warnings)\n\n" end;

        def table:
            "| Project | Version |\n|---------|---------|\n"
            + (map("| \(.name + "       "[(.name | length):]) | \(.previous_version) → \(.version) |\n") | add)
            + "\n";

        def section($link):
            (.changelog | split("\n")) as $lines
            | (if $workspace then "## \(.name) \(.version)" else $lines[0] end) + "\n"
            + (if $link then "\n\($link)\n\n" else $lines[1:] | join("\n") end);

        # The body with links for the Projects from index $kept on.
        def body($kept):
            warning_block
            + (if $workspace then table else "" end)
            + ([to_entries[] | .key as $index
                | .value | section(if $index < $kept then null else ($links | split("\n"))[$index] end)] | add);

        .projects
        | first(range(length; -1; -1) as $kept | body($kept) | select($kept == 0 or length <= 65536))
    ' "$document"
}
