# Step 5 — The rule engine, the report, and `strata check`

**Goal:** the first useful release. Everything built so far (graph, extractor, import
scanner, config) comes together: rules become **violations**, violations become a
**readable report**, and the result becomes an **exit code** that CI understands. Plus
`strata init`, so a new user doesn't start from an empty file.

| File | What it does |
|------|--------------|
| `StrataRules/Engine/Violation.swift` | `Violation`, `ExemptedViolation`, `CheckResult` |
| `StrataRules/Engine/RuleEngine.swift` | One function per rule, then exceptions |
| `StrataRules/Init/StarterConfig.swift` | Infers a starter `strata.yml` from module names (FR-9) |
| `StrataReporters/Report.swift`, `TextReporter.swift` | Terminal output (FR-19) |
| `StrataCLI/CheckCommand.swift`, `InitCommand.swift` | The `strata check` and `strata init` commands |
| `StrataCLI/Project.swift` | The pipeline both commands share, and the exit codes |

---

## 1. The whole pipeline

```mermaid
flowchart TD
    A["strata check [path]"] --> C{"strata.yml?"}
    C -- "no" --> D[default config:<br/>built-in checks only]
    C -- "yes" --> P["ConfigParser (step 4)"]
    P -- "errors" --> X2[["exit 2<br/>errors on stderr"]]
    P --> E
    D --> E["SPMExtractor (step 2)<br/>skipping exclude: paths"]
    E --> I["ImportScanner (step 3)"]
    I -- "broken manifest" --> X2
    I --> R["ResolvedConfig (step 4)<br/>groups → modules"]
    R -- "module in two layers" --> X2
    R --> RE["RuleEngine<br/>→ violations"]
    RE --> EX["apply exceptions"]
    EX --> T["TextReporter → stdout"]
    T --> Q{"any errors?<br/>(or warnings with --strict)"}
    Q -- yes --> X1[["exit 1"]]
    Q -- no --> X0[["exit 0"]]
```

### Exit codes are an interface

CI systems only look at the exit code, so the three values carry distinct meanings:

| Code | Meaning | What the developer should do |
|------|---------|------------------------------|
| `0` | no error-level violations | nothing |
| `1` | rules are broken | fix the code (or add a documented exception) |
| `2` | Strata couldn't run | fix the config or project; **the code wasn't checked** |

Keeping `2` separate matters: if a typo in `strata.yml` also exited 1, a team would see a
"failed architecture check" and go hunting for a violation that doesn't exist. Code `2`
problems go to **stderr**; the report goes to **stdout**, so `strata check > report.txt`
captures only the report.

Why stop on a broken manifest instead of checking the rest? Because the graph would be
**incomplete**: missing modules mean missing edges, which could hide violations. A
partial "✓ No violations" would be a lie.

---

## 2. The rule engine

### 2.1 Shape

```swift
public static func check(_ graph: ModuleGraph, against resolved: ResolvedConfig) -> CheckResult
```

A pure function: graph in, violations out. No I/O, no global state, so every rule can be
tested with a hand-built graph of five modules.

Inside, each rule is a small function that returns `[Violation]`. Rules don't know about
exceptions, ordering or severity filtering; those are applied once, at the end:

```mermaid
flowchart LR
    G[(graph + resolved config)] --> L[layers] & D[dependency rules] & C[no_cycles] & I[no_implicit] & U[no_unused] & LI[limits]
    L & D & C & I & U & LI --> ALL[all violations]
    ALL --> EX{matches an<br/>exception?}
    EX -- yes --> E[exempted]
    EX -- no --> V[violations, sorted]
```

### 2.2 What a violation contains (FR-11)

```swift
Violation(
    ruleID: "features-isolated",                 // which rule
    severity: .error,
    from: "SearchFeature", to: "ProfileFeature", // which dependency
    reason: "'features' must not depend on 'features'.",   // why it's forbidden
    hint: "Features must talk through *Interface modules.", // the rule's message from strata.yml
    locations: [Sources/SearchFeature/Search.swift:3]      // where (the import lines)
)
```

The `reason` names **groups and layers**, not just modules. "SearchFeature → ProfileFeature
is forbidden" tells you nothing; "'features' must not depend on 'features'" tells you which
architectural principle you broke.

### 2.3 Each rule

**`layers`**: for every edge where both modules are in a layer:

```
layer index:   app 0 · features 1 · interfaces 2 · domain 3
Domain (3) → SearchFeature (1):  1 < 3  → "Layer 'domain' must not depend on layer 'features', which is above it."
Feature (1) → Feature (1):       equal  → fine, unless allow_same_layer: false
```

