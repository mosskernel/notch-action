# Plan: Release actions

- **Spec:** [0001](../specs/0001-release-actions.md)
- **Branch:** `feat/release-actions`
- **Status:** Draft

## Tree

```
core ─┬─► A. pull request body ──┐
      ├─► B. release-pr ─────────┤
      ├─► C. publish ────────────┼─► integration
      ├─► D. release ────────────┤
      └─► E. workflows and docs ─┘
```

## Before starting

The tests need a notch of 0.2.0 or later on the `PATH`. Until it is released, build
`origin/release/next` of notch-cli, whose Version is 0.2.0, outside this repository:
`cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release && cmake --build build --target notch`.
CI installs the latest release, so it stays red on this branch until notch 0.2.0 is out.

## Core contract

Everything here is finished and tested in this step, except the files marked **stub**.

- **Files:**
  - `.editorconfig`, `CODING_STANDARDS.md`: write the section as `[{**.sh,.githooks/*}]`.
    The present `{*.sh,...}` matches no script in a subfolder, so shfmt formats them with
    its defaults. Then `notch run format`, in a commit of its own.
  - `release-pr/action.yml`, `release/action.yml`, `publish/action.yml`
  - `scripts/common.sh`, `scripts/projects.sh`, `scripts/changelog.sh`
  - **stub** `scripts/pull-request-body.sh`, `scripts/publishing.sh`
  - **stub** `scripts/release-pr.sh`, `scripts/release.sh`, `scripts/publish.sh`
  - `tests/support.sh`, `tests/fakes/gh`
  - `tests/common_test.sh`, `tests/projects_test.sh`, `tests/changelog_test.sh`,
    `tests/fake_gh_test.sh`
- **Verify:** `notch run lint && notch run test`; `notch run format` changes nothing
- [ ] Done

### Actions

Each `action.yml` declares the spec's inputs and outputs, and passes inputs only through
`env:`. `release-pr` and `release` first run `scripts/install-notch.sh`, with
`NOTCH_INSTALL_DIR` set to `$RUNNER_TEMP/notch-action/bin`. They put that folder on the
`PATH` of their own script only, not in `GITHUB_PATH`. The last step runs
`$GITHUB_ACTION_PATH/../scripts/<action>.sh` with:

| Variable | From |
|----------|------|
| `GH_TOKEN` | `token` |
| `PRODUCTION_BRANCH`, `DEVELOPMENT_BRANCH`, `RELEASE_BRANCH` | the branch inputs |
| `DRAFT` | `draft` |
| `PROJECTS` | `projects` |

Also read, as GitHub sets them: `GITHUB_SERVER_URL`, `GITHUB_REPOSITORY`,
`GITHUB_EVENT_PATH`, `GITHUB_OUTPUT`, `RUNNER_TEMP`.

### Data

A **project list** is one line of JSON, in Member order:
`[{"name","path","version","tag"}]`. **Released projects** have `previous` as well, and
are exactly the `projects` output of the spec.

### Functions

Files other than the three entry scripts only define functions, and are sourced. They
use `jq` for all JSON. Functions work in the current folder unless they take one.

| File | Function | Does |
|------|----------|------|
| `common.sh` | `fail <message>` | prints `::error::<message>` on stderr, with `%`, CR and LF escaped, and exits 1 |
| | `report_error <message>` | the same without exiting |
| | `set_output <name> <value>` | appends to `GITHUB_OUTPUT` |
| | `open_repository <ref>` | makes a full clone with all tags in a new folder under `RUNNER_TEMP`, enters it, and checks out `<ref>` detached; removed on exit. Sets the bot's identity and `GH_REPO`. The token goes to git through `GIT_CONFIG_*` variables, never to disk, and its encoded form is masked |
| | `is_workspace` | whether `notch-workspace.toml` is in the current folder |
| | `list_releases` | JSON of `gh release list` |
| `projects.sh` | `require_notch` | fails when notch is older than 0.2.0 |
| | `list_projects <folder>` | prints the project list; fails when neither file is there, and passes notch's own errors on |
| | `changed_projects <before> <after>` | prints the released projects: those in both lists with another Version |
| | `is_prerelease <version>` | whether it has a prerelease part; build metadata doesn't count |
| `changelog.sh` | `changelog_section <file> <version>` | prints that Version's section, heading included, without trailing blank lines |
| | `changelog_link <path> <ref>` | prints a Markdown link to that Project's `CHANGELOG.md` at a branch or tag, URL-encoded per segment |
| | `character_count` | counts the characters, not bytes, of stdin, with `jq -Rs length` |
| `pull-request-body.sh` | `pull_request_body <released> <notch-stderr-file>` | prints the body. Stub: prints `pull request body` |
| `publishing.sh` | `publish_releases <released>` | step 1 of `publish`. Stub: does nothing |
| | `merge_back <released>` | step 2 of `publish`. Stub: does nothing |

