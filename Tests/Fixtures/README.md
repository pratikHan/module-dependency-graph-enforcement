# Fixtures

Small repositories that the tests run Strata against. Each one exercises a specific situation.
They are never built as part of Strata itself.

| Fixture | What it covers |
|---------|----------------|
| `spm-layered` | Clean layered SPM app: app → features → interfaces → domain. No violations. Includes a complete `strata.yml` that it satisfies. |
| `spm-implicit-imports` | Undeclared (implicit) imports, an unused declared dependency, `@_exported` re-exports, and import-scanner edge cases (comments, strings, `#if canImport`, `@testable`, `import struct`). |
| `spm-multi-package` | Three local packages (`App`, `Features`, `Core`) with no root `Package.swift`, linked by `.package(path:)`. Covers products with several modules, custom target paths, an executable target and a remote package (`Alamofire`, never fetched). |
| `spm-import-cycle` | Cycles that only exist through undeclared imports (SPM rejects declared cycles). Does not build, on purpose. |

Planned with the Xcode extractor (build step 8): pure Xcode project, mixed SPM + Xcode, Tuist-generated project.
