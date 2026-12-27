#!/usr/bin/env bash
# Tests scripts/changelog.sh.
set -euo pipefail

source "$(dirname "$0")/support.sh"
source "$(dirname "$0")/../scripts/changelog.sh"

# assert_link <folder> <ref> <path in the URL>
assert_link() {
    GITHUB_SERVER_URL=https://github.com
    assert_equal "[CHANGELOG.md](https://github.com/octo/example/blob/$3)" "$(changelog_link "$1" "$2")"
}

test_the_link_of_a_member_has_its_folder() {
    assert_link libs/core release/next release/next/libs/core/CHANGELOG.md
}

test_the_link_of_a_root_project_has_no_folder() {
    assert_link . v1.0.0 v1.0.0/CHANGELOG.md
}

test_each_segment_of_the_link_is_encoded() {
    assert_link 'services/my api/é#?%' 'my api@1.0.0+b' \
        'my%20api%401.0.0%2Bb/services/my%20api/%C3%A9%23%3F%25/CHANGELOG.md'
}

test_characters_are_counted_and_not_bytes() {
    assert_equal 0 "$(printf '' | character_count)"
    assert_equal 4 "$(printf 'aé→\n' | character_count)"
    assert_equal 1 "$(printf '🚀' | character_count)"
}

# The x moves the characters, so that they don't line up with any read buffer.
test_a_long_line_of_multi_byte_characters_is_counted() {
    {
        printf 'x'
        printf 'é%.0s' {1..65535}
    } > text

    assert_equal 65536 "$(character_count < text)"
    # Release notes reach it through a pipe.
    assert_equal 65536 "$(cat text | character_count)"
}

run_tests
