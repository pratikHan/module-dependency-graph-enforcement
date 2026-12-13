# Step 3 — The import scanner

**Goal:** find every `import` statement in every source file of every first-party module,
with file and line, and add them to the graph. After this step the graph knows both what
modules *say* they depend on (manifests, step 2) and what they *actually* use (imports),
so implicit dependencies, unused dependencies and hidden cycles become visible.

| File | What it does |
|------|--------------|
| `StrataImports/ImportStatement.swift` | One import: module, line, attributes, access level, kind, conditional |
| `StrataImports/SwiftImportLexer.swift` | Byte-level lexer for Swift: the core of this step |
| `StrataImports/ObjectiveCImportLexer.swift` | Line-based lexer for Objective-C / C headers and sources |
| `StrataImports/ImportScanner.swift` | Finds each module's files, scans them in parallel, adds edges |
| `StrataCore/Extraction/SystemModules.swift` | Which imported names are SDK frameworks (`UIKit`, `Foundation`, …) |

`StrataImports` is a new library target. Imports matter for SPM *and* Xcode projects
(step 8), so the scanner doesn't belong inside `StrataSPM`.

---

## 1. The pipeline

```mermaid
flowchart LR
    SL[("SourceLayout per module<br/>(from step 2)")] --> F["collect files<br/>honor exclude: / sources:<br/>skip hidden"]
    F --> P["scan files in parallel<br/>.swift → Swift lexer<br/>.m .h .c … → ObjC lexer"]
    P --> S[("ScannedFile<br/>module · file · imports")]
    S --> A["apply to graph<br/>addImport(from, to, at: file:line)"]
    A --> C["classify UIKit, Foundation, …<br/>as origin .system"]
```

```swift
var result = try await SPMExtractor().extract(root: repo)
ImportScanner().addImports(to: &result, root: repo)

result.graph.dependencies.filter(\.isImplicit)   // imported, not declared
result.graph.dependencies.filter(\.isUnused)     // declared, never imported
result.graph.cycles()                            // now includes import-only cycles
```

---

## 2. Why a hand-written lexer?

Decision D3 in the requirements weighed three options:

| Option | Accurate? | Cost |
|--------|-----------|------|
| `grep '^import '` | ❌ fooled by comments, strings, `#if` | none |
| **SwiftSyntax** (Apple's real parser) | ✅ exact | big dependency: minutes of extra compile time for every user, tied to compiler versions |
| **Custom lexer** | ✅ for imports | ~300 lines |

We don't need to *understand* Swift. We only need to never mistake something else for an
import, and never miss a real one. That requires knowing exactly which parts of a file are
**not code**: comments and string literals. A lexer that recognizes those, plus
brackets and attributes, is enough.

### What "fooled" means

Every line below contains the word `import`, but only the last one is an import:

```swift
// import Analytics                         ← comment
/* /* nested */ import Analytics */         ← nested block comment
let a = "import Analytics"                  ← string
let b = """
    import Analytics                        ← multi-line string
    """
let c = #"she said "import Analytics""#     ← raw string containing quotes
let d = "\(f("import Analytics"))"          ← string inside an interpolation inside a string
let e = #/import Analytics/#                ← regex literal
foo(import: 1)                              ← argument label
func f(import name: String) {}              ← parameter label
import Analytics                            ← the real one
```

---

## 3. How the Swift lexer works

### 3.1 One pass over bytes

The lexer walks the file's **UTF-8 bytes** once, left to right, looking at one byte (and
sometimes the next one or two) to decide what comes next:

