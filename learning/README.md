# Learning notes

Plain-language notes on how Strata is built, one file per build step. Each one explains
**what** was built, **why** it was built that way, and **how** it works, with flow diagrams
and worked examples you can check by hand.

The diagrams are written in [Mermaid](https://mermaid.js.org), which GitHub renders
automatically. In an editor, use a Markdown preview with Mermaid support.

| Step | Notes | Topics |
|------|-------|--------|
| 0 | [Repo setup](00-repo-setup.md) | Swift package layout, library vs executable targets, test fixtures, CI |
| 1 | [Module graph and algorithms](01-module-graph.md) | Graph model, Tarjan's SCC, condensation, path search with pruning, coupling metrics |
| 2 | [SPM extractor](02-spm-extractor.md) | `dump-package` vs `describe`, decoding enum-shaped JSON, child processes without deadlocks, bounded parallelism, products vs modules |
| 3 | [Import scanner](03-import-scanner.md) | Writing a lexer instead of a parser, nested comments and strings, interpolation by recursion, `#if`, parallel scanning, re-exports, revealing hidden cycles |
| 4 | [Config: strata.yml](04-config.md) | Parsing YAML as a node tree for line-accurate errors, "did you mean" via edit distance, glob matching with dynamic programming, group membership, two-phase validation |
| 5 | [Rule engine and CLI](05-rule-engine-and-cli.md) | Rules as pure functions, re-exports and multi-module products, exceptions on cycle edges, exit codes as an interface, report design, inferring a starter config, testing the real binary |
| 6 | [Baselines and --since](06-baseline-and-since.md) | Stable fingerprints, a ratchet that only shrinks, analyzing the merge base instead of filtering changed files, snapshots with `git archive` |
| 7 | [Output formats](07-output-formats.md) | One report and many renderers, location fallbacks, repository-relative paths, SARIF fingerprints, JUnit semantics, GitHub workflow commands, snapshot testing, Strata checking itself |
| 8 | [Xcode extractor](08-xcode-extractor.md) | Xcode 27's new project format, module names from build settings, synchronized folders, cross-project references in two passes, joining Xcode and packages one layer up, fixtures validated by Xcode itself |
| 9 | [Seeing the graph](09-graph-exports.md) | Sugiyama layout with dummy nodes, encoding evidence vs verdict, a self-contained HTML report, Mermaid/DOT quirks, explain/metrics/diff, verifying output by rendering it |
| 10 | [Distribution](10-distribution.md) | Command plugins and their sandbox, issues in Xcode, universal binaries, artifact bundles, Homebrew, a release workflow tested before its first run |
| 11 | [Docs and the example](11-docs-and-example.md) | An example that rots realistically, docs tested against real output, honest summaries, Xcode's script sandbox, a pre-commit hook, release readiness |

## Reading order

Read them in order. Each step builds on the vocabulary of the one before it.

## Shared vocabulary

| Term | Meaning |
|------|---------|
| **Module** | One Swift module: something you can `import`. An SPM target, an Xcode framework target, a remote package product or an SDK framework like `UIKit`. |
| **Dependency / edge** | "A depends on B", drawn as an arrow `A → B`. |
| **Declared** | The dependency is listed in the manifest (`Package.swift` or the Xcode project). |
| **Imported** | Some source file in A says `import B`. |
| **Implicit dependency** | Imported but not declared. It builds by luck: B happens to be built first or re-exported. |
| **Fan-in / fan-out** | How many arrows point into / out of a module. |
| **Product** | What a package exports for others to depend on. Contains one or more modules. You depend on products but `import` modules. |
| **Transitive** | Reached through any number of arrows, not only direct ones. |
| **Re-export** | `@_exported import X` inside module M: anyone who imports M can use X too. |
| **Group** | A named set of first-party modules in `strata.yml`, e.g. `features: "*Feature"`. Rules are written in terms of groups. |
| **Layer** | A group's position in the layer stack: each layer may only depend on the ones below it. |
| **Violation** | One broken rule: rule id, the dependency, why it's forbidden, and the offending import lines. |
| **Exception** | A documented exemption in `strata.yml`: this dependency may break this rule, for this reason. |
| **Baseline** | A committed list of known violations (`strata-baseline.json`). `check` fails only on violations not in it. |
| **Merge base** | The commit a branch started from: the newest commit both the branch and its target contain. |
| **SARIF** | Static Analysis Results Interchange Format: the standard JSON format for analysis results, read by GitHub code scanning. |
| **Target** | An Xcode build unit (app, framework, extension, test bundle). A native target that builds Swift code is one module. |
| **Synchronized folder** | Xcode 16+: a folder whose files all belong to a target, minus listed exceptions, instead of listing files one by one. |
| **Hub** | A module in the top 10% for both fan-in and fan-out: used by many and using many, so changes flow through it. |
| **Artifact bundle** | SwiftPM's package format for prebuilt executables: an `info.json` plus a binary per platform, usable as a `binaryTarget`. |
| **Cycle** | A path of arrows that leads back to where it started. |
