# 0001. Release actions

- **Status:** Accepted (revision 2)
- **Date:** 2026-12-27

Terms such as Project, Workspace, Bump and Version tag are those of
[notch-cli's glossary](https://github.com/twanman1412/notch-cli/blob/develop/GLOSSARY.md).

## Revision 2: what changed

> For replanning. The plan in `docs/plans/0001-release-actions.md` was written for revision 1.
> Every changed statement below carries its number, such as **[R1]**. Anything without a
> number is as it was. Remove this section and the numbers once the feature is built.

[notch-cli's spec 0010](https://github.com/twanman1412/notch-cli/blob/develop/docs/specs/0010-version-output-as-json.md)
adds `notch version --json`: one document with each new Version, its tag and its Changelog
section.

| No. | Revision 1 | Revision 2 | Effect on the plan |
|-----|------------|------------|--------------------|
| R1 | `release-pr` lists the Projects before and after `notch version`, from the text of `notch workspace` and `notch project` | It runs notch once, with `--json`, and takes everything from that document | Core: `list_projects` and `changed_projects` go, and with them the parsing of notch's text. A and B get the document |
| R2 | `projects` has `name`, `path`, `version`, `previous`, `tag` | It has notch's own keys: `name`, `folder`, `previous_version`, `version`, `bump`, `tag` | Core data shape, action outputs, C, E's README |
| R3 | The release commit has only a subject and a list of tags | It also has a `Notch-Release` trailer that holds `projects` | Core: a function that writes the message and one that reads it, shared by B and D. New in the test support |
| R4 | `release` installs notch and compares the Projects of three commits | It reads the trailer, and needs no notch. Its `notch-version` input is gone | D: no worktrees and no comparing. `release/action.yml`: no install step |
| R5 | notch must be 0.2.0 or later, checked by number | notch must know `--json`, checked by its exit code 2 | Core: `require_notch` and its number comparison go |
| R6 | Tests need notch 0.2.0 | Only tests that run `release-pr` need notch, one with `--json`. It isn't built yet | "Before starting". A, C, D and E can be built and tested without it; B's tests and the full flow can't |

Not affected: what `publish` does (only its input's keys change), the pull request's layout and length limit, warnings (still text on
stderr), the event checks, tagging, atomic publishing, the back-merge, reruns, and reading
the release notes from `CHANGELOG.md`.

## Problem

A repository that uses notch has to write its own release workflows. notch-cli has
about 250 lines of them, and a second repository would copy those and then drift.
They also handle one Project only, while notch can version every Project of a
Workspace, each with its own Changelog and Version tags.

Done means that a repository gets the whole release flow from two short workflow
files, whether it holds one Project or twenty, and can put any build or publish
steps of its own in the middle.

## Behaviour

Three composite actions:

| Action       | When                                 | Does |
|--------------|--------------------------------------|------|
| `release-pr` | on each push to `develop`            | rebuilds `release/next` with the new Versions, and opens or updates its pull request into `master` |
| `release`    | when that pull request merges        | tags the new Versions and creates their GitHub releases |
| `publish`    | after the repository's own build jobs | publishes draft GitHub releases and merges `master` back into `develop` |

notch works out the Versions on `release/next`, so CI tests the exact files that are
released. The merge only tags them.

**A repository without build steps** needs `release-pr` and `release`:

```yaml
on:
  push:
    branches: [develop]
concurrency: { group: release-pr, cancel-in-progress: true }
jobs:
  release-pr:
    runs-on: ubuntu-latest
    steps:
      - uses: twanman1412/notch-action/release-pr@v1
        with:
          token: ${{ secrets.RELEASE_TOKEN }}
```

```yaml
on:
  pull_request:
    types: [closed]
    branches: [master]
concurrency: { group: release, cancel-in-progress: false }
jobs:
  release:
    if: github.event.pull_request.merged && github.event.pull_request.head.ref == 'release/next'
    runs-on: ubuntu-latest
    steps:
      - uses: twanman1412/notch-action/release@v1
        with:
          token: ${{ secrets.RELEASE_TOKEN }}
```

**A repository with build steps** sets `draft: true`, runs any jobs it likes, and
ends with `publish`. The jobs are its own, so they can use any runner, language or
registry:

```yaml
jobs:
  release:
    if: ...
    runs-on: ubuntu-latest
    outputs:
      projects: ${{ steps.release.outputs.projects }}
    steps:
      - id: release
        uses: twanman1412/notch-action/release@v1
        with:
          token: ${{ secrets.RELEASE_TOKEN }}
          draft: true

  build:
    needs: release
    strategy:
      matrix:
        project: ${{ fromJSON(needs.release.outputs.projects) }}
        os: [ubuntu-latest, macos-latest]
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v7
        with:
          ref: ${{ matrix.project.tag }}
      # Whatever this Project ships: gh release upload, npm publish, docker push.

  publish:
    needs: [release, build]
    runs-on: ubuntu-latest
    steps:
      - uses: twanman1412/notch-action/publish@v1
        with:
          token: ${{ secrets.RELEASE_TOKEN }}
          projects: ${{ needs.release.outputs.projects }}
```

A job for one Project uses
`if: contains(fromJSON(needs.release.outputs.projects).*.name, 'core')`.

**Several Projects.** When the repository root holds a `notch-workspace.toml`, the
actions version every Member with `notch version --all --json`. Otherwise they version the
Project at the root with `notch version --json`. **[R1]** All Projects with something to release share
one pull request and one release commit. Each keeps its own `CHANGELOG.md`, and gets
its own Version tag and GitHub release. Bundled Projects follow notch-cli's
[spec 0009](https://github.com/twanman1412/notch-cli/blob/develop/docs/specs/README.md).

The pull request `chore(release): 2 projects` then reads:

```markdown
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
```

## Out of scope

- Running a repository's build steps inside the actions, for example a notch Target
  that every Project has. The draft flow already allows any step. A shorthand can
  follow in its own spec.
- A pull request per Project, or choosing which Projects to release.
- Workspaces that span several repositories. Only Members inside this one count.
- Windows runners for the actions themselves. The repository's own jobs may use them.
- Marking one Project's GitHub release as the latest in a Workspace.
- Git hosts other than GitHub, and undoing a release.

## Contract

### Inputs

| Input                | Actions          | Default        | Meaning |
|----------------------|------------------|----------------|---------|
| `token`              | all              | required       | a token that may write contents and pull requests. With the default `GITHUB_TOKEN`, CI doesn't run on the release pull request |
| `notch-version`      | `release-pr` **[R4]** | the latest | the notch to install; it must know `notch version --json` **[R5]** |
| `production-branch`  | all              | `master`       | where releases land |
| `development-branch` | all              | `develop`      | where work lands |
| `release-branch`     | `release-pr`, `release` | `release/next` | the branch the actions own and force-push |
| `draft`              | `release`        | `false`        | stop after creating draft GitHub releases; `publish` finishes |
| `projects`           | `publish`        | required       | the `projects` output of `release` |

### Outputs

`release-pr` gives `changed`, `true` or `false`, and `pull-request`, its number or empty.

Both `release-pr` and `release` give `projects`: a JSON array in Member order, with
only the Projects that get a new Version. It is `[]` when there are none.

```json
[{ "name": "core", "folder": "libs/core", "previous_version": "1.2.0", "version": "1.3.0", "bump": "minor", "tag": "core@1.3.0" }]
```

**[R2]** These are the keys of notch's own document, with the same meaning. `folder` is
relative to the repository root, `.` for the root itself. The document's other keys are left
out: a Changelog section can be too long for an output, and the rest says nothing here.

### The release commit

**[R3]** Its message is what `notch version --release` writes, plus a trailer:

```
chore(release): 2 projects

- core@1.3.0
- api@1.5.0

Notch-Release: [{"name":"core","folder":"libs/core",...},{"name":"api",...}]
```

For one Project the subject is `chore(release): <tag>`, and there is no list. The trailer
holds `projects` exactly as in the output, on one line. It is how `release-pr` tells
`release` what to release, so a later version of `release` must still read it.

### `release-pr`

1. Checks out `development-branch` with its full history and tags.
2. Runs `notch version --json` once, with `--all` in a Workspace. **[R1]** When there is
   nothing to release (exit 4), it closes an open release
   pull request with a comment, because that one is out of date, and succeeds with
   `changed=false`. On any other failure it fails with notch's output and changes nothing.
3. Commits the changed Project files and Changelogs as the release commit above. **[R3]**
4. Force-pushes `release-branch`, then opens or updates the pull request. Its title is
   the first line of the commit message.

**[R1]** Versions and Changelog sections in the body come from notch's document, not from
`CHANGELOG.md`. The body is the new Changelog section for a repository with only a root Project. For a
Workspace it is the table and sections shown above, also when one Project changes.
notch's warnings come first, each on its own line under `> [!WARNING]`. GitHub allows
65,536 characters. In a longer body, Changelog sections are replaced from the last one
up by a link to that Project's `CHANGELOG.md` on `release-branch`, until it fits.

### `release`

1. Checks the event. It must be a merged pull request from `release-branch` of the same
   repository into `production-branch`, merged with a merge commit. If not, it fails
   before changing anything.
2. **[R4]** Reads the released Projects from the `Notch-Release` trailer of the release
   commit. notch isn't installed or run.
3. Creates an annotated Version tag for each on the merge commit, and pushes them all
   at once: every tag arrives, or none.
4. Creates a GitHub release for each tag, with the tag as title and the Changelog
   section as notes. A prerelease Version makes a prerelease.
5. Without `draft`, does what `publish` does.

### `publish`

1. Checks that every Project in `projects` has a GitHub release, then publishes the
   drafts. When publishing one fails, those published in this run become drafts again,
   and the action fails without a back-merge.
2. Merges `production-branch` into `development-branch` with a merge commit,
   `Merge <tag> back into develop` or `Merge <n> releases back into develop`, and pushes.
   When someone pushed in the meantime, it fetches and tries again, up to three times.

**The latest release.** GitHub marks one release per repository. In a repository with
only a root Project it is each new release. In a Workspace none is marked, so
`/releases/latest` doesn't work there.

**Running again.** Each action can be rerun after a failure and does only what is left.
A tag on the merge commit, an existing or published GitHub release, and a finished
back-merge are skipped. A tag on another commit is an error.

### Errors

Each is a GitHub error annotation, and the action exits 1.

| Problem | Message |
|---------|---------|
| no Project file or Workspace file at the root | `no notch.toml or notch-workspace.toml in the repository root` |
| **[R5]** notch exits 2, because it doesn't know `--json` or `--all` | `notch <version> is too old: it has no 'notch version --all --json'` |
| **[R4]** no release commit in the pull request, or an unreadable trailer | `the release pull request has no release commit made by release-pr` |
| not a merged release pull request | `release must run when a pull request from <release-branch> merges into <production-branch>` |
| squashed or rebased | `the release pull request must be merged with a merge commit` |
| tag on another commit | `<tag> already marks another commit` |
| a draft is missing | `no GitHub release for <tag>; run release again` |
| back-merge conflict | `cannot merge <production-branch> into <development-branch>: conflicts in <files>` |

## Decisions

- **Composite actions, not reusable workflows.** A reusable workflow can't have the
  caller's jobs in its middle, and that is where the build steps go.
- **Build steps are the caller's own jobs**, between a draft and `publish`. Everything
  the actions know about a release is in the `projects` output, so they need no notion of
  binaries, archives or registries.
- **A release is atomic: every Project is published, or none.** When one build fails,
  all GitHub releases stay drafts until a rerun, so a bundler is never out without the
  Project it bundles. The Version tags do exist by then, because the builds check them
  out. What a repository's own jobs publish elsewhere, such as npm, is outside this
  guarantee.
- **No latest release in a Workspace** for now. An input that names the Project can be
  added later without breaking anyone.
- **One pull request for all Projects.** Bundled Projects get their Versions together,
  and `release/next` is one branch.
- **[R3] The release commit records what it releases**, in a trailer. The alternatives:
  - Running notch again on `master`, with `--dry-run --json`. A newer notch could then
    give another Version than the one that was reviewed.
  - A hidden comment in the pull request. Anyone who may edit the body could change it.
  - Comparing the Project files before and after, as in revision 1. It needs notch or a
    TOML parser, and takes the most code.
- **[R2] notch's names for the keys**, so that its documentation holds here too. Nothing is
  released yet, so renaming them breaks nobody.
- **[R5] No minimum Version of notch in the actions.** notch 0.2.0 may come out with or without
  `--json`. A notch that doesn't know an option exits 2, and the actions pass nothing else
  that could cause that.
- **Only merge commits.** After a squash, `develop` and `master` have different histories:
  the back-merge conflicts, or old commits count again. Tried with notch 0.2.0.
- **Close an out-of-date pull request.** A push to `develop` between the merge and the
  back-merge opens one for Versions that are already being released. The push of the
  back-merge corrects or closes it.
- **The Workspace file must be at the repository root**, so that the choice between one
  and several Projects is visible in the repository.
- **Assumption:** Members inside a git submodule are not supported.
- **This repository releases itself** with `uses: ./release-pr` and so on. Its own step
  between `release` and `publish` moves the `v1` tag. The feature lands as `feat!:`, which
  takes 0.0.0 to 1.0.0.
- **[R6] Depends on notch-cli's spec 0010**, which is accepted but not built. Once it is, tests
  run against a build of notch-cli until a release has it. CI needs that release.
- **[R4] Reading, the release commit** is the newest commit of the pull request, following
  first parents, that has a `Notch-Release` trailer. Commits added on top of it, for example
  to correct a Changelog, are released with it. A Version or Tag pattern changed there by
  hand is not picked up: the tags are those in the trailer.
- **Reading, checkouts.** The actions work in a clone of their own under `RUNNER_TEMP`, and
  leave the job's checkout and `PATH` alone.
- **Reading, a fork's `release/next`.** `release-pr` never edits or closes a pull request
  that comes from another repository.
- **Reading, warnings.** Both lines of notch's missing tag warning count. In the body, the
  prefixes `notch: ` and `warning: ` are left out, and a Project's name stays.
- **Reading, a body that is too long.** A replaced section keeps its heading. Release notes
  have a limit too, 125,000 characters. Longer ones become a link to the `CHANGELOG.md` at
  the Version tag.
- **Reading, a missing Changelog section.** When `CHANGELOG.md` on the merge commit has no section
  for the Version, the release notes are that link too.
- **Reading, `pull-request`** is empty after an out-of-date pull request is closed.
- **Reading, the back-merge** is tried once and then up to three times more. After that the
  action fails: `cannot push the merge of <production-branch> into <development-branch>`.
- **Reading, a rollback that fails** gives `cannot make <tag> a draft again` for each
  GitHub release that stays published, besides the first error.
- **Known limitation: immutable releases.** When a repository turns on this GitHub setting, a
  published release probably can't become a draft again (not tried). If publishing one of
  several Projects then fails, those already published stay so, with the error above.
  A rerun publishes the rest.
- **Reading, `publish` with `[]`** does nothing and succeeds.
- **Commits and tags are made by `github-actions[bot]`.**

## Acceptance criteria

`release-pr`

- [ ] With one root Project and a `feat`, `release/next` is `develop` plus one commit
      `chore(release): v0.2.0`, and a pull request with that title has the Changelog
      section as its body.
- [ ] A second push updates the same pull request and leaves one release commit.
- [ ] In a Workspace with three Projects of which two changed, one commit holds exactly
      the files of those two, including a new `CHANGELOG.md`, and the body has the table
      and both sections in Member order.
- [ ] A Workspace where one Project changed gets the title `chore(release): core@1.3.0`.
- [ ] A Project raised only by a bundled one is in the body and in `projects`.
- [ ] A notch warning about a used Project is in the body.
- [ ] With only `docs` commits nothing is pushed, `changed` is `false`, `projects` is `[]`,
      and the action succeeds. An open release pull request is closed.
- [ ] An invalid `notch.toml` fails with notch's message, and nothing is pushed.
- [ ] **[R2]** `projects` holds the six fields for each Project, with `folder` `.` for a root
      Project and `libs/core` for a Member there.
- [ ] **[R3]** The release commit has the message above for one Project and for two, and its
      trailer equals the `projects` output, also with a space, `"` or `é` in a folder.
- [ ] **[R5]** A notch without `--json` fails with its message, and nothing is pushed.
- [ ] A body of exactly 65,536 characters is kept. One more replaces the last section by a link.

`release`

- [ ] One root Project gets an annotated `v0.2.0` on the merge commit, a published
      GitHub release marked as the latest, and a back-merge.
- [ ] Two of three Projects changed: two tags on the merge commit, two GitHub releases
      with their own notes, and none for the third, also when it never had a tag.
- [ ] **[R4]** `projects` equals the output `release-pr` gave, and `release` works on a machine
      without notch.
- [ ] **[R4]** With a commit added on top of the release commit, the same Projects are released,
      from the merge commit.
- [ ] **[R4]** A pull request without a release commit, or with a trailer that isn't valid JSON,
      fails with its message and nothing tagged.
- [ ] With `draft: true` the releases are drafts and `develop` is untouched.
- [ ] In a Workspace no release is marked as the latest.
- [ ] `1.0.0-rc.1` makes a prerelease that is not marked as the latest.
- [ ] A squash merge, a pull request from a fork's `release/next`, another branch, and a
      pull request closed without merging each fail with nothing tagged.
- [ ] When one of two new tags exists on another commit, neither tag is pushed.

`publish`

- [ ] All drafts are published, and `develop` contains the merge commit of `master`.
- [ ] When a draft is missing, nothing is published and `develop` is unchanged.
- [ ] When publishing the second of two drafts fails, both are drafts afterwards and
      `develop` is unchanged. A rerun publishes both.
- [ ] A commit pushed to `develop` during the release is kept.
- [ ] A conflict fails with the names of the files, and `develop` is unchanged.

All

- [ ] After a failure at each step, a rerun completes the release without duplicates.
- [ ] After the back-merge, `notch version --all` exits 4 when nothing else changed.
- [ ] Other branch names work through the inputs.
- [ ] The tests pass on Linux and macOS.
- [ ] This repository releases its own 1.0.0, and `v1` points at it.
