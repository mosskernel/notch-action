#!/usr/bin/env bash
# Tests scripts/pull-request-body.sh, with documents like those of `notch version --json`.
set -euo pipefail

# Before support.sh, whose `fail` the tests use.
source "$(dirname "$0")/../scripts/common.sh"
source "$(dirname "$0")/support.sh"
source "$(dirname "$0")/../scripts/changelog.sh"
source "$(dirname "$0")/../scripts/pull-request-body.sh"

max_characters=65536

# write_document <project>...: writes the document of notch. A Project is
# <name>|<folder>|<previous Version>|<Version>|<text below the heading>.
write_document() {
    # shellcheck disable=SC2016 # These are variables of jq.
    printf '%s\0' "$@" | jq -Rsc '{projects: [split("\u0000")[:-1][] | split("|")
        | {name: .[0], folder: .[1], previous_version: .[2], version: .[3], bump: "minor",
            tag: "\(.[0])@\(.[3])", changelog: "## \(.[3]) (2026-01-02)\n\n\(.[4])\n\n",
            commits: [], bundles: [], release_commit: null, tagged: false}]}' > document
}

# add_characters <count>: adds that many to the last Project's section, each of three bytes.
add_characters() {
    # shellcheck disable=SC2016 # These are variables of jq.
    jq -c --argjson count "$1" '.projects[-1].changelog |= (rtrimstr("\n\n") + "→" * $count + "\n\n")' \
        document > document.new
    mv document.new document
}

# Prints the body in the file `body`, for the document and the lines in `notices`.
write_body() {
    [[ -f notices ]] || : > notices

    pull_request_body document notices > body
}

# Adds to the last section until the body has exactly <count> characters.
fill_body() {
    write_body
    add_characters $(($1 - $(character_count < body)))
}

# Compares the body with stdin, to the byte.
assert_body() {
    cat > expected
    write_body

    diff expected body >&2 || fail 'the body is not as expected'
}

in_workspace() {
    : > notch-workspace.toml
}

test_the_body_of_a_root_project_is_its_section() {
    write_document 'example|.|0.1.0|0.2.0|- add é "quotes" and \n'
    jq -j '.projects[0].changelog' document > section

    assert_body < section
}

test_the_body_of_a_workspace_has_a_table_and_sections_in_member_order() {
    in_workspace
    write_document \
        $'core|libs/core|1.2.0|1.3.0|### Features\n\n- stream step output (a1b2c3d)' \
        $'api|services/my api|1.4.0|1.5.0|### Bundled projects\n\n- core 1.2.0 -> 1.3.0'

    assert_body << 'BODY'
| Project | Version |
|---------|---------|
| core    | 1.2.0 → 1.3.0 |
| api     | 1.4.0 → 1.5.0 |

## core 1.3.0

### Features

- stream step output (a1b2c3d)

## api 1.5.0

### Bundled projects

- core 1.2.0 -> 1.3.0

BODY
}

test_one_project_of_a_workspace_has_the_table_too() {
    in_workspace
    write_document 'a-long-name|libs/core|1.2.0|1.3.0|- change'

    assert_body << 'BODY'
| Project | Version |
|---------|---------|
| a-long-name | 1.2.0 → 1.3.0 |

## a-long-name 1.3.0

- change

BODY
}

test_warnings_come_first_and_other_notices_stay_out() {
    in_workspace
    write_document 'core|libs/core|1.2.0|2.0.0|- change'
    cat > notices << 'NOTICES'
notch: core: warning: no tag core@1.2.0, but v1.2.0 exists; counting every commit
notch: core: if v1.2.0 is this project's tag, create the missing one first: git tag core@1.2.0 "v1.2.0^{commit}"
notch: core: skipping 1a2b3c4: not a Conventional Commit: warning: hot
notch: api: bundles core 1.2.0 -> 2.0.0
notch: api: warning: records types 3.0.0, but types is at 2.0.0
notch: docs: no releasable commits since docs@1.0.0
notch: warning: docs uses core 1, but core is at 2.0.0; once docs works with it, set core = "2" in its [project.uses]
NOTICES

    assert_body << 'BODY'
> [!WARNING]
> core: no tag core@1.2.0, but v1.2.0 exists; counting every commit
> core: if v1.2.0 is this project's tag, create the missing one first: git tag core@1.2.0 "v1.2.0^{commit}"
> api: records types 3.0.0, but types is at 2.0.0
> docs uses core 1, but core is at 2.0.0; once docs works with it, set core = "2" in its [project.uses]

| Project | Version |
|---------|---------|
| core    | 1.2.0 → 2.0.0 |

## core 2.0.0

- change

BODY
}

