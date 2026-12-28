# notch-action

GitHub actions that version and release the projects in a repository with
[notch](https://github.com/twanman1412/notch-cli), whether it holds one Project or a
Workspace of twenty.

| Action       | When                                  | Does |
|--------------|---------------------------------------|------|
| `release-pr` | on each push to `develop`             | rebuilds `release/next` with the new Versions and Changelogs, and opens or updates its pull request into `master` |
| `release`    | when that pull request merges         | tags the new Versions and creates their GitHub releases |
| `publish`    | after your own build jobs, if you have any | publishes the draft GitHub releases and merges `master` back into `develop` |

## Before you start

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
- **notch 0.2.0 or later.** `release-pr` installs the latest notch itself, and the other
  two actions don't use it.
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
      - uses: twanman1412/notch-action/release-pr@v1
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
      - uses: twanman1412/notch-action/release@v1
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
      - name: Build and upload
        env:
          GH_TOKEN: ${{ secrets.RELEASE_TOKEN }}
          TAG: ${{ matrix.project.tag }}
          FOLDER: ${{ matrix.project.folder }}
        run: |
          # Your own build, which here writes archives with a name for each system.
          make -C "$FOLDER" package
          gh release upload "$TAG" "$FOLDER"/dist/* --clobber

  publish:
    needs: [release, build]
    runs-on: ubuntu-latest
    steps:
      - uses: twanman1412/notch-action/publish@v1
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

GitHub marks one release per repository as the latest. In a Workspace the actions mark
none, so `/releases/latest` doesn't work there.

## Inputs

| Input                | Actions                 | Default        | Meaning |
|----------------------|-------------------------|----------------|---------|
| `token`              | all                     | required       | the token described above |
| `notch-version`      | `release-pr`            | the latest     | the notch to install, 0.2.0 or later |
| `production-branch`  | all                     | `master`       | where releases land |
| `development-branch` | all                     | `develop`      | where work lands |
| `release-branch`     | `release-pr`, `release` | `release/next` | the branch that the actions own and force-push |
| `draft`              | `release`               | `false`        | stop after creating draft GitHub releases, for `publish` to finish |
| `projects`           | `publish`               | required       | the `projects` output of `release` |

If you change a branch name, give it to every action that has the input, and change it in
the workflows' `on:` and `if:` too.

## Outputs

| Output         | Actions                 | Meaning |
|----------------|-------------------------|---------|
| `changed`      | `release-pr`            | whether there is something to release, `true` or `false` |
| `pull-request` | `release-pr`            | the number of the release pull request, or empty |
| `projects`     | `release-pr`, `release` | the Projects that get a new Version, as a JSON array |

`projects` is `[]` when there is nothing to release. Each Project in it has six keys:

```json
[
  {
    "name": "core",
    "folder": "libs/core",
    "previous_version": "1.2.0",
    "version": "1.3.0",
    "bump": "minor",
    "tag": "core@1.3.0"
  }
]
```

`folder` is relative to the repository root, and `.` for the root itself.

## Developing

You need Bash, Python 3 and Make, on Linux or macOS.

```sh
make dev-setup
notch run test
```

`make dev-setup` installs the latest released notch in `~/.local/bin`, which must
be on your `PATH`, puts the lint tools in `.tools/`, and sets up the git hooks.
`notch project` lists the targets you can run.

## License

[MIT](LICENSE)
