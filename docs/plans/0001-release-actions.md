# Plan: Release actions

- **Spec:** [0001](../specs/0001-release-actions.md), revision 2
- **Branch:** `feat/release-actions`
- **Status:** In progress

## Tree

```
core ─┬─► A. pull request body ──┐
      ├─► B. release-pr ─────────┤
      ├─► C. publish ────────────┼─► integration
      ├─► D. release ────────────┤
      └─► E. workflows and docs ─┘
```

## Before starting

Only B and integration run notch, and they need 0.2.0 or later, the first release with
`notch version --json`. `make dev-setup` installs it, and CI installs the latest release.

## Core contract

Everything here is finished and tested in this step, except the files marked **stub**.

- **Files:**
  - `.editorconfig`, `CODING_STANDARDS.md`: write the section as `[{**.sh,.githooks/*}]`.
    The present `{*.sh,...}` matches no script in a subfolder, so shfmt formats them with
    its defaults. Then `notch run format`, in a commit of its own.
  - `release-pr/action.yml`, `release/action.yml`, `publish/action.yml`
  - `scripts/common.sh`, `scripts/release-commit.sh`, `scripts/changelog.sh`
  - **stub** `scripts/pull-request-body.sh`, `scripts/publishing.sh`
  - **stub** `scripts/release-pr.sh`, `scripts/release.sh`, `scripts/publish.sh`
  - `tests/support.sh`, `tests/fakes/gh`
  - `tests/common_test.sh`, `tests/release_commit_test.sh`, `tests/changelog_test.sh`,
    `tests/fake_gh_test.sh`
- **Verify:** `notch run lint && notch run test`; `notch run format` changes nothing
- [x] Done

### Actions

Each `action.yml` declares the spec's inputs and outputs, and passes inputs only through
`env:`. Only `release-pr` has `notch-version` and installs notch: it first runs
`scripts/install-notch.sh` with `NOTCH_INSTALL_DIR` set to `$RUNNER_TEMP/notch-action/bin`,
and puts that folder on the `PATH` of its own script only, not in `GITHUB_PATH`. The last step
of each runs `$GITHUB_ACTION_PATH/../scripts/<action>.sh` with these, where the action has
the input:

| Variable | From |
|----------|------|
| `GH_TOKEN` | `token` |
| `PRODUCTION_BRANCH`, `DEVELOPMENT_BRANCH`, `RELEASE_BRANCH` | the branch inputs |
| `DRAFT` | `draft` |
| `PROJECTS` | `projects` |

Also read, as GitHub sets them: `GITHUB_SERVER_URL`, `GITHUB_REPOSITORY`,
`GITHUB_EVENT_PATH`, `GITHUB_OUTPUT`, `RUNNER_TEMP`.

### Data

- **notch's document**: what `notch version --json` prints, as in notch-cli's spec 0010. Only
  `release-pr` has it, and hands it to A as a file.
- **Released projects**: the `projects` output, one line of JSON, in Member order:
  `[{"name","folder","previous_version","version","bump","tag"}]`. `release-pr` takes it from
  the document. `release` takes it from the trailer, and `publish` from its input.

Readers ignore keys they don't know.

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
| | `is_prerelease <version>` | whether it has a prerelease part; build metadata doesn't count |
| `release-commit.sh` | `released_projects <document-file>` | prints the released projects of notch's document |
| | `release_commit_message <released>` | prints the whole message: subject, list for more than one, `Notch-Release` trailer |
| | `read_release_commit <commit>` | prints the released projects in its trailer. Returns 1 without a trailer, and 2 when it isn't a JSON array of at least one Project, each with `name`, `folder`, `version` and `tag` as strings |
| `changelog.sh` | `changelog_link <folder> <ref>` | prints a Markdown link to that Project's `CHANGELOG.md` at a branch or tag, URL-encoded per segment |
| | `character_count` | counts the characters, not bytes, of stdin, with `jq -Rs length` |
| `pull-request-body.sh` | `pull_request_body <document-file> <notch-stderr-file>` | prints the body. Stub: prints `pull request body` |
| `publishing.sh` | `publish_releases <released>` | step 1 of `publish`. Stub: does nothing |
| | `merge_back <released>` | step 2 of `publish`. Stub: does nothing |

Read the trailer with `git log --format='%(trailers:key=Notch-Release,valueonly)'`, and commit
with `git commit -F`. Test the round trip with a space, `"`, `é` and `: ` in a folder.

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
subshell and folder) and these helpers. Real git runs against a bare repository at a
`file://` URL. No helper runs notch, except `require_json_notch`.

