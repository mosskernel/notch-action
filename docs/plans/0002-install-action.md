# Plan: Install action

- **Spec:** [0002](../specs/0002-install-action.md)
- **Branch:** `feat/install-action`
- **Status:** In progress

## Tree

```
core ─┬─► A. CI job ─┬─► integration
      └─► B. README ─┘
```

## Core contract

The action itself. It is small enough that a stub would be no smaller, and both tasks
depend on its path, input and folder.

- **Files:** `install/action.yml`
- **Symbols:**
  - the action `./install`, `name: Install notch`, with a `description`
  - the input `notch-version`, default `""`, not required; no outputs
  - the folder `$RUNNER_TEMP/notch`
- **Brief:** One composite step with `shell: bash`, laid out as in `release-pr/action.yml`.
  It sets `NOTCH_VERSION: ${{ inputs.notch-version }}` through `env:`, always, so that a
  caller's own `NOTCH_VERSION` has no effect. It runs
  `$GITHUB_ACTION_PATH/../scripts/install-notch.sh` with `NOTCH_INSTALL_DIR` set to the
  folder, and then appends the folder to `$GITHUB_PATH`. The two are separate commands, so
  a failed install ends the step before the `PATH` changes. Quote every path: on Windows
  they hold backslashes. `scripts/install-notch.sh` stays unchanged.
- **Verify:** `notch run lint` and `notch run test` pass. The step's `run` text, put in a
  file and run with `bash --noprofile --norc -eo pipefail`, with `RUNNER_TEMP`,
  `GITHUB_PATH` (an empty file) and `GITHUB_ACTION_PATH` (the `install` folder) set to
  absolute paths, gives:
  - `NOTCH_VERSION=` : the latest notch in the folder, and the folder in `GITHUB_PATH`
  - `NOTCH_VERSION=0.2.0` : the same with 0.2.0
  - `NOTCH_VERSION=999.0.0` : exit 1, `install-notch: cannot download …`, and an empty `GITHUB_PATH`
- [x] Done

## Tasks

### A. CI proves the action on all three systems

- **Needs:** core
- **Owns:** `.github/workflows/ci.yml`, `tests/check-install.sh`, `AGENTS.md`
- **Brief:**
  - `tests/check-install.sh <version>` fails, with a line on stderr that says what is wrong,
    unless `notch --version` prints `notch <version>` and `command -v notch` is the file
    `$RUNNER_TEMP/notch/notch`. Compare files with `-ef`, because Windows writes the same
    path in two ways, and drop a `\r` from the output. The name doesn't end in `_test.sh`,
    so `notch run test`, which uses no network, leaves it alone.
  - A new job `install` in `ci.yml`, next to `check`, which doesn't change. It has a
    matrix of `ubuntu-latest`, `macos-latest` and `windows-latest`, `fail-fast: false`,
    `defaults.run.shell: bash` (Windows would use PowerShell), and `NOTCH_VERSION: 0.1.0`
    in the job's `env`, which the action must ignore. Its steps:
    1. `actions/checkout@v7`.
    2. Put a decoy on the `PATH`: an executable script `notch` in `$RUNNER_TEMP/decoy`,
       that folder added to `GITHUB_PATH`.
    3. `./install` with `999.0.0`, an `id` and `continue-on-error: true`.
    4. Check that its `outcome` (not `conclusion`) is `failure`, and that no entry of
       `PATH` ends in `/notch`.
    5. `./install` without `with:`, then `check-install.sh` with the latest Version.
    6. `./install` with `0.2.0`, then `check-install.sh 0.2.0`.
    7. `./install` with an empty `notch-version`, then `check-install.sh` with the latest.

    In this order each install changes the Version, so none can pass on the previous one's
    work. Get the latest Version from
    `gh release view -R mosskernel/notch-cli --json tagName --jq .tagName`, with `GH_TOKEN`
    from `github.token`, and not from the script under test.
  - Give every check an explicit failure, such as `|| { echo "…" >&2; exit 1; }`. In
    macOS's Bash 3.2, `set -e` doesn't stop at a failed `[[ ]]`.
  - In `AGENTS.md`, where it names the repository variable `NOTCH_VERSION`, add that the CI
    job `install` ignores it and fails while the latest release is broken.
- **Verify:** `notch run lint`, `notch run test`
- [ ] Done

### B. The README documents the action

- **Needs:** core
- **Owns:** `README.md`
- **Brief:** Written for a repository that may use only `install`.
  - Add `install` to the table of actions, and cover it in the introduction.
  - A section on running Targets in CI, with the spec's two examples: the matrix workflow
    and the pinned Version. It says that notch is there for all later steps of the job,
    which platforms are supported (Linux on x86_64 and arm64, macOS on arm64, Windows on
    x86_64), and that it needs no checkout, token or permissions.
  - "Before you start" holds for the other three actions only: say so, and correct "the
    other two actions don't use it" now that there are four.
  - In the inputs table, `token`, `production-branch` and `development-branch` are no longer
    for "all" actions. `notch-version` is for `install` and `release-pr`; the minimum of
    0.2.0 holds only for `release-pr`. Say that it is an exact Version without `v`.
- **Verify:** `notch run lint`; every input and default matches `install/action.yml`
- [ ] Done

## Integration

- **Wires:** nothing; the CI job already uses the action by its path. Pushing the branch
  starts CI, so ask the user before the push.
- **Verify:**
  - Latest, pinned, `PATH` order and failed install, on each system: the three `install`
    jobs pass, by `gh run watch <run> --exit-status`.
  - The failure's message: `gh run view <run> --log | grep 'install-notch: cannot download'`
    has a line for each of the three jobs.
  - `release-pr` leaves the pinned notch alone: `grep -n RUNNER_TEMP */action.yml` shows
    `notch` for `install` and `notch-action/bin` for `release-pr`, which adds nothing to
    `GITHUB_PATH`.
  - `notch run lint` and `notch run test` pass, and
    `git diff --exit-code develop -- scripts/install-notch.sh` is empty.
  - The README has the example, the input and the platforms: by reading it.
  - Then set the spec's status, there and in `docs/specs/README.md`, to `Implemented`, and
    delete this plan before the merge.
- [ ] Done

## Deviations

None yet.
