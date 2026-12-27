# Coding Standards: Bash

These rules apply to all shell code in this repository, including scripts inside
workflow and action files. If something isn't covered here, follow the
[Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html).

## Formatting

- **Indentation:** 4 spaces, no tabs. `case` branches are indented too.
- **Line length:** no hard limit. Break long lines where that reads better.
- **Redirects:** a space after the operator: `> "$file"`, `2> /dev/null`.
- **Blocks:** `; then` and `; do` go on the same line as `if`, `for` and `while`.

`shfmt` enforces these, with the settings in `.editorconfig`.

## Guard clauses

A guard clause leaves early and stays on one line. Put a blank line after a group
of them:

```bash
[[ -n $version ]] || fail "no version given"
[[ $url == */tag/v?* ]] || return 1

echo "${url##*/tag/v}"
```

## Vertical spacing

- Separate logical steps inside a function with a blank line.
- Put one blank line between functions, and never more than one in a row.

## Naming

| Kind                          | Style              | Example            |
|-------------------------------|--------------------|--------------------|
| Functions and variables       | `snake_case`       | `detect_platform`  |
| Environment variables         | `UPPER_SNAKE_CASE` | `NOTCH_VERSION`    |
| Scripts                       | `kebab-case.sh`    | `install-notch.sh` |
| Tests                         | `snake_case_test.sh` | `install_notch_test.sh` |

## Language rules

- Start every script with `#!/usr/bin/env bash` and `set -euo pipefail`.
- Only use what macOS's Bash 3.2 has: no associative arrays, `mapfile`, or `${name,,}`.
- Only use options that both GNU and BSD tools have.
- Use `[[ ]]`, not `[ ]`, and `$( )`, not backticks. Git hooks are POSIX `sh`, and use `[ ]`.
- Quote every expansion, except inside `[[ ]]` and plain assignments.
- Declare variables in functions `local`. Assign a command's output on a separate line
  from `local`, or its failure is lost.
- Pass GitHub expressions to scripts through `env:`. Never put `${{ }}` inside `run:`,
  where a value such as a branch name could run as code.
- Print errors on stderr, and say what failed.
- Silence a ShellCheck finding only on its own line, with the reason.

## Comments

Start each script with what it does and the environment variables it reads. Comment
a function when its name and arguments don't say it all.

## Tests

Tests are Bash scripts that need no network. Every function named `test_*` runs in
its own subshell and folder. Use real git repositories, and replace only what reaches
the network, such as `gh` and `curl`, with a fake on the `PATH`.
