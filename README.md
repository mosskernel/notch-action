# notch-action

GitHub actions for [notch](https://github.com/mosskernel/notch-cli). They install it in
your CI, and version and release the projects in a repository, whether it holds one Project
or a Workspace of twenty. You can use `install` without the other three.

| Action       | When                                  | Does |
|--------------|---------------------------------------|------|
| `install`    | in any job that runs `notch`          | puts a released notch on the `PATH` of all later steps in the job |
| `release-pr` | on each push to `develop`             | rebuilds `release/next` with the new Versions and Changelogs, and opens or updates its pull request into `master` |
| `release`    | when that pull request merges         | tags the new Versions and creates their GitHub releases |
| `publish`    | after your own build jobs, if you have any | publishes the draft GitHub releases and merges `master` back into `develop` |

## Running Targets in CI

`install` makes `notch` available to all later steps of the job:

```yaml
jobs:
  test:
    strategy:
      matrix:
        os: [ubuntu-latest, macos-latest, windows-latest]
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v7
      - uses: mosskernel/notch-action/install@v1
      - run: notch run test
```

It installs the latest published release. To stay on one Version, or to avoid a broken
release, pin it:

```yaml
      - uses: mosskernel/notch-action/install@v1
        with:
          notch-version: 0.3.0
```

It works on Linux (x86_64 and arm64), macOS (arm64) and Windows (x86_64), and needs no
checkout, token or permissions of its own. The checkout above is for `notch run test`.

## Before you start

This section is for `release-pr`, `release` and `publish`. `install` needs none of it.

- **Branches:** work lands on `develop`, with
  [Conventional Commits](https://www.conventionalcommits.org/), and releases land on
  `master`. The names are inputs. `release/next` belongs to the actions, which force-push it.
- **A Project file:** `notch.toml` in the repository root, or `notch-workspace.toml` for
  several Projects.
- **A token**, in the secret `RELEASE_TOKEN`: a fine-grained personal access token for the
  repository with read and write access to *Contents* and *Pull requests*. It must be
  allowed to push to `develop`, for the merge back. Don't use the default `GITHUB_TOKEN`:
  what it pushes starts no workflows, so CI wouldn't run on the release pull request.
- **Merge commits:** always merge the release pull request with a merge commit. `release`
  refuses one that was squashed or rebased, because `develop` and `master` would no longer
  share their history.
- **notch 0.2.0 or later**, for `release-pr`. It installs the latest notch itself, for its
  own use only. A Main Project needs 0.5.0 or later, which also matters if you pin
  `notch-version`; everything else still needs 0.2.0. `release` and `publish` don't use
  notch.
- **A Linux or macOS runner** with `git`, `jq` and `gh`. GitHub's own runners have them.

## Without build steps

`.github/workflows/release-pr.yml`:

```yaml
name: Release pull request

on:
  push:
    branches: [develop]

permissions: {}

concurrency:
  group: release-pr
  cancel-in-progress: true

jobs:
  release-pr:
    runs-on: ubuntu-latest
    steps:
      - uses: mosskernel/notch-action/release-pr@v1
        with:
          token: ${{ secrets.RELEASE_TOKEN }}
```

`.github/workflows/release.yml`:

```yaml
name: Release

on:
  pull_request:
    types: [closed]
    branches: [master]

permissions: {}

concurrency:
  group: release
  cancel-in-progress: false

jobs:
  release:
    if: github.event.pull_request.merged && github.event.pull_request.head.ref == 'release/next'
    runs-on: ubuntu-latest
    steps:
      - uses: mosskernel/notch-action/release@v1
        with:
          token: ${{ secrets.RELEASE_TOKEN }}
```

The actions make their own clone, so these workflows need no `actions/checkout`.

## With build steps

Keep the same `release-pr.yml`. In `release.yml`, give `release` the input `draft: true`,
run any jobs you like, and end with `publish`:

```yaml
name: Release

on:
  pull_request:
    types: [closed]
    branches: [master]

permissions:
  contents: read

concurrency:
  group: release
  cancel-in-progress: false

jobs:
  release:
    if: github.event.pull_request.merged && github.event.pull_request.head.ref == 'release/next'
    runs-on: ubuntu-latest
    outputs:
      projects: ${{ steps.release.outputs.projects }}
    steps:
      - id: release
        uses: mosskernel/notch-action/release@v1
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
      - uses: mosskernel/notch-action/install@v1
      - name: Build and upload
        env:
          GH_TOKEN: ${{ secrets.RELEASE_TOKEN }}
          TAG: ${{ matrix.project.tag }}
          FOLDER: ${{ matrix.project.folder }}
        run: |
          # Your own build, here a Target `package` that writes archives with a name for each system.
          notch --file "$FOLDER/notch.toml" run package
          gh release upload "$TAG" "$FOLDER"/dist/* --clobber

  publish:
    needs: [release, build]
    runs-on: ubuntu-latest
    steps:
      - uses: mosskernel/notch-action/publish@v1
        with:
          token: ${{ secrets.RELEASE_TOKEN }}
          projects: ${{ needs.release.outputs.projects }}
```

A job for one Project of a Workspace runs only when that Project is released with:

```yaml
if: contains(fromJSON(needs.release.outputs.projects).*.name, 'core')
```

When such a job is skipped, GitHub also skips the jobs that need it. Let `publish` run
anyway, but not after a failure:

```yaml
if: ${{ !failure() && !cancelled() && needs.release.result == 'success' }}
```

All GitHub releases are published, or none. While a build fails, they stay drafts.
**After any failure, rerun the failed jobs:** each action does only what is left.

## Several Projects

With a `notch-workspace.toml` in the repository root, the actions version every Member. All
Projects with something to release share one pull request, and each gets its own
Changelog, Version tag and GitHub release.

GitHub marks one release per repository as the latest. To mark a Member of a Workspace as
its Main Project, add `main = true` to that Member's `notch.toml`:

```toml
# libs/core/notch.toml
[project]
name = "core"
version = "1.2.0"
main = true
```

Its release becomes the latest, so `/releases/latest` leads to it. Releases of other
Projects and prereleases leave the latest as it was. A repository can have one Main Project;
without one, no release is marked. A repository with only a root Project needs no mark.

The mark needs notch 0.5.0 or later, which also matters if you pin `notch-version`.
Everything else still needs 0.2.0.

## Inputs

| Input                | Actions                            | Default        | Meaning |
|----------------------|------------------------------------|----------------|---------|
| `token`              | `release-pr`, `release`, `publish` | required       | the token described above |
| `notch-version`      | `install`, `release-pr`            | the latest     | the exact Version of notch to install, without `v`; for `release-pr`, 0.2.0 or later (0.5.0 or later for a Main Project) |
| `production-branch`  | `release-pr`, `release`, `publish` | `master`       | where releases land |
| `development-branch` | `release-pr`, `release`, `publish` | `develop`      | where work lands |
| `release-branch`     | `release-pr`, `release`            | `release/next` | the branch that the actions own and force-push |
| `draft`              | `release`                          | `false`        | stop after creating draft GitHub releases, for `publish` to finish |
| `projects`           | `publish`                          | required       | the `projects` output of `release` |

If you change a branch name, give it to every action that has the input, and change it in
the workflows' `on:` and `if:` too.

## Outputs

| Output         | Actions                 | Meaning |
|----------------|-------------------------|---------|
| `changed`      | `release-pr`            | whether there is something to release, `true` or `false` |
| `pull-request` | `release-pr`            | the number of the release pull request, or empty |
| `projects`     | `release-pr`, `release` | the Projects that get a new Version, as a JSON array |

`projects` is `[]` when there is nothing to release. Each Project in it has seven keys:

```json
[
  {
    "name": "core",
    "folder": "libs/core",
    "previous_version": "1.2.0",
    "version": "1.3.0",
    "bump": "minor",
    "tag": "core@1.3.0",
    "main": true
  }
]
```

`folder` is relative to the repository root, and `.` for the root itself. `main` is
whether the Project file has `main = true`.

## Developing

You need Bash and Python 3, on Linux or macOS.

```sh
bash scripts/install-notch.sh
notch run dev-setup
notch run test
```

`scripts/install-notch.sh` installs the latest released notch in `~/.local/bin`, which must
be on your `PATH`. Run it again to update notch; this repository needs 0.5.0 or later.
`notch run dev-setup` puts the lint tools in `.tools/` and sets up the git hooks.
`notch project` lists the targets you can run.

## License

[MIT](LICENSE)