**Dependency rules**: for every module in a `from` group and each of its dependencies,
checked in this order, and the first match wins:
1. target in a `deny` group → violation;
2. target matches a `deny_modules` pattern → violation (works for `UIKit` too);
3. an `allow` list exists, the target is first-party, and it's in none of the allowed
   groups → violation. Being in **no group at all** also counts: an allow-list means
   "only these".

**`no_cycles`**: one violation per cycle from step 1's `cycles()`, with the full loop as
the title and **every import that forms the loop** as locations. To break a cycle you must
remove one of those imports, so they're all listed.

**`no_implicit_dependencies`**: edges that are imported but not declared, with three
refinements:

```mermaid
flowchart TD
    E["edge A → B: imported, not declared"] --> FP{"A first-party?"}
    FP -- no --> OK[no violation]
    FP -- yes --> O{"B's origin?"}
    O -- "system (UIKit)" --> OK
    O -- "unknown" --> OK
    O -- "first-party / external package" --> RX{"B re-exported by<br/>something A declares?"}
    RX -- yes --> OK
    RX -- no --> V[violation]
```

- **System modules** are never declared in `Package.swift`, so importing `UIKit` isn't implicit.
- **Unknown modules** are imported names that aren't in the graph and aren't on the SDK list.
  They might be SDK frameworks the list misses, so they aren't judged. A false error would
  teach people to ignore Strata.
- **Re-exports.** In the `spm-implicit-imports` fixture, `CheckoutFeature` imports
  `Persistence` without declaring it, but it declares `Reexports`, which does
  `@_exported import Persistence`. That's how `@_exported` is meant to be used, so it's not
  a violation. The check follows re-export chains: if A declares B, B re-exports C, and C
  re-exports D, then A may import D.

  This corrected the original fixture description, which had listed `Persistence` as
  implicit. Writing the rule precisely exposed the mistake.

**`no_unused_dependencies`**: edges that are declared but never imported, except:
- targets that are **macros or plugins**: the build uses them, nobody imports them;
- **multi-module products**: if a target depends on product `CoreKit` (modules `Domain` +
  `Networking`) and imports only `Domain`, the product is used. This is why step 5 taught
  edges to remember their product (`Dependency.products`), resolving the limitation noted
  in step 2;
- depending on B **only for what it re-exports** still uses B.

**`limits`**: metrics from step 1, measured on the graph **without system modules and test
targets**. `Foundation` would add 1 to everyone's fan-out, and a test target would add 1 to
its module's fan-in, which says nothing about the architecture.

### 2.4 Exceptions

An exception matches a violation when:
- its `rule` is missing or equal to the violation's rule, **and**
- `from` and `to` match one of the violation's **edges**.

A cycle has several edges, and an exception on **any** of them exempts the cycle. That
matches how people think about cycles: "this one import is the known bad one".

Exceptions that exempt nothing are reported, so the list shrinks as problems get fixed:

```
Exceptions that no longer match anything (the problem is gone, so remove them):
  strata.yml:30: LegacyCheckoutFeature → ProfileFeature
```

(Step 4 did a simpler version of this, checking whether the modules still existed. The
engine's version is strictly more useful, since it also catches exceptions whose modules
exist but which exempt nothing, so the step 4 check was removed to avoid saying the same
thing twice.)

### 2.5 Deterministic output

Violations are sorted by (rule, from, to, reason). Same project, same output,
byte for byte (NFR-5). Step 6's baseline files depend on this.

---

## 3. The text report

```
strata.yml:4: warning: Pattern 'Serach*' in group 'features' matches no module.   ← diagnostics first

✗ features-isolated · error · 1                    ← one section per rule, errors first
  Talk through interfaces.                         ← the rule's message, once

  SearchFeature → ProfileFeature                   ← the dependency (or the whole cycle)
    'features' must not depend on 'features'.      ← why
    Sources/SearchFeature/Search.swift:3           ← where

! no_unused_dependencies · warning · 1
  …

1 violation is exempted by exceptions in strata.yml.
✗ 1 error, 1 warning in 12 modules (30 dependencies).   ← summary last: what CI logs show
```

Design choices:
- **Grouped by rule.** Ten violations of one rule usually have one fix, such as a missing
  interface module. Grouping shows that at a glance.
