# notch-action

GitHub composite actions, written in Bash and YAML, that version and release the
projects in a repository with [notch](https://github.com/mosskernel/notch-cli).

Follow CODING_STANDARDS.md for all code.

## Where things are

| File                  | Holds                                                        |
|-----------------------|--------------------------------------------------------------|
| `notch.toml`          | the Project file: the Targets, and the only place the Version is written |
| `CODING_STANDARDS.md` | how code is written here; `shfmt` enforces the layout        |
| `ARCHITECTURE.md`     | the module map (written by the `explore-codebase` skill)     |
| `GLOSSARY.md`         | the domain language (kept by the `glossary` skill); notch's own terms are in notch-cli's glossary |
| `docs/specs/`         | feature specs and their index, `docs/specs/README.md`        |
| `docs/adr/`           | architecture decisions and their index, `docs/adr/README.md` |
| `docs/reviews/`       | working reports of the `review` skill, ignored by git        |

`scripts/install-notch.sh`, `scripts/platform.sh` and `tests/install_notch_test.sh`
are copies from notch-cli. Fix them there first, then copy them again and run
`notch run format`.

## Branch flow

- `master` holds released code. Only the release pull request lands there, as a merge commit.
- `develop` holds integrated work. Feature branches `<type>/<kebab-summary>` start
  from `develop` and land on it as one squash commit with a Conventional Commit message.
- Releases are made by this repository's own actions. `release-pr.yml` keeps the pull
  request from `release/next` current. Merging it runs `release.yml`, which tags the
  Version, moves the major tag (`v1`), publishes the GitHub release and merges `master`
  back into `develop`. When a job fails, rerun the failed jobs.
- Never edit the Version, `CHANGELOG.md` or tags by hand, and never push to `release/next`:
  the next push to `develop` overwrites it.
- Both workflows need the secret `RELEASE_TOKEN`, described in the README.
- CI and `release-pr.yml` install the latest released notch. If that release is broken, set the GitHub
  repository variable `NOTCH_VERSION` to an earlier Version, 0.5.0 or later.
  The CI job `install` ignores that variable, and fails while the latest release is broken.

## Targets

`bash scripts/install-notch.sh` installs the latest released notch in `~/.local/bin`; run it
again to update notch. This repository needs notch 0.5.0 or later, for `main = true`.

`notch run dev-setup` installs the lint tools, pinned in `lint-requirements.txt`, and sets the
git hooks path. Run it again after the pins change.

| Target                | Does                                                       |
|-----------------------|------------------------------------------------------------|
| `notch run dev-setup` | sets the git hooks path and installs the lint tools        |
| `notch run test`      | runs every `tests/*_test.sh`                               |
| `notch run lint`      | runs shfmt, ShellCheck and actionlint                      |
| `notch run format`    | formats every script                                       |
| `notch run clean`     | removes `.tools/`                                          |