test_the_missing_tag_warning_of_a_root_project_has_both_lines() {
    write_document 'example|.|0.1.0|0.2.0|- change'
    cat > notices << 'NOTICES'
notch: warning: no tag example@0.1.0, but v0.1.0 exists; counting every commit
notch: if v0.1.0 is this project's tag, create the missing one first: git tag example@0.1.0 "v0.1.0^{commit}"
NOTICES

    assert_body << 'BODY'
> [!WARNING]
> no tag example@0.1.0, but v0.1.0 exists; counting every commit
> if v0.1.0 is this project's tag, create the missing one first: git tag example@0.1.0 "v0.1.0^{commit}"

## 0.2.0 (2026-01-02)

- change

BODY
}

test_notices_without_a_warning_add_nothing() {
    write_document 'example|.|0.1.0|0.2.0|- change'
    echo 'notch: bundles core 1.2.0 -> 1.3.0' > notices

    assert_body << 'BODY'
## 0.2.0 (2026-01-02)

- change

BODY
}

test_a_root_section_of_the_most_characters_is_kept() {
    write_document 'example|.|0.1.0|0.2.0|- é🚀'
    fill_body "$max_characters"
    jq -j '.projects[0].changelog' document > section

    assert_body < section
    assert_equal "$max_characters" "$(character_count < body)"
}

test_a_root_section_of_one_more_character_becomes_a_link() {
    GITHUB_SERVER_URL=https://github.com
    write_document 'example|.|0.1.0|0.2.0|- é🚀'
    fill_body $((max_characters + 1))

    assert_body << 'BODY'
## 0.2.0 (2026-01-02)

[CHANGELOG.md](https://github.com/octo/example/blob/release/next/CHANGELOG.md)

BODY
}

test_a_workspace_body_of_the_most_characters_is_kept() {
    in_workspace
    write_document 'core|libs/core|1.2.0|1.3.0|- é' 'api|services/my api|1.4.0|1.5.0|- 🚀'
    echo 'notch: warning: api uses é' > notices
    fill_body "$max_characters"

    write_body

    assert_equal "$max_characters" "$(character_count < body)"
    ! grep -qF 'CHANGELOG.md' body || fail 'a section became a link'
}

test_one_more_character_replaces_only_the_last_section() {
    GITHUB_SERVER_URL=https://github.com RELEASE_BRANCH=next
    in_workspace
    write_document 'core|libs/core|1.2.0|1.3.0|- é' 'api|services/my api|1.4.0|1.5.0|- 🚀'
    echo 'notch: warning: api uses é' > notices
    fill_body $((max_characters + 1))

    assert_body << 'BODY'
> [!WARNING]
> api uses é

| Project | Version |
|---------|---------|
| core    | 1.2.0 → 1.3.0 |
| api     | 1.4.0 → 1.5.0 |

## core 1.3.0

- é

## api 1.5.0

[CHANGELOG.md](https://github.com/octo/example/blob/next/services/my%20api/CHANGELOG.md)

BODY
}

test_sections_are_replaced_from_the_last_one_until_the_body_fits() {
    GITHUB_SERVER_URL=https://github.com
    in_workspace
    # The long section is the second, so the short third goes too, and the first stays.
    write_document 'core|core|1.0.0|1.1.0|- first' 'api|api|1.0.0|1.1.0|- second'
    add_characters "$max_characters"
    jq -c '.projects += [.projects[0] | .name = "docs" | .folder = "docs"]' document > document.new
    mv document.new document

    assert_body << 'BODY'
| Project | Version |
|---------|---------|
| core    | 1.0.0 → 1.1.0 |
| api     | 1.0.0 → 1.1.0 |
| docs    | 1.0.0 → 1.1.0 |

## core 1.1.0

- first

## api 1.1.0

[CHANGELOG.md](https://github.com/octo/example/blob/release/next/api/CHANGELOG.md)

## docs 1.1.0

[CHANGELOG.md](https://github.com/octo/example/blob/release/next/docs/CHANGELOG.md)

BODY
}

run_tests