`list_projects` reads `notch workspace` and `notch project`, because macOS has no TOML
parser. In `notch workspace`, a Member's line has exactly two leading spaces: name,
Version, then the folder, which may hold spaces, then possibly `  (bundles ...)` or
`  (uses ...)`. Target lines have four. The Tag pattern is the first `tag: ` line of
`notch project` in the Member's folder, before `description: `, and `v{version}` when
there is none.

### GitHub commands

The scripts call `gh` only in these forms, and the fake supports exactly these. Anything
else makes it fail loudly.

| Command | Used by |
|---------|---------|
| `gh pr list --head <branch> --base <branch> --state open --json number,isCrossRepository` | B |
| `gh pr create --head <branch> --base <branch> --title <t> --body-file <f>` (prints the URL) | B |
| `gh pr edit <number> --title <t> --body-file <f>` | B |
| `gh pr close <number> --comment <text>` | B |
| `gh release list --limit 1000 --json tagName,isDraft,isPrerelease,isLatest` | C, D |
| `gh release create <tag> --draft --verify-tag --title <tag> --notes-file <f> [--prerelease]` | D |
| `gh release edit <tag> --draft=false --latest[=false]` | C |
| `gh release edit <tag> --draft=true` | C |

### Test support

`tests/support.sh` has the runner of `install_notch_test.sh` (every `test_*` in its own
subshell and folder) and these helpers. Real git and notch run against a bare repository
at a `file://` URL.

| Helper | Does |
|--------|------|
| `create_repository` | `develop` and `master` with one root Project, tagged and pushed; `work` is a clone to commit in |
| `create_workspace` | the same with three Projects, one with a space in its path; each has its Tag pattern, `api` bundles `core`, `docs` uses it |
| `commit_file <path> <message>` | commits on `develop` and pushes |
| `merge_release <merge\|squash\|rebase>` | merges `release/next` into `master` and writes the event file |
| `write_event <jq filter>` | changes the event file |
| `run_action <script>` | runs it with the variables above; keeps `exit_code`, `stdout`, `stderr` and the outputs |
| `output <name>` | prints one output |
| `race_pushes <count>` | for that many pushes to `develop`, someone else's commit lands first |
| `fail_gh <pattern>` | makes the first `gh` call that matches fail, once |

The fake `gh` keeps pull requests and releases as JSON in `$FAKE_GITHUB`. As GitHub does,
it marks a newly published release as the latest unless told otherwise, refuses a draft
or prerelease as the latest, and refuses `--verify-tag` when the remote lacks the tag.

## Tasks

### A. The pull request body says what is released

- **Needs:** core
- **Owns:** `scripts/pull-request-body.sh`, `tests/pull_request_body_test.sh`
- **Brief:** Replace the stub. Without a Workspace, the body is the section from
  `changelog_section`. With one, also for a single Project, it is the table and sections of
  the spec: `<previous> → <version>`, and each section's heading becomes
  `## <name> <version>`. First come the warnings from notch's stderr, under
  `> [!WARNING]`: lines starting with `notch: warning: ` or `notch: <name>: warning: `,
  and the `if <tag> is this project's tag` line after a missing tag warning. Other notices
  stay out. See the readings on warnings and long bodies. Above 65,536 characters, replace
  the text below a heading by `changelog_link <path> $RELEASE_BRANCH`, last Project first,
  until it fits. Test exactly 65,536 and one more, with multi-byte characters in it.
- **Verify:** `bash tests/pull_request_body_test.sh && notch run lint`
- [ ] Done

### B. A push to develop keeps the release pull request current

- **Needs:** core
- **Owns:** `scripts/release-pr.sh`, `tests/release_pr_test.sh`
- **Brief:** Follow the spec's `release-pr`: `open_repository origin/$DEVELOPMENT_BRANCH`,
  `require_notch`, list, run notch, list again, `changed_projects`. Run plain
  `notch version`, or `notch version --all` in a Workspace, and commit with
  `git add --all`. Don't use `notch version --release`: it refuses when a tag exists, which
  is so between a release and its back-merge. Show notch's output in the log. On exit 4,
  close an open pull request and give `changed=false`, `projects=[]` and an empty
  `pull-request`. Skip pull requests with `isCrossRepository`. Compare the body only with
  what `pull_request_body` prints, so the test holds for the stub and for A.
- **Verify:** `bash tests/release_pr_test.sh && notch run lint`, covering every
  `release-pr` criterion except the content of the body, plus other branch names, an old
  notch, a missing `notch.toml`, and a rerun after each `gh` failure
- [ ] Done