| Helper | Does |
|--------|------|
| `create_repository` | `develop` and `master` with one root Project, tagged and pushed; `work` is a clone to commit in |
| `create_workspace` | the same with three Projects, one with a space in its path; each has its Tag pattern, `api` bundles `core`, `docs` uses it |
| `commit_file <path> <message>` | commits on `develop` and pushes |
| `push_release <released>` | pushes `release/next`: `develop` plus a release commit with those Versions, their Changelog sections and the message of `release_commit_message` |
| `merge_release <merge\|squash\|rebase>` | merges `release/next` into `master` and writes the event file |
| `write_event <jq filter>` | changes the event file |
| `run_action <script>` | runs it with the variables above; keeps `exit_code`, `stdout`, `stderr` and the outputs |
| `output <name>` | prints one output |
| `race_pushes <count>` | for that many pushes to `develop`, someone else's commit lands first |
| `forbid_notch` | puts a `notch` on the `PATH` that fails and leaves a mark, to prove that nothing runs it |
| `require_json_notch` | ends the test script with a clear message when the `notch` on the `PATH` doesn't know `--json` |
| `fail_gh <pattern>` | makes the first `gh` call that matches fail, once |

The fake `gh` keeps pull requests and releases as JSON in `$FAKE_GITHUB`. As GitHub does,
it marks a newly published release as the latest unless told otherwise, refuses a draft
or prerelease as the latest, and refuses `--verify-tag` when the remote lacks the tag.

## Tasks

### A. The pull request body says what is released

- **Needs:** core
- **Owns:** `scripts/pull-request-body.sh`, `tests/pull_request_body_test.sh`
- **Brief:** Replace the stub. Versions and sections come from notch's document, never
  from `CHANGELOG.md`. Without a Workspace, the body is the `changelog` of its one Project.
  With one, also for a single Project, it is the table and sections of the spec: `<previous_version> → <version>`, and each section's heading becomes
  `## <name> <version>`. First come the warnings from notch's stderr, under
  `> [!WARNING]`: lines starting with `notch: warning: ` or `notch: <name>: warning: `,
  and the `if <tag> is this project's tag` line after a missing tag warning. Other notices
  stay out. See the readings on warnings and long bodies. Above 65,536 characters, replace
  the text below a heading by `changelog_link <folder> $RELEASE_BRANCH`, last Project first,
  until it fits. Test exactly 65,536 and one more, with multi-byte characters in it. The
  tests write their own documents and need no notch.
- **Verify:** `bash tests/pull_request_body_test.sh && notch run lint`
- [x] Done

### B. A push to develop keeps the release pull request current

- **Needs:** core
- **Owns:** `scripts/release-pr.sh`, `tests/release_pr_test.sh`
- **Brief:** Follow the spec's `release-pr`: `open_repository origin/$DEVELOPMENT_BRANCH`, check that
  the root has one of the two files, then run notch once in the root: `notch version --json`,
  with `--all` in a Workspace. Keep stdout and stderr in separate files outside the clone, and
  show stderr in the log. Exit 0: take `released_projects`, commit with `git add --all` and
  `release_commit_message`, push, then open or update the pull request. Exit 4: close an open one and
  give `changed=false`, `projects=[]` and an empty `pull-request`. Exit 2: the spec's "too old"
  message, with the Version from `notch --version`. Anything else: fail. Don't use `--release`: it
  refuses when a tag exists, which is so between a release and its back-merge. Skip pull
  requests with `isCrossRepository`. Compare the body only with what `pull_request_body`
  prints, so the test holds for the stub and for A. Use the real notch, except for the old one: a
  small script that exits 2.
- **Verify:** `bash tests/release_pr_test.sh && notch run lint`, covering every
  `release-pr` criterion except the content of the body, plus other branch names, a missing
  `notch.toml`, and a rerun after each `gh` failure
- [x] Done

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
- [x] Done

### D. A merged release pull request becomes tags and GitHub releases

- **Needs:** core
- **Owns:** `scripts/release.sh`, `tests/release_test.sh`
- **Brief:** Check the event file first: closed and merged, both branches, and
  `head.repo.full_name` equal to `GITHUB_REPOSITORY` (the head repository may be null).
  Then open `merge_commit_sha`, which must have two parents, the second being `head.sha`.
  The release commit is the newest one with a trailer in
  `git rev-list --first-parent <merge>^1..<merge>^2`. That range leaves out earlier releases. When
  there is none, or `read_release_commit` returns 2, give the spec's message; don't fall back to
  an older one. Set `projects` to the trailer's text before changing anything. Check all tags
  before creating one, then push the missing ones with `git push --atomic`. Create a draft
  for each tag without a release, always as a draft. Its notes are the section of `version` in
  `<folder>/CHANGELOG.md` at the merge commit, heading included, so that later corrections
  count. Without such a section, or above 125,000 characters, they are
  `changelog_link <folder> <tag>`. Unless `DRAFT` is `true`, call `publish_releases` and
  `merge_back` in the clone at the merge commit. The tests make release commits with
  `push_release`, run under `forbid_notch`, and stop at the drafts; publishing is a stub here.
