# notch-action

GitHub actions that version and release the projects in a repository with
[notch](https://github.com/twanman1412/notch-cli): one keeps a release pull
request open, and one makes the release when that pull request merges.

**Nothing is released yet.** The specs in [docs/specs/](docs/specs/README.md)
describe what is being built.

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
