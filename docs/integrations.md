# CI, Xcode and git hooks

Strata is one command with stable exit codes, so it fits anywhere a build can fail:

| Where | How | Feedback |
|-------|-----|----------|
| [GitHub Actions](#github-actions) | `strata check --format github` | annotations on the pull request's diff, plus code scanning via SARIF |
| [Any other CI](#other-ci-systems) | `--report junit=…` | failures in the CI's test report |
| [Pull-request comments](#a-graph-diff-on-every-pull-request) | `strata diff --format markdown` | what the branch changes in the graph |
| [Xcode build](#xcode-on-every-build) | Run Script phase, `--format xcode` | issues in Xcode, linked to the `import` |
| [Xcode menu, SwiftPM](#swiftpm-and-xcode-plugin) | `swift package strata` | issues in Xcode or the terminal |
| [Before each commit](#pre-commit-hook) | `scripts/pre-commit` | the commit is refused |

## Installing in CI

On macOS runners, download the release binary (a few seconds, no build). Until v0.1.0 is
released, build from source instead, as in the [README](../README.md#in-ci).

```sh
curl -sL https://github.com/pratikHan/module-dependency-graph-enforcement/releases/download/v0.1.0/strata-0.1.0-macos.tar.gz | tar xz
echo "$PWD/strata-0.1.0-macos/bin" >> "$GITHUB_PATH"   # GitHub Actions; elsewhere, add it to PATH
```

Each release lists SHA-256 checksums in `checksums.txt`. On Linux (Swift packages only),
build from source: `swift build -c release` in a clone of this repository.

## GitHub Actions

```yaml
name: Architecture
on: pull_request

permissions:
  contents: read
  security-events: write   # for the SARIF upload

jobs:
  strata:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0   # --since needs the history
      - name: Install Strata
        run: |
          curl -sL https://github.com/pratikHan/module-dependency-graph-enforcement/releases/download/v0.1.0/strata-0.1.0-macos.tar.gz | tar xz
          echo "$PWD/strata-0.1.0-macos/bin" >> "$GITHUB_PATH"
      - name: Check architecture
        run: strata check --since origin/${{ github.base_ref }} --format github --report sarif=strata.sarif
      - uses: github/codeql-action/upload-sarif@v3
        if: always()
        with:
          sarif_file: strata.sarif
```

- `--format github` prints workflow commands, which GitHub shows as annotations on the
  offending `import` lines in the pull request.
- `--since origin/<base>` fails only on violations the pull request adds. Without it, use a
  [baseline](commands.md#strata-baseline).
- The SARIF upload puts violations in the repository's *Security → Code scanning* tab, and
  tracks them across commits. It's optional; drop the last step and the
  `security-events` permission if you don't want it.

## Other CI systems

Every CI can read JUnit XML. Write one next to the human-readable output:

```sh
strata check --report junit=strata-junit.xml
```

Each rule becomes a test suite and each violation a test case: errors fail, warnings
pass with the warning attached, so the failure count matches the exit code. For example, in GitLab CI:

```yaml
architecture:
  tags: [macos]
  script:
    - strata check --since "origin/$CI_MERGE_REQUEST_TARGET_BRANCH_NAME" --report junit=strata-junit.xml
  artifacts:
    when: always
    reports:
      junit: strata-junit.xml
```

`--format json` (or `--report json=…`) gives the full result for your own tooling. The
exit code is what fails the job: `1` for violations, `2` when Strata couldn't run.

## A graph diff on every pull request

```yaml
      - name: Comment the module graph changes
        if: github.event_name == 'pull_request'
        env:
          GH_TOKEN: ${{ github.token }}   # needs `pull-requests: write`
        run: |
          strata diff origin/${{ github.base_ref }}...HEAD --format markdown > graph-diff.md
          gh pr comment ${{ github.event.pull_request.number }} --body-file graph-diff.md --edit-last \
            || gh pr comment ${{ github.event.pull_request.number }} --body-file graph-diff.md
```

Reviewers see which dependencies the branch adds, removes or changes, without reading
every `Package.swift` diff. `--edit-last` keeps one comment up to date instead of adding
one per push.

## Xcode, on every build

Add a **Run Script** build phase to one target, usually the app:

```sh
# Xcode's PATH doesn't include Homebrew.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
if command -v strata >/dev/null; then
    strata check "$SRCROOT" --format xcode
else
    echo "warning: Strata isn't installed, so the architecture wasn't checked."
fi
```

Then, **in the same target's build settings, set User Script Sandboxing to No**
(`ENABLE_USER_SCRIPT_SANDBOXING = NO`). It's on by default for new projects, and it only
lets a script read files listed as the phase's inputs; Strata reads the whole repository.
If it's on, Strata stops with an error that says so, rather than checking half a project.

`--format xcode` prints `path:line: error: …` lines, so violations appear in the Issue
navigator and next to the offending `import`. Errors fail the build. If the Xcode project
isn't at the repository root, pass the root instead: `"$SRCROOT/.."`.

Uncheck *Based on dependency analysis* so it runs on every build: Strata reads the whole
repository, which Xcode's dependency analysis can't see. Each run loads every package
manifest, so time it on your project; if it's too slow for every build, run it in CI and
the pre-commit hook instead.

## SwiftPM and Xcode plugin

Add Strata as a package dependency:

```swift
.package(url: "https://github.com/pratikHan/module-dependency-graph-enforcement", from: "0.1.0"),
```

```sh
swift package strata                       # strata check; violations are SwiftPM diagnostics
swift package strata explain A B           # any command
swift package --disable-sandbox strata baseline   # commands that write files need this
```

In an Xcode project that uses the package, right-click the project in the navigator and
choose **Strata**. Plugins can't write files without asking for permission on every run,
including read-only ones, so the plugin doesn't ask: `init`, `baseline` and `graph` to a
file need the command-line tool or `--disable-sandbox`.

## Pre-commit hook

[`scripts/pre-commit`](../scripts/pre-commit) refuses commits that add violations:

```sh
cp scripts/pre-commit .git/hooks/pre-commit && chmod +x .git/hooks/pre-commit
```

It runs only when the commit touches Swift or Objective-C sources, manifests, projects or
the config, and compares with `HEAD` (`strata check --since HEAD`), so existing violations
don't block anyone. Strata reads the working tree, so unstaged changes count too. Skip it
once with `git commit --no-verify`.

With the [pre-commit](https://pre-commit.com) framework, run it as a local hook:

```yaml
repos:
  - repo: local
    hooks:
      - id: strata
        name: strata check
        entry: strata check --since HEAD
        language: system
        pass_filenames: false
        files: '\.(swift|h|m|mm)$|Package\.swift$|\.pbxproj$|\.xcproj$|strata\.yml$'
```
