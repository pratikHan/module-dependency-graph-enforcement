# Step 0 — Repo setup

**Goal:** a Swift package that builds, tests and runs in CI, with an empty home ready for
every part of the architecture, plus small sample projects to test against.

---

## 1. The big picture

Strata reads a project, builds a graph of its modules, checks rules and prints a report.
Each of those jobs lives in its own library target:

```mermaid
flowchart LR
    subgraph Extractors
        SPM[StrataSPM<br/>reads Package.swift]
        XC[StrataXcode<br/>reads .xcodeproj]
        IMP[StrataImports<br/>scans import statements]
    end
    PRJ[StrataProject<br/>combines them]
    Core[(StrataCore<br/>ModuleGraph + algorithms)]
    Rules[StrataRules<br/>strata.yml → violations]
    Rep[StrataReporters<br/>text, JSON, SARIF, HTML…]
    CLI[[strata<br/>command-line tool]]

    SPM --> Core
    XC --> Core
    IMP --> Core
    Core --> Rules
    Rules --> Rep
    PRJ --> SPM & XC & IMP
    CLI --> PRJ & Rules & Rep
```

## 2. Why split into libraries?

You could put everything into one executable target. Splitting gives three benefits:

1. **Embeddable.** Another tool (a Danger plugin, an Xcode extension, your own script) can
   depend on `StrataCore` alone and get the graph algorithms without the CLI.
2. **Enforced boundaries.** SPM only lets a target `import` modules it declares. So
   `StrataCore` *cannot* accidentally use `StrataRules`. This is the very thing Strata
   checks for other people, applied to itself.
3. **Faster tests and builds.** Changing a reporter doesn't rebuild the graph code.

The arrows in the diagram above are the *only* allowed dependencies. `StrataCore` depends
on nothing at all, not even third-party libraries.

### The executable is thin

`Sources/StrataCLI/StrataCommand.swift` only parses arguments (using Apple's
`swift-argument-parser`) and calls into the libraries. All logic lives in the libraries,
where it can be tested without spawning a process.

```swift
@main
struct StrataCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "strata",
        abstract: "Architecture rules for modular iOS apps, enforced in CI.",
        version: Strata.version
    )
}
```

The **product** is named `strata` (the binary users type). The **target** is named
`StrataCLI`, which follows the same `Strata…` naming as the other modules. The product name
decides the binary's name, not the target name.

## 3. Folder layout

```
Package.swift                 ← describes all targets and how they depend on each other
Sources/
  StrataCore/                 ← graph model + algorithms (step 1)
  StrataSPM/                  ← SPM extractor (step 2)
  StrataXcode/                ← Xcode extractor (step 8)
  StrataImports/              ← import scanner (step 3, added then)
  StrataProject/              ← SPM + Xcode + imports in one graph (step 8, added then)
  StrataRules/                ← config + rule engine (steps 4–5)
  StrataReporters/            ← output formats (steps 5, 7, 9)
  StrataCLI/                  ← the `strata` executable
  StrataTestSupport/          ← helpers shared by tests (not shipped)
Tests/
  Strata*Tests/               ← one test target per library
  Fixtures/                   ← small sample projects to run Strata against
.github/workflows/ci.yml      ← CI
learning/                     ← these notes
strata.yml                    ← Strata's own architecture rules (added in step 7)
```

## 4. Test fixtures

A **fixture** is a tiny, hand-made project that exists only to be analyzed by tests. Each
one isolates a situation Strata must handle.

| Fixture | Situation | Builds? |
|---------|-----------|---------|
| `spm-layered` | A clean architecture: App → Features → Interfaces → Domain. Strata should find nothing. | ✅ |
| `spm-implicit-imports` | A feature imports `Networking` and `Persistence` without declaring them; declares `Analytics` but never imports it. Also tricky import syntax. (`Persistence` turns out to be fine: see [step 5](05-rule-engine-and-cli.md).) | ✅ |
| `spm-import-cycle` | Two cycles that exist only through imports. | ❌ on purpose |
| `spm-multi-package` | Several local packages linked by path, plus a remote one. Added in [step 2](02-spm-extractor.md). | not built |
| `xcode-app`, `xcode-app-xcproj`, `mixed-xcode-spm`, `xcode-multi-project` | Xcode projects. Added in [step 8](08-xcode-extractor.md). | ✅ with Xcode 27.2 |

