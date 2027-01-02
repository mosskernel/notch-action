# Plan: Latest release in a Workspace

- **Spec:** [0003](../specs/0003-latest-release-in-a-workspace.md)
- **Branch:** `feat/main-project`
- **Status:** Draft

## Tree

```
core ─┬─► A. release-pr tests ─┐
      ├─► B. Publishing ───────┼─► integration
      └─► C. Documentation ────┘
```

## Before you start

Task A and the integration need a notch that knows `main`, from spec 0018 of notch-cli. No release has it yet: 0.4.0
refuses the key. Until one does, build the branch `feat/main-project` of notch-cli and put that notch first on the
`PATH`. The core, B and C don't need it.

CI installs the latest released notch, so its job `check` fails on this branch from task A until notch-cli has
released `main`. Don't merge before that.

## Core contract

**Frozen files.** No task edits these:

| File | Change |
|------|--------|
| `scripts/release-commit.sh` | `released_projects` gives a seventh key after `tag`: `main: (.main // false)`. The comment at the top lists it, and says that it is absent in the trailer of an older `release-pr`. `read_release_commit` doesn't change: it already keeps every key and doesn't need this one. |
| `tests/support.sh` | The two helpers below. |
| `tests/release_commit_test.sh` | The test of the six keys becomes one of seven, with `main` true, false and absent in notch's document, and the key right after `tag`. A trailer with `main` and one without are each read back unchanged. |

Helpers in `tests/support.sh`:

- `mark_main <folder>`: adds `main = true` below `version` in that folder's `notch.toml` on the development branch, commits it as
  `chore: mark the main project` and pushes it. It starts from `update_work`, as `commit_file` does. notch gives no
  Version for a `chore`.
- `require_main_notch`: ends the test script when the notch on the `PATH` is missing or doesn't know `main`, and says to run
  `make dev-setup`, as `require_json_notch` does. Detect it with `notch project` in a folder of `$tests_dir` with a marked
  Project file: that needs no git repository. `require_json_notch` stays until the integration.

`tests/release_pr_test.sh` gets only `"main":false` in its two expected `projects` here. After that it is A's.

- **Verify:** `notch run test` and `notch run lint`, also with notch 0.4.0. In a scratch test script, `mark_main libs/core`
  after `create_workspace` changes one line on `develop`, and `require_main_notch` refuses notch 0.4.0.
- [ ] Done

## Tasks

Every task: follow `CODING_STANDARDS.md` (Bash 3.2, and options that both GNU and BSD tools have), write the tests first, and
read the spec with its Decisions.

### A. `release-pr` passes the mark on

- **Needs:** core
- **Owns:** `tests/release_pr_test.sh`
- **Brief:** Tests only; the core has the code. If one fails because of the core, report it instead of changing the core.
  Call `require_main_notch` instead of `require_json_notch`. Add tests for:
  - A Workspace with `mark_main libs/core` and a `feat` in `libs/core`, which also releases `api`: the exact `projects`, with
    `"main":true` for `core` and `"main":false` for `api`, each right after `tag`, and a trailer that equals the output.
  - A marked root Project, `mark_main .`: `"main":true`. The existing first test covers the unmarked one.
  - Two marked Members, `libs/core` and `docs`, with something to release: exit 1, an `::error::` line that holds
    `projects 'core' and 'docs' are both marked as main in one repository`, and `assert_nothing_changed`.
- **Verify:** `bash tests/release_pr_test.sh` with a notch that knows `main`; `notch run lint`
- [ ] Done

### B. The Main Project is published last, as the latest

