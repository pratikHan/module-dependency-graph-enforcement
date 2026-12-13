# Strata

Architecture rules for modular iOS apps, enforced in CI.

> 🚧 **Early development.** Not yet released; build it from source.

Strata reads your module graph from Swift packages and Xcode projects (including Xcode 27's new project format, multi-project workspaces and Tuist-generated projects), along with the actual `import` statements in your source. It checks them against layering rules you declare, such as "Feature modules may only depend on Interfaces". Any violation fails the build, with the file and line of the offending import.

**See it in two minutes:** [RottingShop](Examples/RottingShop) is a small app whose architecture has quietly rotted. Clone this repository, `swift build -c release`, then run `../../.build/release/strata check` inside `Examples/RottingShop`. The [documentation](docs/README.md) covers the config, every rule, CI and Xcode.

## Install

Strata needs macOS 14 or later.

**Prebuilt binary** (from the first release on). Each [release](https://github.com/pratikHan/module-dependency-graph-enforcement/releases) has a universal (Apple silicon + Intel) binary:

```sh
curl -sL https://github.com/pratikHan/module-dependency-graph-enforcement/releases/download/v0.1.0/strata-0.1.0-macos.tar.gz | tar xz
sudo cp strata-0.1.0-macos/bin/strata /usr/local/bin/
```

**Homebrew.** Each release includes a formula (`strata.rb`); a tap will follow the first release.

**Mint.** `mint install pratikHan/module-dependency-graph-enforcement`

**From source** (Swift 6.1+):

```sh
git clone https://github.com/pratikHan/module-dependency-graph-enforcement
cd module-dependency-graph-enforcement
swift build -c release
cp .build/release/strata /usr/local/bin/
```

## Quick start

Then, in your repository:

```sh
strata init      # writes a starter strata.yml, inferred from your module names
strata check     # checks the rules; exits 1 if any are broken
```

Without a `strata.yml`, `strata check` still finds dependency cycles and undeclared or unused dependencies.

### Adopting it in an existing codebase

Most real projects already break a few rules. Record them, and fail only on new ones:

```sh
strata baseline              # writes strata-baseline.json: commit it
strata check                 # passes until someone adds a NEW violation
```

The baseline only shrinks: fixed violations are reported, `strata baseline` removes them, and new ones are never added unless you pass `--include-new`.

For pull requests, compare with the branch you merge into:

```sh
strata check --since origin/main   # only violations this branch introduces
```

## Exploring the graph

```sh
strata graph                                # interactive HTML report → strata-graph.html
strata graph --format mermaid               # paste into a README or PR (GitHub renders it)
strata graph --format dot | dot -Tsvg > graph.svg
strata graph --focus SearchFeature --depth 2
strata explain SearchFeature Persistence    # every path, and how each step is declared or imported
strata metrics --sort impact                # fan-in/out, instability, depth, "changing this rebuilds N modules"
strata diff main...HEAD --format markdown   # what this branch changes in the graph, as a PR comment
```

The HTML report is a single file with no network access: layers colored, violations and cycles highlighted, search, and a click-for-details panel.

![The HTML report](learning/images/graph-report.png)

## In Swift packages and Xcode

**SwiftPM plugin.** Add the package as a dependency, then:

```swift
dependencies: [
    .package(url: "https://github.com/pratikHan/module-dependency-graph-enforcement", from: "0.1.0"),
],
```

```sh
swift package strata                 # check; violations appear as SwiftPM diagnostics
swift package strata explain A B     # any command works
swift package --disable-sandbox strata baseline   # commands that write files need the sandbox off
```

**Xcode.** The same plugin appears in the project's context menu (*Strata*), and reports violations in the Issue navigator. To check on every build instead, add a Run Script build phase, and set **User Script Sandboxing** to **No** for that target (the sandbox only lets scripts read their declared input files):

```sh
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"   # Xcode's PATH doesn't include Homebrew
strata check "$SRCROOT" --format xcode
```

`--format xcode` prints `path:line: error: …` lines, which Xcode turns into issues linked to the offending `import`. See [CI, Xcode and git hooks](docs/integrations.md) for the details, a pre-commit hook and other CI systems.

## In CI

`--format` picks what goes to stdout (`text`, `json`, `sarif`, `junit` or `github`). `--report FORMAT=PATH` writes extra files from the same run.

On GitHub Actions, this shows violations as annotations on the pull request and uploads them to code scanning:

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
      - name: Build Strata
        run: |
          git clone --depth 1 https://github.com/pratikHan/module-dependency-graph-enforcement /tmp/strata
          swift build -c release --package-path /tmp/strata
      - name: Check architecture
        run: /tmp/strata/.build/release/strata check --since origin/${{ github.base_ref }} --format github --report sarif=strata.sarif
      - uses: github/codeql-action/upload-sarif@v3
        if: always()
        with:
          sarif_file: strata.sarif
```

## Example

```yaml
# strata.yml
groups:
  app: App
  features: ["*Feature"]
  interfaces: ["*Interface"]
  data: [Networking, Persistence]
  domain: Domain

layers: [app, features, interfaces, data, domain]   # each layer may only depend on layers below it

rules:
  - id: features-isolated
    from: features
    deny: features
    message: "Features must talk to each other through *Interface modules."
  - id: pure-domain
    from: domain
    deny_modules: [UIKit, SwiftUI]
  - no_unused_dependencies: warning

exceptions:
  - from: LegacyCheckoutFeature
    to: ProfileFeature
    rule: features-isolated
    reason: "JIRA-1234, remove after the checkout rewrite"
```

```
$ strata check
✗ features-isolated · error · 1
  Features must talk to each other through *Interface modules.

  SearchFeature → ProfileFeature
    'features' must not depend on 'features'.
    Packages/Features/Sources/SearchFeature/SearchScreen.swift:3

✗ no_implicit_dependencies · error · 1

  CheckoutFeature → Networking
    'CheckoutFeature' imports 'Networking' but doesn't declare it as a dependency.
    Packages/Features/Sources/CheckoutFeature/Checkout.swift:2

✗ 2 errors in 24 modules (61 dependencies).
```

### What it checks

| Rule | Default | Catches |
|------|---------|---------|
| `layers` | error (when configured) | a module depending on a layer above it |
| `allow` / `deny` rules | error | forbidden dependencies between groups |
| `deny_modules` | error | banned modules in a group, like `UIKit` in the domain layer |
| `no_cycles` | error | dependency cycles, including ones created by undeclared imports |
| `no_implicit_dependencies` | error | imports that aren't declared in `Package.swift` or the Xcode target |
| `no_unused_dependencies` | warning | declared dependencies that are never imported |
| `limits` | warning | modules above a fan-in, fan-out, depth or transitive-dependency limit |

Exit codes: `0` no (new) errors, `1` rules broken (`--strict` also counts warnings), `2` Strata couldn't run (invalid config, unreadable project or manifest, bad git ref, unwritable report), `64` invalid command-line arguments.

## Roadmap

- [x] Swift package graphs, including multi-package repositories
- [x] Import scanning (Swift and Objective-C), implicit and unused dependencies
- [x] Layering rules, allow/deny, banned modules, cycles, size limits, documented exceptions
- [x] `strata init` and `strata check` with text output
- [x] Baseline mode for legacy codebases, and `--since <ref>` for pull requests
- [x] JSON, SARIF, JUnit and GitHub annotation output
- [x] Xcode projects: `.pbxproj` and Xcode 27's `.xcproj`, local packages, cross-project workspaces
- [x] Graph exports (DOT, Mermaid, interactive HTML), `explain`, `metrics`, `diff`
- [x] SwiftPM and Xcode command plugin, `--format xcode`, release binaries and artifact bundle, Homebrew formula
- [x] Documentation, the RottingShop example, a pre-commit hook
- [ ] First release (v0.1.0)

## Documentation

- [Configuration](docs/configuration.md): every key in `strata.yml`
- [Rules](docs/rules.md): what each rule checks, ignores, and how to fix a violation
- [Commands](docs/commands.md)
- [CI, Xcode and git hooks](docs/integrations.md): GitHub Actions, GitLab and other CI, Xcode build phases, a pre-commit hook
- [Alternatives](docs/alternatives.md): SwiftPM, Tuist, SwiftLint, Harmonize
- [*Architecture rots quietly*](docs/blog/architecture-rots-quietly.md): why module boundaries erode, and a walkthrough on RottingShop

## How it's built

The [`learning/`](learning/) folder has step-by-step notes on Strata's design and algorithms, with diagrams and worked examples.

## License

MIT
