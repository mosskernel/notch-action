# shellcheck shell=bash
# What the actions share: errors, outputs, the clone they work in, and GitHub releases.
# Source this file; it only defines functions.
#
# open_repository reads GH_TOKEN, GITHUB_SERVER_URL, GITHUB_REPOSITORY and RUNNER_TEMP, and
# sets GH_REPO. It adds to the GIT_CONFIG_COUNT that the caller may have set. set_output reads
# GITHUB_OUTPUT. list_releases runs gh, which reads GH_TOKEN and GH_REPO.

# Prints the message on stderr as a GitHub error annotation.
report_error() {
    local message=$1
    message=${message//%/%25}
    message=${message//$'\r'/%0D}
    message=${message//$'\n'/%0A}

    printf '::error::%s\n' "$message" >&2
}

fail() {
    report_error "$1"
    exit 1
}

# set_output <name> <value>: the value must be one line.
set_output() {
    printf '%s=%s\n' "$1" "$2" >> "$GITHUB_OUTPUT"
}

# add_git_setting <key> <value>: gives a setting to every git command from here on,
# without writing it to disk.
add_git_setting() {
    local index=${GIT_CONFIG_COUNT:-0}

    export "GIT_CONFIG_KEY_$index=$1" "GIT_CONFIG_VALUE_$index=$2"
    export GIT_CONFIG_COUNT=$((index + 1))
}

# open_repository <ref>: enters a new full clone of the repository, with all tags, and
# checks out the ref detached. Commits and tags are made by GitHub's bot, and gh works on
# this repository.
#
# Sets temp_dir to the folder that holds the clone, for files that must stay outside it.
# An EXIT trap removes it, so don't set another, and don't call this in a subshell.
open_repository() {
    local ref=$1 url=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY credentials
    temp_dir=$(mktemp -d "$RUNNER_TEMP/notch-action.XXXXXX") || fail "cannot create a folder in $RUNNER_TEMP"
    trap 'rm -rf "$temp_dir"' EXIT

    # GitHub masks the token in logs by itself, but not its encoded form.
    credentials=$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\r\n')
    echo "::add-mask::$credentials"
    add_git_setting "http.$GITHUB_SERVER_URL/.extraheader" "AUTHORIZATION: basic $credentials"
    export GH_REPO=$GITHUB_REPOSITORY

    git clone --quiet --no-checkout "$url" "$temp_dir/repository" || fail "cannot clone $url"
    cd "$temp_dir/repository" || fail "cannot enter $temp_dir/repository"
    git checkout --quiet --detach "$ref" -- || fail "cannot check out $ref"

    git config user.name 'github-actions[bot]'
    git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
}

# Whether the current folder is the root of a Workspace.
is_workspace() {
    [[ -f notch-workspace.toml ]]
}

# Prints the repository's GitHub releases, drafts included, as a JSON array of
# {tagName, isDraft, isPrerelease, isLatest}.
list_releases() {
    gh release list --limit 1000 --json tagName,isDraft,isPrerelease,isLatest
}

# is_prerelease <version>: whether it has a prerelease part. Build metadata, after a +, may
# hold a - too.
is_prerelease() {
    [[ ${1%%+*} == *-* ]]
}