- **Verify:** `bash tests/release_test.sh && notch run lint`, covering every `release`
  criterion up to the drafts, a corrected and a missing Changelog section, an earlier release in
  the history, and a rerun after a failed push and a failed second draft
- [x] Done

### E. This repository uses the actions, and others can read how

- **Needs:** core
- **Owns:** `.github/workflows/release-pr.yml`, `.github/workflows/release.yml`,
  `README.md`, `AGENTS.md`
- **Brief:** The workflows are those of the spec with `uses: ./release-pr` and so on, each
  after `actions/checkout@v7`; `release.yml` checks out the merge commit. `release-pr.yml` passes
  `notch-version: ${{ vars.NOTCH_VERSION }}`. Both set the least `permissions`. Between
  `release` (with `draft: true`) and `publish`, a job moves the major tag, `v1` for
  `v1.0.0`, to the new tag's commit and force-pushes only that tag. The README covers both
  setups, inputs, outputs with the six keys of `projects`, the token, the notch it needs,
  the merge commit rule, a Workspace without a latest release, and needing `jq` and `gh`, which GitHub's runners have. In `AGENTS.md`, update
  the branch flow, now that releases are made by the actions.
- **Verify:** `notch run lint`; the README's examples pass actionlint
- [x] Done

## Integration

- **Wires:** nothing new: the stubs are gone once A, C and the entry scripts are merged.
  Adds `tests/release_flow_test.sh`, which runs `release-pr`, merge, `release` and `publish`
  with all real scripts and a notch with `--json`. Updates the spec's criteria and status, and
  removes its "Revision 2" section and the **[R…]** marks, as the spec asks.
- **Verify:** `notch run lint && notch run test` locally, and CI on Linux and macOS.

| Criteria | Proof |
|----------|-------|
| `release-pr` | `tests/release_pr_test.sh`, `tests/pull_request_body_test.sh`; the bodies end to end in `tests/release_flow_test.sh` |
| `release` | `tests/release_test.sh`; without `draft`, publishing, the latest mark and the back-merge in `tests/release_flow_test.sh` |
| `publish` | `tests/publish_test.sh` |
| rerun after a failure at each step | `tests/release_flow_test.sh`, failing each `gh` command and push in turn |
| exit 4 after the back-merge; other branch names | `tests/release_flow_test.sh` |
| `release` gives the `projects` that `release-pr` gave | `tests/release_flow_test.sh` |
| tests on Linux and macOS | CI |
| this repository releases 1.0.0, `v1` points at it | only after merging: `gh release view v1.0.0`, and `git ls-remote origin 'v1^{}' 'v1.0.0^{}'` gives one commit twice |

The last criterion also is the first run against the real GitHub, so it stays open until
then. The feature must land on `develop` as `feat!:`.

- [x] Done

## Deviations

- **Core, formatting.** The `.editorconfig` section is `[{**.sh,.githooks/*,tests/fakes/*}]`. The
  planned pattern missed `tests/fakes/gh`, which has no suffix.
- **Core, the fake `gh`** also accepts `gh release edit <tag> --draft=true|false` without
  `--latest`, and then marks a published release as the latest, as GitHub does. C's tests check
  the latest mark, because the fake doesn't refuse a forgotten `--latest=false`.
- **A.** A body that is still too long with every section replaced is printed as it is. The spec
  doesn't cover this, and GitHub would refuse it.
- **B, C, D.** Messages the spec doesn't list, for failing git, `gh` and notch commands:
  - B: `notch version failed with exit code <n>: <stderr>`, `cannot push <release-branch>` and
    one for each `gh pr` command.
  - C: `projects is not the output of the release action`, `cannot publish the GitHub release
    <tag>`, `cannot fetch the branches`, and the back-merge error without files when it is no
    conflict.
  - D: `cannot create the tag <tag>`, `cannot push the tags <a>, <b>`, `cannot create a GitHub
    release for <tag>`.
  - C and D: `cannot list the GitHub releases`.
- **C.** Every failed push counts as a lost race, also one refused for lack of permission.
- **E.** `v1` is an annotated tag, and a prerelease doesn't move it.
- **Core, `character_count`** uses `jq -n --rawfile text /dev/stdin '$text | length'`. The planned
  `jq -Rs length` miscounts long multi-byte lines with jq 1.7, which GitHub's Ubuntu runners have.
