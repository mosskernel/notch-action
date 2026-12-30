# 0002. Install action

- **Status:** Implemented
- **Date:** 2026-12-30

Terms such as Target and Version are those of
[notch-cli's glossary](https://github.com/mosskernel/notch-cli/blob/develop/GLOSSARY.md).

## Problem

A repository that runs its Targets in CI, with `notch run test` for example, has to
install notch there first. It must copy `install-notch.sh` and `platform.sh`, choose an
install folder and add that to `GITHUB_PATH`. notch-cli and this repository both do so by
hand, and every further repository would copy it again and then drift.

`release-pr` does install notch, but only for itself: the job's other steps can't use it.

Done means that one step, without any copied script, makes `notch` available to the rest
of the job.

## Behaviour

A fourth composite action, `install`, puts a released notch on the `PATH` of all later
steps in the job:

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

It installs the latest published release. A repository that wants a fixed one, or has to
avoid a broken release, pins it:

```yaml
      - uses: mosskernel/notch-action/install@v1
        with:
          notch-version: 0.3.0
```

It works on every platform that notch is released for: Linux on x86_64 and arm64, macOS on
arm64 and Windows on x86_64. It needs no checkout, no token and no permissions.

## Out of scope

- Running Targets. That stays in the repository's own steps.
- Version ranges, such as `0.3` or `^0.3.0`, and reading the Version from a file.
- Caching notch between jobs.
- Building notch from source on a platform without a release, such as macOS on x86_64.
- An output with the installed Version. The log names it.
- Windows for the other three actions.

## Contract

The action is `install/action.yml`, used as `mosskernel/notch-action/install@v1`.

### Inputs

| Input           | Default    | Meaning |
|-----------------|------------|---------|
| `notch-version` | the latest | the exact Version to install, without `v`; empty means the latest published release |

There are no outputs.

### Effects

- notch is installed in `$RUNNER_TEMP/notch`, as `notch`, or `notch.exe` on Windows.
- That folder is added to `GITHUB_PATH`, so later steps find this notch before any other
  on the machine. This happens only after the install succeeded.
- Nothing else changes: not the checkout, and not a notch that is installed elsewhere.

### `scripts/install-notch.sh`

The action runs this script as it is. `NOTCH_VERSION` is the input, and
`NOTCH_INSTALL_DIR` the folder above.

### Errors

The step fails with the script's one line on stderr, `install-notch: <reason>`, and the
`PATH` stays as it was. The reasons a caller can meet are:

| Problem | Reason |
|---------|--------|
| no such Version, or a failed download | `cannot download <url>` |
| the latest release can't be determined | `cannot find the latest release` |
| no release for this platform | `no release for <platform>; build from source with cmake` |
| the archive is damaged | `checksum mismatch for <archive>` |

## Decisions

- **Named `install`**, a plain verb like `release` and `publish`, and not `setup`, which
  other vendors' actions use.
- **The input is `notch-version`**, as in `release-pr`, with the same meaning.
- **The latest release by default**, as in `release-pr` and in this repository's own CI. A
  broken notch release can therefore break a caller's CI. The input is the way back.
- **Windows too**, unlike the other actions, because the script and notch's releases
  already support it, and CI is where a repository builds for Windows.
- **A folder in `RUNNER_TEMP`**, which GitHub empties for each job. A self-hosted
  runner keeps no old notch, and its user's own `~/.local/bin` is left alone.
- **Not the folder of `release-pr`**, `$RUNNER_TEMP/notch-action/bin`. In a job that uses
  both, `release-pr` would otherwise replace the notch that the caller pinned.
- **`release-pr` keeps running the script itself.** In a composite action, `uses: ./install`
  means a folder in the caller's repository. The full name would tie it to a published
  Version of this repository instead of the one it belongs to.
- **Only the input chooses the Version.** An environment variable `NOTCH_VERSION` in the
  caller's workflow has no effect, because the action always sets it from the input.
- **Tested in this repository's CI**, on all three systems. The tests in `tests/` use no
  network, and `install_notch_test.sh` already covers the script. The `check` job keeps
  using `make dev-setup`, which developers use too.
- **The CI job ignores the repository variable `NOTCH_VERSION`**, which the `check` job and
  `release-pr.yml` follow. It tests that the latest release gets installed, so it fails
  while that release is broken, also when the variable pins an earlier one.
- **CI checks a failed install by the step's outcome and the `PATH`.** A later step can't
  read an earlier one's log, so the message is checked by reading the log of the run once.

## Acceptance criteria

In this repository's CI, in a job that runs `uses: ./install` on `ubuntu-latest`,
`macos-latest` and `windows-latest`:

- [x] Without `notch-version`, or with an empty one, a later step runs `notch --version`
      and gets the latest published release.
- [x] With `notch-version: 0.2.0`, a later step runs `notch --version` and gets 0.2.0,
      also when `NOTCH_VERSION` is set to another Version in the job's environment.
- [x] In a later step, `command -v notch` gives the one in `$RUNNER_TEMP/notch`, also when
      another folder on the `PATH` holds a `notch`.
- [x] With `notch-version: 999.0.0`, the step fails, its log has
      `install-notch: cannot download`, and `GITHUB_PATH` didn't gain the folder.

Elsewhere:

- [x] After `install` with `notch-version: 0.2.0`, a `release-pr` step in the same job
      leaves `notch --version` at 0.2.0. Checked by reading that the folders differ.
- [x] `notch run lint` and `notch run test` pass, and `scripts/install-notch.sh` is unchanged.
- [x] The README lists `install` with an example, its input, and the platforms it supports.
