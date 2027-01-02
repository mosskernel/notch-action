# shellcheck shell=bash
# The released projects, and the release commit that records them in its Notch-Release
# trailer. Source this file; it only defines functions.
#
# Released projects are a JSON array on one line, in Member order:
#   [{"name","folder","previous_version","version","bump","tag","main"}]
# `main` is absent in the trailer of an older release-pr.

# released_projects <document file>: prints the released projects of the document that
# `notch version --json` printed.
released_projects() {
    jq -c '[.projects[] | {name, folder, previous_version, version, bump, tag, main: (.main // false)}]' "$1"
}

# release_commit_message <released projects>
release_commit_message() {
    jq -r '
        if length == 1
        then "chore(release): \(.[0].tag)\n"
        else "chore(release): \(length) projects\n\n" + (map("- \(.tag)\n") | add)
        end + "\nNotch-Release: \(tojson)"' <<< "$1"
}

# read_release_commit <commit>: prints the released projects in its trailer. Returns 1 when
# it has no such trailer, and 2 when the trailer can't be read.
read_release_commit() {
    local trailer
    # The x keeps the newline of an empty trailer, which $( ) would remove.
    trailer=$(git log -1 --format='%(trailers:key=Notch-Release,valueonly)x' "$1") || return
    [[ $trailer != x ]] || return 1

    # Slurped, so that a second trailer doesn't pass as part of the first.
    jq -ces '
        select(length == 1) | .[0]
        | select(type == "array" and length > 0 and all(.[];
            type == "object" and all(.name, .folder, .version, .tag; type == "string")))' \
        <<< "${trailer%x}" 2> /dev/null || return 2
}