```mermaid
flowchart TD
    B{next byte} -->|"\n"| NL["line += 1<br/>at declaration start = true"]
    B -->|"// or /*"| CM["skip comment<br/>(block comments nest)"]
    B -->|"&quot;"| ST["skip string literal"]
    B -->|"#"| H{"what follows the #s?"}
    H -->|"&quot;"| RS["skip raw string #&quot;…&quot;#"]
    H -->|"/"| RX["skip regex #/…/#"]
    H -->|"if / endif"| CD["#if depth ± 1"]
    B -->|"@"| AT["read attribute name,<br/>skip its (arguments)"]
    B -->|"( [ {"| O["nesting += 1"]
    B -->|") ] }"| Cl["nesting -= 1"]
    B -->|"letter"| W["read word"]
    W --> I{"word == import<br/>AND at declaration start<br/>AND nesting == 0?"}
    I -- yes --> IMP["read module name → record import"]
    I -- no --> E["not a declaration start any more"]
```

Working on bytes rather than `Character`s is much faster: Swift's `Character` handles
full Unicode grapheme clusters, which is expensive. It's also safe, because everything
the lexer looks for (`/ * " # @ ( ) [ ] { } \`) is ASCII. In UTF-8, bytes of multi-byte
characters are always ≥ 0x80, so they can never be mistaken for ASCII punctuation. Those
bytes are treated as identifier characters, so `import Módulo` works.

### 3.2 When is `import` a declaration?

Two rules remove all the false positives that aren't comments or strings:

1. **Nesting depth must be 0.** Imports are only legal at the top level of a file, never
   inside `(…)`, `[…]` or `{…}`. That rules out `foo(import: 1)`,
   `func f(import name: String)` and anything inside a type or function body.
2. **It must be at the start of a declaration**: the start of the file, after a newline,
   or after `;`. Only attributes (`@testable`) and access modifiers (`public`) may come
   between that point and `import`. Any other token, like `.` in `settings.import`, ends it.

```
@_exported public import Domain
│          │      └ import at declaration start, nesting 0 → record it
│          └ access modifier: remember "public", stay at declaration start
└ attribute: remember "_exported", stay at declaration start
```

Attributes can be on their own line (`@_exported` ⏎ `import Foo`), so a newline does **not**
forget pending attributes. Only a token that isn't an attribute or modifier does. That's
why `@MainActor` ⏎ `final class X {}` ⏎ `import Y` gives `Y` no attributes: `final`
cleared them.

### 3.3 Reading the import itself

```
import  [kind]  Name  [.More.Path]
        struct  CheckoutInterface .CheckoutRequest   → module CheckoutInterface, kind "struct"
                Darwin            .C                 → module Darwin
                `Weird Module`                       → module "Weird Module"
```

The module is always the **first** path component. `import struct A.B` imports module `A`
(and makes only type `B` visible), and `import Darwin.C` imports submodule `C` of module
`Darwin`. Dependencies are between modules, so `A` and `Darwin` are what count.

### 3.4 String literals: the hard part

Swift has many string forms, and they can nest:

| Form | Ends at | Interpolation starts with |
|------|---------|---------------------------|
| `"…"` | `"` (not `\"`) or end of line | `\(` |
| `"""…"""` | `"""` | `\(` |
| `#"…"#` | `"#` | `\#(` |
| `##"""…"""##` | `"""##` | `\##(` |

So the lexer counts the `#`s before the opening quote and requires the same number after
the closing quote and after the backslash of an interpolation.

**Interpolations are code**, and code can contain strings with more interpolations:

```swift
"outer \( f("inner \( g(")") )") ) still outer"
```

The lexer handles this by **recursion**: on `\(`, `skipString` calls back into `scanCode`
in a mode that returns at the `)` that closes the interpolation. That inner `scanCode`
skips strings by calling `skipString`, and so on. Each level tracks its own parenthesis
depth, so `")"` inside an inner string literal doesn't close anything.

```mermaid
sequenceDiagram
    participant C as scanCode (file)
    participant S1 as skipString "outer…"
    participant C2 as scanCode (interpolation)
    participant S2 as skipString "inner…"
    C->>S1: sees "
    S1->>C2: sees \(
    C2->>S2: sees "
    S2-->>C2: closing "
    C2-->>S1: matching )
    S1-->>C: closing "
```

Nested scans use `withSavedDeclarationState` so that an interpolation inside, say, an
attribute's arguments can't wipe the attributes collected for the current declaration.

**Recovery:** a single-line string that hits a newline without closing is broken code. The
lexer stops the string there instead of treating the rest of the file as a string, so
one typo doesn't hide every later import.

### 3.5 Conditional compilation

```swift
#if canImport(UIKit)
import UIKit           ← isConditional = true
#elseif os(macOS)
import AppKit          ← isConditional = true
#endif
import Foundation      ← isConditional = false
```

The lexer doesn't evaluate conditions: it can't know which platform you'll build for.
It records **every branch's** imports and marks them conditional. Rules can then decide,
for example, whether `UIKit` inside `#if canImport(UIKit)` should count as "UIKit in the
Domain layer".

---

## 4. Objective-C and C

Preprocessor directives are line-based, so this lexer works line by line:

1. Remove comments, keeping track of `/* … */` across lines and skipping string literals,
   so `@"http://x/*"` doesn't open a comment.
2. Look at what the line starts with:

| Line | Module |
|------|--------|
| `@import UIKit;` | UIKit |
| `@import Foundation.NSString;` | Foundation |
| `#import <Networking/Networking.h>` | Networking (framework-style header) |
| `#include <Analytics/Events.h>` | Analytics |
| `#import "Local.h"` | — a header in the same module |
| `#include <stdio.h>` | — a plain header, not a module |

`#if` / `#ifdef` / `#ifndef` … `#endif` set `isConditional`, like in Swift.

---

## 5. Finding a module's files

Step 2 recorded a `SourceLayout` for each module. The scanner turns it into a file list:

```
Sources/Custom/            ← layout.directory
├── A.swift                ✓
├── Legacy.m               ✓ (unless includeObjectiveC is false)
├── Nested/B.swift         ✓
├── dir/OtherTarget.swift  ✗ excludedPaths: ["dir"], it belongs to another target
├── Notes.md               ✗ not a source extension
└── .hidden/H.swift        ✗ hidden, as SwiftPM does
```

If the manifest lists `sources:`, only those files and folders are scanned.

A layout whose directory doesn't exist produces a warning. It usually means step 2
inferred the wrong default path, which is worth knowing rather than silently scanning
nothing.

---

## 6. Scanning in parallel

Each file is independent, so `DispatchQueue.concurrentPerform` scans them across all CPU
cores. Each iteration writes its result into its **own slot** of a pre-sized array
(`ResultSlots`), so:

- there's no contention beyond a short lock per write;
- the output order is the input order, so it doesn't depend on which thread finishes first;
- the final list is sorted by (module, file) anyway, for deterministic output (NFR-5).

**Measured speed.** All 308 `.swiftinterface` files of the iOS SDK (19 MB of Swift)
lexed in **0.058 s on one thread**, about 330 MB/s. A 300-module app has maybe tens of MB
of Swift, so lexing is a fraction of a second, well within NFR-3's 5-second budget.
Reading files from disk costs more than lexing them.

**Checked against grep.** On swift-argument-parser's 165 source files, the lexer found
exactly the same 256 imports (same files, same lines) as a careful `grep`. That codebase
has no tricky cases, so it confirms the lexer misses nothing on ordinary code; the unit
tests cover the tricky cases.

---

## 7. Applying imports to the graph

For every import in a file of module `M`:

```swift
graph.addImport(from: M, to: statement.module, at: SourceLocation(file, line), isReexported: statement.isExported)
```

`ModuleGraph` (step 1) merges this with the declared edge if there is one. That gives the
three-way picture:

```mermaid
flowchart LR
    CF[CheckoutFeature]
    CF -->|"declared + imported ✓"| CI[CheckoutInterface]
    CF -->|"declared + imported ✓"| RE[Reexports]
    CF -. "imported only = implicit<br/>Checkout.swift:2" .-> N[Networking]
    CF -. "imported only = implicit<br/>Checkout.swift:3" .-> P[Persistence]
    CF ==>|"declared only = unused"| AN[Analytics]
    RE -->|"@_exported"| P
    CI --> N --> P
```

That's the `spm-implicit-imports` fixture, exactly as `FixtureImportTests` checks it.

### Re-exports

```swift
// in module Reexports:
@_exported import Persistence
```

Any module that imports `Reexports` can use `Persistence` without importing it. The edge
`Reexports → Persistence` is marked `isReexported`. The rule engine (step 5) will use this:
code that uses `Persistence` through `Reexports` isn't really an implicit dependency.

### System modules

After adding imports, modules that are still `.unknown` and named in
`SystemModules.names` (`UIKit`, `Foundation`, `XCTest`, …) become `origin: .system`. That
separates "you imported UIKit without declaring it", which is normal since SDK frameworks
are never declared in `Package.swift`, from "you imported Networking without declaring
it", a real problem. The list is curated, not exhaustive. A missing framework stays
`.unknown`, which is safe: it shows up instead of being hidden.

---

## 8. Hidden cycles, revealed

Step 2 left the `spm-import-cycle` fixture cycle-free, because its manifests are
acyclic. With imports added:

```mermaid
flowchart LR
    O[OrdersFeature] -->|declared| P[PaymentsFeature]
    P -. "import OrdersFeature" .-> O
    C[Core] -->|declared| U[Utilities]
    U -. "import Core" .-> C
```

```
Cycle(modules: ["Core", "Utilities"],               path: ["Core", "Utilities", "Core"])
Cycle(modules: ["OrdersFeature", "PaymentsFeature"], path: ["OrdersFeature", "PaymentsFeature", "OrdersFeature"])
```

Nothing new had to be written for this: step 1's algorithms simply run on a graph that
now has more edges. That's the payoff of merging all evidence into one graph.

---

## 9. Known limitations

- **Bare regex literals** (`/import/` without `#`) aren't recognized; in Swift they're
  ambiguous with division. A bare regex containing `"` could confuse the string
  tracking. It's very rare in practice.
- **`#if` conditions aren't evaluated.** All branches count, marked `isConditional`.
- **`#sourceLocation`** directives, which rewrite line numbers in generated code, are
  ignored.
- **Generated sources** (from build-tool plugins) don't exist on disk before a build, so
  their imports are invisible.

---

## 10. How it's tested

`Tests/StrataImportsTests` (24 tests) plus one in `StrataCoreTests`:

- **SwiftImportLexerTests:** attributes on separate lines, access levels, scoped and
  backticked imports, nested `#if`, every comment and string form, interpolations with
  nested strings and parentheses, regex literals, `import` as label/member/inside brackets,
  attribute leakage, line numbers after multi-line constructs, unterminated strings,
  Unicode, empty input.
- **ObjectiveCImportLexerTests:** `@import`, framework headers vs plain headers, comments,
  URLs in strings, preprocessor conditionals.
- **ImportScannerTests:** file collection (excludes, explicit sources, hidden files,
  Objective-C toggle), missing directories, applying to a graph.
- **FixtureImportTests:** the whole pipeline on the fixtures: the exact imports of
  `ImportEdgeCases.swift`, every flag on every edge of `spm-implicit-imports`, the two
  revealed cycles, and no false positives on the clean fixtures.

---

## 11. Try it yourself

What does the lexer report for each snippet?

1. `let url = "https://example.com" // import A` ⏎ `import B`
2. `@available(*, deprecated)` ⏎ `import C`
3. `struct S { import D }`
4. `let s = "\("\")")" ; import E`

<details>
<summary>Answers</summary>

1. `B` only. The `//` inside the string is part of the string. The real `//` after it
   starts a comment, which hides `import A`.
2. `C`, with attributes `["available"]`. Attributes before an import are recorded whatever
   they are (it's not valid Swift, but the lexer doesn't judge).
3. Nothing: `import D` is inside `{ }`, nesting 1. Imports are top-level only.
4. `E`. The interpolation contains the string `"\")"`, an escaped quote followed by `)`.
   Inside that inner string, `)` is just text. The `)` after it closes the interpolation,
   the next `"` closes the outer string, and `;` starts a new declaration.

</details>
