# 0003. Latest release in a Workspace

- **Status:** Implemented
- **Date:** 2027-01-02

Builds on [spec 0001](0001-release-actions.md), and on notch-cli's
[spec 0018](https://github.com/mosskernel/notch-cli/blob/develop/docs/specs/README.md), which lets a Project file
say `main = true`. Terms such as Project, Member and Main Project are those of
[notch-cli's glossary](https://github.com/mosskernel/notch-cli/blob/develop/GLOSSARY.md).

## Problem

GitHub marks one release per repository as the latest. Its page shows that one first, and `/releases/latest`, which
install scripts use, leads to it. In a Workspace the actions mark none, because nothing told them which Project is
the product. Install scripts for such a repository can't use that link.

Done means that the release of the Main Project becomes the latest one, and that releases of other Projects leave the
latest as it was.

## Behaviour

A Workspace marks its main Project in that Project's own file. The workflows don't change:

```toml
# kernel/notch.toml
[project]
name = "axon"
version = "0.2.0"
main = true
```

| The release pull request has | The latest release is then |
|------------------------------|----------------------------|
| `axon` 0.3.0 and `cursor` 0.2.0 | `axon@0.3.0` |
| only `cursor` 0.2.1 | still `axon@0.3.0` |
| `axon` 1.0.0-rc.1 | still `axon@0.3.0`, because GitHub refuses a prerelease as the latest |

Moving the mark to another Project has no effect until that Project's next release. Removing it leaves the latest
release as it was.

In a Workspace without a Main Project no release is marked, as before. In a repository with only a root Project each
new release that isn't a prerelease becomes the latest, as before, whether or not the Project is marked.

## Out of scope

- An input that names the Project. Spec 0001 kept that possible, and the mark in `notch.toml` replaces it.
- A warning when a Workspace has no Main Project.
- Showing in the release pull request which Project is the main one.
- Changing releases that are already published, for example right after a Project is marked.

## Contract

### `projects`

Each object in the `projects` output of `release-pr` and `release`, and in the `Notch-Release` trailer, gets a seventh
key, after `tag`:

| Key | Type | Meaning |
|-----|------|---------|
| `main` | boolean | whether the Project file has `main = true` |

```json
[{ "name": "axon", "folder": "kernel", "previous_version": "0.2.0", "version": "0.3.0", "bump": "minor", "tag": "axon@0.3.0", "main": true }]
```

- `release-pr` copies it from notch's document, and writes `false` when an older notch leaves it out.
- `release` gives the trailer as it is, so `main` is absent when an older `release-pr` wrote it.
- `release` and `publish` accept a Project without `main`. Only the value `true` marks one.

### Publishing

This holds for `publish`, and for `release` without `draft`.

- A release is published as the latest when its Version is not a prerelease, and the repository either has no
  Workspace file at its root or the Project has `main: true`. Any other is published with `--latest=false`.
- The Main Project is published last, and the others in Member order. Tags, drafts and `projects` keep Member order.
- As before, a release that is already published is left alone, and when publishing one fails, those published in this
  run become drafts again.

There are no new inputs, outputs or error messages. Two Main Projects, or `main` with a notch that doesn't know it,
make notch exit 3. `release-pr` then fails with notch's message, as for any invalid Project file.

## Decisions

- **The mark travels in the trailer**, like everything else about a release. `release` and `publish` then still need
  neither notch nor a TOML parser.
- **The Main Project goes last.** A failure at another Project then happens before the latest release moves. In the
  other order, a rollback would make the new latest release a draft, and which one GitHub shows after that is not up to us.
- **A missing `main` means `false`.** notch 0.2.0 or later keeps working, and so does a release pull request that is
  open while the actions are upgraded. Only a repository that uses `main` needs a notch that knows it.
- **A root Project needs no mark.** Requiring one would stop the latest release from moving in every repository that
  uses the actions now.
- **Merged after the notch release that has `main`.** The tests of `release-pr` run the real notch, and CI installs the
  latest released one, which refuses the key until then.
- **Replaces the rule of spec 0001** that no release in a Workspace is marked. Spec 0001 keeps its text, and gets a line
  under "The latest release" that points here.
- **No ADR.** One optional key is added, and it follows from spec 0001.
- **Known limitation:** when publishing the Main Project itself fails after GitHub did publish it, it becomes a draft
  again, and GitHub chooses the latest release until a rerun.
- **Not tried on GitHub:** as in spec 0001, the marks are only tested against a fake `gh`.

## Acceptance criteria

`release-pr`

- [x] In a Workspace with a marked `axon` and an unmarked `cursor`, both with something to release, `projects` has
      `"main":true` and `"main":false`, right after `tag`, and the trailer equals it.
- [x] A repository with only an unmarked root Project gives `"main":false`, and with a marked one `"main":true`.
- [x] A document of notch without `main` gives `"main":false` for each Project.
- [x] Two marked Members fail with notch's message, and nothing is pushed.

`release` and `publish`

- [x] `projects` of `release` equals the trailer, also when that has no `main`.
- [x] With `axon` marked and both released, `axon` is the latest, also when it comes first in Member order, and both
      with and without `draft`.
- [x] With only `cursor` released, the earlier release of `axon` is still the latest.
- [x] A prerelease of a marked `axon` is published, and the earlier latest release stays the latest.
- [x] In a Workspace where no Project is marked, or where `main` is absent, no release becomes the latest.
- [x] A root Project becomes the latest with `main` true, false and absent. Its prerelease doesn't.
- [x] When publishing `cursor` fails, `axon` was never published, all are drafts, and the earlier latest release is
      still the latest. A rerun publishes both, with `axon` as the latest.
- [x] When publishing `axon` fails, both are drafts afterwards. A rerun publishes both, with `axon` as the latest.

All

- [x] The whole flow, from a push to `develop` with a marked Member to the back-merge, makes its release the latest.
- [x] The README says how to mark the Main Project and which notch that needs, and lists `main` under `projects`.