### C. Publishing is all or nothing, and develop gets the release back

- **Needs:** core
- **Owns:** `scripts/publishing.sh`, `scripts/publish.sh`, `tests/publish_test.sh`
- **Brief:** `publish.sh` opens `origin/$PRODUCTION_BRANCH` and calls both functions;
  with `[]` it stops before that. `publish_releases` checks every Project before the first
  change and skips published ones. It passes `--latest` only without a Workspace and for
  no prerelease, otherwise `--latest=false`. When one fails, only those published in this
  run become drafts again. `merge_back` does nothing when `$DEVELOPMENT_BRANCH` already
  contains `$PRODUCTION_BRANCH`. Each try fetches and starts from the remote branch. A
  conflict is not retried: name the files, separated by `, `. Neither function may rely on
  what is checked out, because `release.sh` calls them too, but `is_workspace` must see
  the released files. Set up the drafts in the tests through the fake.
- **Verify:** `bash tests/publish_test.sh && notch run lint`, covering every `publish`
  criterion, "marked as the latest" for one Project, a Workspace and a prerelease, a
  failing rollback, and one and four lost races
- [ ] Done

### D. A merged release pull request becomes tags and GitHub releases

- **Needs:** core
- **Owns:** `scripts/release.sh`, `tests/release_test.sh`
- **Brief:** Check the event file first: closed and merged, both branches, and
  `head.repo.full_name` equal to `GITHUB_REPOSITORY` (the head repository may be null).
  Then open `merge_commit_sha`, which must have two parents, the second being `head.sha`.
  Find the release commit as in the spec's reading, and list the Projects of it, its
  parent and the merge commit in detached worktrees outside the clone. The first two
  decide which Projects and `previous`; the merge commit gives the rest. Set `projects`
  before changing anything. Check all tags before creating one, then push the missing ones
  with `git push --atomic`. Create a draft for each tag without a release, always as a
  draft. Unless `DRAFT` is `true`, call `publish_releases` and `merge_back` in the clone at
  the merge commit. Notes above 125,000 characters become `changelog_link <path> <tag>`.
  The tests stop at the drafts; publishing is a stub here.
- **Verify:** `bash tests/release_test.sh && notch run lint`, covering every `release`
  criterion up to the drafts, an extra commit on `release/next`, a pull request without a
  release commit, and a rerun after a failed push and a failed second draft
- [ ] Done

### E. This repository uses the actions, and others can read how

- **Needs:** core
- **Owns:** `.github/workflows/release-pr.yml`, `.github/workflows/release.yml`,
  `README.md`, `AGENTS.md`
- **Brief:** The workflows are those of the spec with `uses: ./release-pr` and so on, each
  after `actions/checkout@v7`; `release.yml` checks out the merge commit. They pass
  `notch-version: ${{ vars.NOTCH_VERSION }}` and set the least `permissions`. Between
  `release` (with `draft: true`) and `publish`, a job moves the major tag, `v1` for
  `v1.0.0`, to the new tag's commit and force-pushes only that tag. The README covers both
  setups, inputs, outputs, the token, the merge commit rule, a Workspace without a latest
  release, and needing `jq` and `gh`, which GitHub's runners have. In `AGENTS.md`, update
  the branch flow, now that releases are made by the actions.
- **Verify:** `notch run lint`; the README's examples pass actionlint
- [ ] Done

## Integration

- **Wires:** nothing new: the stubs are gone once A, C and the entry scripts are merged.
  Adds `tests/release_flow_test.sh`, which runs `release-pr`, merge, `release` and `publish`
  with all real scripts, and updates the spec's criteria and status.
- **Verify:** `notch run lint && notch run test` locally, and CI on Linux and macOS.

| Criteria | Proof |
|----------|-------|
| `release-pr` | `tests/release_pr_test.sh`, `tests/pull_request_body_test.sh`; the bodies end to end in `tests/release_flow_test.sh` |
| `release` | `tests/release_test.sh`; without `draft`, publishing, the latest mark and the back-merge in `tests/release_flow_test.sh` |
| `publish` | `tests/publish_test.sh` |
| rerun after a failure at each step | `tests/release_flow_test.sh`, failing each `gh` command and push in turn |
| exit 4 after the back-merge; other branch names | `tests/release_flow_test.sh` |
| an old notch | `tests/projects_test.sh` |
| tests on Linux and macOS | CI, after notch 0.2.0 is released |
| this repository releases 1.0.0, `v1` points at it | only after merging: `gh release view v1.0.0`, and `git ls-remote origin 'v1^{}' 'v1.0.0^{}'` gives one commit twice |

The last criterion also is the first run against the real GitHub, so it stays open until
then. The feature must land on `develop` as `feat!:`.

- [ ] Done

## Deviations
