# 0001. Release actions

- **Status:** Accepted
- **Date:** 2026-12-27

Terms such as Project, Workspace, Bump and Version tag are those of
[notch-cli's glossary](https://github.com/twanman1412/notch-cli/blob/develop/GLOSSARY.md).

## Problem

A repository that uses notch has to write its own release workflows. notch-cli has
about 250 lines of them, and a second repository would copy those and then drift.
They also handle one Project only, while notch 0.2.0 can version every Project of a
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
actions version every Member with `notch version --all`. Otherwise they version the
Project at the root with `notch version`. All Projects with something to release share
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
| `notch-version`      | `release-pr`, `release` | the latest | the notch to install, 0.2.0 or later |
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
[{ "name": "core", "path": "libs/core", "version": "1.3.0", "previous": "1.2.0", "tag": "core@1.3.0" }]
```

`path` is the Project root relative to the repository root, `.` for the root itself.

### `release-pr`

1. Checks out `development-branch` with its full history and tags.
2. Runs notch. When there is nothing to release (exit 4), it closes an open release
   pull request with a comment, because that one is out of date, and succeeds with
   `changed=false`. On any other failure it fails with notch's output and changes nothing.
3. Commits the changed Project files and Changelogs. The message is the one of
   `notch version --release`: `chore(release): <tag>` for one Project, or
   `chore(release): <n> projects` with a line `- <tag>` for each.
4. Force-pushes `release-branch`, then opens or updates the pull request. Its title is
   the first line of the commit message.

The body is the new Changelog section for a repository with only a root Project. For a
Workspace it is the table and sections shown above, also when one Project changes.
notch's warnings come first, each on its own line under `> [!WARNING]`. GitHub allows
65,536 characters. In a longer body, Changelog sections are replaced from the last one
up by a link to that Project's `CHANGELOG.md` on `release-branch`, until it fits.

### `release`

1. Checks the event. It must be a merged pull request from `release-branch` of the same
   repository into `production-branch`, merged with a merge commit. If not, it fails
   before changing anything.
2. Finds the released Projects: those whose Version differs between the release commit
   and its parent. The Version comes from the merged commit.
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
| notch older than 0.2.0 | `notch <version> is too old: 0.2.0 or later is needed` |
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
- **Compare the release commit with its parent** to find the released Projects. "Has no
  tag yet" would also tag a Project that never had a release.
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
- **Depends on notch 0.2.0 being released.** Until then tests run against a build of
  notch-cli's `develop`.
- **Reading, the release commit** is the newest commit of the pull request, following first
  parents, whose subject starts with `chore(release): `. Commits added on top of it are
  released with it. Without such a commit, or when it changes no Version, `release` fails:
  `the release pull request has no new Version`. A Project it adds is not released.
- **Reading, checkouts.** The actions work in a clone of their own under `RUNNER_TEMP`, and
  leave the job's checkout and `PATH` alone.
- **Reading, a fork's `release/next`.** `release-pr` never edits or closes a pull request
  that comes from another repository.
- **Reading, warnings.** Both lines of notch's missing tag warning count. In the body, the
  prefixes `notch: ` and `warning: ` are left out, and a Project's name stays.
- **Reading, a body that is too long.** A replaced section keeps its heading. Release notes
  have a limit too, 125,000 characters. Longer ones become a link to the `CHANGELOG.md` at
  the Version tag.
- **Reading, `pull-request`** is empty after an out-of-date pull request is closed.
- **Reading, the back-merge** is tried once and then up to three times more. After that the
  action fails: `cannot push the merge of <production-branch> into <development-branch>`.
- **Reading, a rollback that fails** gives `cannot make <tag> a draft again` for each
  GitHub release that stays published, besides the first error.
- **Reading, `publish` with `[]`** does nothing and succeeds.
- **Reading, a prerelease of notch 0.2.0** is older than 0.2.0, and is refused.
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
- [ ] A body of exactly 65,536 characters is kept. One more replaces the last section by a link.

`release`

- [ ] One root Project gets an annotated `v0.2.0` on the merge commit, a published
      GitHub release marked as the latest, and a back-merge.
- [ ] Two of three Projects changed: two tags on the merge commit, two GitHub releases
      with their own notes, and none for the third, also when it never had a tag.
- [ ] `projects` holds the five fields for each, with `path` `.` for a root Project.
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
- [ ] A notch before 0.2.0 fails with its message.
- [ ] The tests pass on Linux and macOS.
- [ ] This repository releases its own 1.0.0, and `v1` points at it.