### Why does `spm-implicit-imports` build if imports are undeclared?

Because SPM makes the modules of *transitive* dependencies visible:

```mermaid
flowchart LR
    CF[CheckoutFeature] -->|declared| CI[CheckoutInterface]
    CI -->|declared| N[Networking]
    N -->|declared| P[Persistence]
    CF -. "import Networking<br/>(not declared!)" .-> N
    CF -. "import Persistence<br/>(not declared!)" .-> P
```

`CheckoutFeature` can see `Networking` only because `CheckoutInterface` pulled it in. If
someone later removes that dependency from `CheckoutInterface`, `CheckoutFeature` suddenly
breaks, even though nobody touched it. That hidden coupling is what
`no_implicit_dependencies` will catch.

### Why does `spm-import-cycle` *not* build?

SPM refuses to load a package whose **declared** dependencies form a cycle. So in real
projects, cycles sneak in through **imports** that aren't declared:

```mermaid
flowchart LR
    O[OrdersFeature] -->|declared| P[PaymentsFeature]
    P -. "import OrdersFeature" .-> O
    C[Core] -->|declared| U[Utilities]
    U -. "import Core" .-> C
```

The compiler can't build `PaymentsFeature` without `OrdersFeature` and vice versa, so the
build fails. Strata must still report the cycle clearly. It can, because it only reads
manifests (`swift package dump-package`, see [step 2](02-spm-extractor.md)) and source
text, and never compiles.

### The scanner edge-case file

`spm-implicit-imports/Sources/CheckoutFeature/ImportEdgeCases.swift` collects syntax that
a naive "search for `import`" would get wrong: imports inside comments (including nested
`/* /* */ */`), inside string literals and multi-line strings, `@_implementationOnly
import`, `import struct Module.Type` and `#if canImport(UIKit)`. Step 3's import scanner
is tested against it.

### Finding fixtures from tests

`Sources/StrataTestSupport/Fixtures.swift` uses `#filePath` (the path of the Swift file at
compile time) to walk up to the repo root. Tests then call `Fixtures.url("spm-layered")`.
Reading fixtures in place is simpler than bundling whole projects as test resources, and
keeps their paths realistic.

## 5. Continuous integration

```mermaid
flowchart TD
    Push[push to main / pull request] --> Mac & Linux
    subgraph Mac[macOS job]
        M1[checkout + restore .build cache] --> M2[swift build] --> M3[swift test]
    end
    subgraph Linux[Linux job · swift:6.2 container]
        L1[checkout] --> L2[swift build] --> L3[swift test]
    end
```

- **macOS** is the main platform (NFR-1).
- **Linux** keeps the door open for SPM-only repos on Linux CI. It catches
  Apple-only APIs early, when they're cheap to replace.
- In step 0 the macOS job also ran `swift package describe` on every fixture. Step 2
  replaced that with integration tests that load every fixture through the real extractor.
- `concurrency: cancel-in-progress` cancels the old run when you push again to the same branch.

## 6. Tests use Swift Testing

Swift 6 ships the [Swift Testing](https://developer.apple.com/xcode/swift-testing/)
framework (`import Testing`). Compared with XCTest:

```swift
@Test(arguments: ["spm-layered", "spm-implicit-imports", "spm-import-cycle"])
func fixtureExists(name: String) {
    let manifest = Fixtures.url(name).appendingPathComponent("Package.swift")
    #expect(FileManager.default.fileExists(atPath: manifest.path))
}
```

- `@Test` marks a test. No class or `test` prefix needed.
- `#expect(...)` replaces the family of `XCTAssert…` functions. On failure it prints the
  values on both sides of the expression.
- `arguments:` runs the same test once per input, and reports each case separately.

## 7. Commands

```sh
swift build                    # build everything
swift test                     # run all tests
swift run strata --help        # run the CLI
swift package dump-package --package-path Tests/Fixtures/spm-layered   # what the SPM extractor reads
```