- **Needs:** core
- **Owns:** `scripts/publishing.sh`, `tests/publish_test.sh`, `tests/release_test.sh`
- **Brief:** "Publishing" under the spec's Contract, in `publish_releases`. `publish.sh` and `release.sh` both call it and don't
  change.
  - Order the Projects with jq's `sort_by(.main == true)`, which is stable, so the others keep Member order. Give the loop
    `.main == true` as a third field. A missing `main`, `false`, `"true"` and `1` all mean unmarked.
  - Pass `--latest` when the Version isn't a prerelease, and either `is_workspace` is false or the Project is marked. Pass
    `--latest=false` otherwise. Update the function's comment with both rules.
  - Leave the rest alone: the check of every Project before the first change, published releases, and the rollback.
  - Tests in `publish_test.sh`, where the `projects` are written by hand and no notch runs. Use `core` as the marked Project,
    because it is first in Member order, and first publish an earlier `core@1.2.1` as the latest where the spec speaks of an
    earlier latest release:
    - `core` and `api` released: `core` is the latest. Do this with `publish.sh`, and with `release.sh` without `draft` after
      `push_release` and `merge_release`.
    - Only `api` released, and a prerelease of `core`: the earlier release stays the latest, and the new one is published.
    - No Project marked, with `main` false, absent, `"true"` and `1`: none is the latest.
    - A root Project with `main` true, false and absent is the latest; its prerelease with `main` true isn't.
    - Publishing `api` fails: both are drafts, the earlier release is still the latest, and `core` was never published. Prove the last
      with a `fail_gh` pattern for `core` that is still in `$FAKE_GITHUB/failures` afterwards; remove it before the rerun. The
      rerun publishes both, with `core` as the latest.
    - Publishing `core` fails, with `fail_gh` and with `fail_gh_late`: both are drafts, and a rerun publishes both, with `core`
      as the latest.
  - Test in `release_test.sh`: `projects` equals a trailer that has `main`, true and false. The existing test covers one
    without. Tags and drafts are still created in Member order when the first Project is marked.
- **Verify:** `bash tests/publish_test.sh`, `bash tests/release_test.sh`, `notch run lint`
- [ ] Done

### C. The documentation explains the mark

- **Needs:** core
- **Owns:** `README.md`, `release-pr/action.yml`, `release/action.yml`, `docs/specs/0001-release-actions.md`
- **Brief:**
  - README, "Several Projects": replace the paragraph that says no release is marked. Show `main = true` in a Member's
    `notch.toml`. Say that its release becomes the latest, so `/releases/latest` leads to it; that releases of other
    Projects and prereleases leave the latest as it was; that a repository can have one Main Project; and that without one no
    release is marked. A repository with only a root Project needs no mark.
  - Say there and under "Before you start" that the mark needs notch 0.5.0 or later, which also matters for a pinned
    `notch-version`. Everything else still needs 0.2.0. The integration checks the number.
  - README, "Outputs": seven keys, with `"main"` after `"tag"` in the example, and what it means.
  - Both `action.yml` files: add `main` to the keys in the description of `projects`. Nothing else changes there.
  - Spec 0001, "The latest release": one line that says spec 0003 changes this for a Workspace with a Main Project.
- **Verify:** `notch run lint`; read it against the spec's Contract
- [ ] Done

## Integration

- **Wires:** nothing in the scripts. In `tests/release_flow_test.sh`, with `require_main_notch`:
  - A new test: `mark_main libs/core`, a `feat` in `libs/core`, and the flow without `draft` up to the back-merge. `core` is
    the latest. Then release only `docs`: `core` is still the latest.
  - `workspace_flow` marks `libs/core` too. The drafts are still created in Member order, but `gh release edit core@1.3.0` now
    comes after those of `api` and `docs`, and `core@1.3.0` is the latest in the result, also after each failing step.

  Then remove `require_json_notch` from `tests/support.sh`. Look up which release of notch-cli first has `main`, and
  correct 0.5.0 in the README when it is another. Tick the criteria in the spec.
- **Verify:** `notch run test` and `notch run lint` with a notch that knows `main`, and for the acceptance criteria:

| Criteria | Proof |
|----------|-------|
| `projects` and the trailer with a marked and an unmarked Member; a root Project; two marked Members | `bash tests/release_pr_test.sh` |
| A document of notch without `main` | `bash tests/release_commit_test.sh` |
| `projects` of `release` equals the trailer, with and without `main` | `bash tests/release_test.sh` |
| Which release is the latest, and both failures with their reruns | `bash tests/publish_test.sh` |
| The whole flow | `bash tests/release_flow_test.sh` |
| README | read it against the spec |
| CI on Linux and macOS | the job `check`, once the notch release with `main` is out |

- [ ] Done

## Deviations