- **`file:line` on its own line.** Terminals (iTerm, VS Code, Xcode's console) make it
  clickable.
- **Summary last.** CI logs are read from the bottom up.
- **Color only for a terminal.** `isatty(STDOUT_FILENO)` is false when output goes to a
  file or CI log, and the [`NO_COLOR`](https://no-color.org) convention and `--no-color`
  turn it off too. Escape codes in a log file are noise.

The reporter is a pure function `Report → String`, so its tests compare the **entire
output** to an expected string. Any change to the format shows up as a readable diff.

---

## 4. `strata init` (FR-9)

Writing the first config is the biggest barrier to adoption, so `init` writes one from the
naming conventions most modular apps already follow:

| Group (top layer first) | Patterns |
|-------------------------|----------|
| app | `*App` + every executable target |
| features | `*Feature`, `*Features` |
| interfaces | `*Interface`, `*Interfaces`, `*API` |
| data | `*Networking`, `*Persistence`, `*Storage`, `*Database`, `*Repository`, `*Data`, `*Client` |
| domain | `*Domain`, `*Models` |
| ui | `*DesignSystem`, `*UI`, `*Components` |
| core | `*Core`, `Common`, `Shared`, `*Utilities`, `*Utils`, `*Extensions`, `*Foundation` |

```mermaid
flowchart TD
    M["first-party modules<br/>(minus tests, plugins, macros)"] --> L["for each convention, top first"]
    L --> K["keep patterns that match a module<br/>not already matched by an earlier pattern"]
    K --> C["claim matching modules<br/>not claimed by a higher group"]
    C --> X["matched but claimed higher → except:"]
    X --> L
    L --> Y["write groups, layers in convention order,<br/>features-isolated (if ≥ 2 features), built-in checks,<br/>and a comment listing ungrouped modules"]
```

Details that make the output trustworthy:
- **Wildcards beat exact names.** `*Networking` also matches `Networking`, and keeps
  matching `PaymentsNetworking` when it's added next year. A pattern is only kept if it adds
  a module the earlier ones didn't, so there's no `["*App", "App"]` redundancy.
- **No module in two layers.** An executable named `DemoClient` joins `app`. The `data`
  group's `*Client` also matches it, so `data` gets `except: ["DemoClient"]`. Otherwise
  the generated config would fail its own validation.
- **Every generated config is tested to parse and resolve without diagnostics** against the
  project it was generated for. The CLI test goes further: `init` on the multi-package
  fixture, then `check` on the result must pass.
- It refuses to overwrite an existing `strata.yml` without `--force`, and `--stdout` prints
  a suggestion without writing anything.

---

## 5. Testing the CLI for real

Unit tests can't catch a wrong exit code or a message that ends up on the wrong stream. So
`StrataCLITests` runs the **actual binary**, as CI would:

```swift
let result = try CLI.run("check", Fixtures.url("spm-implicit-imports").path)
#expect(result.status == 1)
#expect(result.stdout.contains("Sources/CheckoutFeature/Checkout.swift:2"))
```

Output is captured into **temporary files** rather than pipes, so there's no pipe buffer
to fill up and no deadlock to reason about (compare step 2, §5).

| Test | Checks |
|------|--------|
| clean fixture | exit 0, exact one-line output, empty stderr |
| implicit-imports fixture | exit 1, file:line in output, no color codes when piped |
| cycle fixture | exit 1, both cycles shown |
| `--strict` | the same warnings-only project exits 0 without it and 1 with it |
| invalid config | exit 2, nothing on stdout, the exact message with line on stderr |
| missing directory | exit 2 |
| `exclude:` | all fixtures together, minus three, gives a clean run |
| `init` | writes a config, `check` passes on it, refuses to overwrite, `--force` works |

Totals for this step: 19 new engine and `init` tests, 4 reporter tests, 10 CLI tests.

---

## 6. Try it yourself

1. A rule says `from: features, allow: [interfaces]`. `SearchFeature` imports `Alamofire`.
   Violation?
2. `App` declares `UIComponents` and imports only `DesignTokens`, which `UIComponents`
   re-exports. Which rules fire?
3. Why is a config typo exit code 2 and not 1?
4. An exception has `from: Core, to: Utilities` and no `rule`. The graph has the cycle
   `Core → Utilities → Core`, and `Utilities → Core` is also an implicit dependency. What
   gets exempted?

<details>
<summary>Answers</summary>

1. No. Allow-lists only restrict first-party targets. To ban `Alamofire` in features, use
   `deny_modules: [Alamofire]`.
2. Neither. `DesignTokens` is visible through the declared `UIComponents`, so it's not
   implicit, and `UIComponents` counts as used because something it re-exports is imported.
3. Exit 1 means "your code breaks the rules". A broken config means the code wasn't
   checked at all, and the fix is in a different place. CI dashboards and humans should
   be able to tell the two apart.
4. The cycle, because the exception matches its `Core → Utilities` edge. The implicit
   dependency is on the edge `Utilities → Core`, which the exception's `from`/`to` don't
   match, so it's still reported.

</details>
