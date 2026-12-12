# Strata

Architecture rules for modular iOS apps, enforced in CI.

> 🚧 **Work in progress** — not ready for production use yet.

Strata reads your module graph from Swift packages and Xcode projects, along with the actual `import` statements in your source. It checks them against layering rules you declare, such as "Feature modules may only depend on Interfaces". Any violation fails the build.

## Planned features

- Reads graphs from SPM packages and Xcode projects, and scans source for imports that aren't declared
- Layering rules in a simple config file: groups, layer order, allow/deny, banned frameworks
- Detects cycles and "god modules", and reports fan-in/fan-out, instability and rebuild-impact metrics
- Baseline mode for legacy codebases, so CI fails only on new violations
- Output in text, JSON, SARIF, JUnit and GitHub annotations
- Graph exports to DOT, Mermaid and interactive HTML
- CLI, SPM command plugin and Homebrew

## Installation

Coming soon.

## How it's built

The [`learning/`](learning/) folder has step-by-step notes on Strata's design and algorithms, with diagrams and worked examples.

## License

MIT
