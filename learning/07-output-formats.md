# Step 7 — Output formats: JSON, SARIF, JUnit, GitHub annotations

**Goal:** get violations to where people actually look: inline on the pull request, in
GitHub's code-scanning tab, in the CI system's test results, and in scripts (FR-20). Plus
snapshot tests for every format (NFR-6), and Strata checking itself.

| File | What it does |
|------|--------------|
| `StrataReporters/Reporter.swift` | `Reporter` protocol, `ReportFormat` enum |
| `StrataReporters/Report.swift` | The report every format renders, with the location fallback |
| `StrataReporters/JSONReporter.swift` | Everything, for scripts |
| `StrataReporters/SARIFReporter.swift` | SARIF 2.1.0, for GitHub code scanning |
| `StrataReporters/JUnitReporter.swift` | JUnit XML, for CI test-result views |
| `StrataReporters/GitHubReporter.swift` | `::error file=…` workflow commands |
| `StrataRules/Engine/RuleDescriptor.swift` | Describes each rule that ran |
| `StrataCLI/ReportOptions.swift` | `--format` and `--report FORMAT=PATH` |
| `strata.yml` (repo root) | Strata's own architecture rules |

---

## 1. One report, many renderers

```mermaid
flowchart LR
    R[("Report<br/>violations · diagnostics · comparisons<br/>rules · manifests · repo prefix")]
    R --> T[TextReporter] --> T1[terminal / CI log]
    R --> J[JSONReporter] --> J1[scripts, dashboards]
    R --> S[SARIFReporter] --> S1[GitHub code scanning]
    R --> U[JUnitReporter] --> U1[CI test results]
    R --> G[GitHubReporter] --> G1[annotations on the PR]
```

Every reporter is a pure function `Report → String` behind one protocol:

```swift
public protocol Reporter: Sendable {
    func render(_ report: Report) -> String
}
```

So the CLI doesn't care which format it renders, adding a format touches nothing else, and
one analysis can feed several outputs. That's what `--report` uses:

```sh
strata check --format github --report sarif=strata.sarif --report junit=junit.xml
#            └ stdout ─────┘ └ extra files, from the same run ───────────────────┘
```

Running the analysis once per format would double or triple CI time, since extraction
is the slow part.

---

## 2. Three things every format needed

### 2.1 Every violation needs a place

GitHub code scanning ignores results without a location, and an annotation without a
file shows up only in the log, not on the diff. But some violations have no import line:

| Violation | Has import lines? | Where to point instead |
|-----------|:----------------:|------------------------|
| implicit dependency, layers, cycles | ✅ | the `import` |
| unused dependency | ❌ | **the module's `Package.swift`**: that's where you fix it |
| size limit | ❌ | the module's `Package.swift` |
| declared-only dependency rule | ❌ | the module's `Package.swift` |

So extraction now records each module's manifest (`ExtractionResult.manifests`), and one
function decides for every format:

```swift
public func locations(of violation: Violation) -> [(file: String, line: Int?)] {
    if !violation.locations.isEmpty { return violation.locations.map { ($0.file, $0.line) } }
    return manifests[violation.from].map { [($0, nil)] } ?? []
}
```

Putting this in `Report` rather than in each reporter means the formats can't disagree.
The text output benefits too: unused dependencies now show `Packages/Checkout/Package.swift`.

### 2.2 Paths relative to the repository

Strata reports paths relative to the directory it checked. GitHub needs paths relative to
the **repository root**. They differ when the app lives in a subdirectory:

```
repo/                         ← GitHub's root
└── ios/app/                  ← strata check ios/app
    └── Sources/Feature/A.swift
          Strata says:  Sources/Feature/A.swift
          GitHub needs: ios/app/Sources/Feature/A.swift
```

The CLI asks `git rev-parse --show-prefix` (the same command `--since` uses) and passes the
prefix in `Report.repositoryPathPrefix`. SARIF, JUnit and GitHub annotations prepend it;
text and JSON stay relative to the checked directory. Outside a git repository the prefix
is empty. The CLI only runs git when a format needs the prefix.

### 2.3 Which rules ran

A clean run has no violations to describe, but SARIF lists every rule a tool checks, and a
JUnit report with zero tests looks broken. So `StrataConfig.activeRules` describes each
rule that ran:

```
layers                    Each layer may only depend on the layers below it: cli → reporters → rules → extractors → core.
extractors-are-independent  Each extractor stands alone; code they share belongs in StrataCore.
no_cycles                 Modules must not depend on each other in a cycle.
limits                    Size limits for 'features': max_fan_out 10, max_depth 6.
```

A dependency rule without a `message` gets a generated summary ("'features' must not depend
on 'features'.").

---

## 3. The formats

### 3.1 JSON: everything, versioned

The complete report: summary counts, violations with their stable `key`, exempted
violations with the exception that exempted them, unused exceptions, diagnostics,
baseline/`--since` comparisons and rules. Two promises:
- **`formatVersion`**: scripts can check it and fail clearly if the shape changes.
- **Stable bytes**: keys are sorted, absent values are **omitted** (not `null`), and there's
  no timestamp. Two runs on the same project give the same file.

### 3.2 SARIF: the standard for static analysis

SARIF (Static Analysis Results Interchange Format) is an OASIS standard. GitHub code
scanning, Azure DevOps and many IDEs read it.

```mermaid
flowchart TD
    L["log: $schema, version 2.1.0"] --> RUN[runs]
    RUN --> D["tool.driver<br/>name · version · informationUri<br/>rules[ ]: id, shortDescription, defaultConfiguration.level"]
    RUN --> I["invocations[ ].toolExecutionNotifications<br/>config warnings, unused exceptions"]
    RUN --> RES["results[ ]<br/>ruleId + ruleIndex → rules[ ]<br/>level · message<br/>locations[1] · relatedLocations<br/>partialFingerprints"]
```

What each choice buys:
- **`partialFingerprints: {"strataKey/v1": key}`.** GitHub tracks alerts across commits.
  If a line moves, the same alert should stay open, not close and reopen as a "new" one.
  Step 6's stable key is exactly that identity. The `/v1` lets the key format change later
  without confusing GitHub.
- **One primary location plus `relatedLocations`.** A cycle has several imports. The alert
  shows at the first; the rest are linked from it.
- **Config warnings are `toolExecutionNotifications`, not results.** "Pattern 'Serach\*'
  matches no module" is about Strata's configuration, not about the code, so it shouldn't
  become a code-scanning alert.
- **URIs are percent-encoded.** `Sources/Search Feature/A.swift` becomes `…/Search%20Feature/…`,
  because SARIF locations are URIs.

**Validated against the official schema.** Unit tests check structure (every `ruleIndex`
points to its rule, every result has a location). Separately, the sample, cycle, clean and
layer-violation outputs were all validated against OASIS's `sarif-schema-2.1.0.json` with
a JSON Schema validator. Writing to a standard without checking against it is guessing.

### 3.3 JUnit XML: CI's lingua franca

| Strata | JUnit |
|--------|-------|
| a rule that ran | `<testsuite name="rule-id">` |
| a violation | `<testcase name="A → B" file=… line=…>` |
| error violation | `<failure message="reason">reason + hint + locations</failure>` |
| warning violation | a passing test case with `<system-out>warning: …</system-out>` |
| rule without violations | one passing `<testcase>` named after the rule's description |

Two deliberate choices:
- **Warnings aren't failures.** JUnit has no "warning", only pass and fail. If warnings were
  failures, the CI dashboard would say "3 failed" while `strata check` exited 0. The failure
  count matches the exit code.
- **Clean rules still appear.** "7 tests, 0 failures" proves the checks ran; "0 tests" looks
  like a misconfigured job.

Only `& < > "` are escaped. `'` only needs escaping inside single-quoted attributes, and
Strata never writes those, so `doesn't` stays readable instead of `doesn&apos;t`.

### 3.4 GitHub workflow commands: annotations on the diff

GitHub Actions reads special lines from a step's output:

```
::error file=ios/app/Sources/CheckoutFeature/Checkout.swift,line=2,title=Strata%3A no_implicit_dependencies::CheckoutFeature → Networking: 'CheckoutFeature' imports 'Networking' but doesn't declare it as a dependency.
└─┬──┘ └────────────────────────── properties ──────────────────────────────────┘  └─ message ─┘
```

Escaping follows GitHub's own toolkit, because a stray `,` or newline would corrupt the
command:

| Character | In the message | In a property value |
|-----------|---------------|---------------------|
| `%` | `%25` | `%25` |
| newline | `%0A` | `%0A` |
| `:` | as is | `%3A` |
| `,` | as is | `%2C` |

That's why the title is `Strata%3A no_implicit_dependencies`. One annotation per
violation, at its first location; other locations (the rest of a cycle) are listed in the
message. Config warnings and unused exceptions become `::warning` annotations on
`strata.yml` itself. The output ends with the plain summary line, so the log still says
how the run went.

---

## 4. Snapshot tests (NFR-6)

Each format's exact output for one carefully built `sampleReport` lives in a file:

```
Tests/StrataReportersTests/Snapshots/
  sample.text.txt   sample.json.json   sample.sarif.sarif   sample.junit.xml   sample.github.txt
```

The sample exercises everything at once: a hint containing `"`, `&` and `<`; a cycle
with two locations; a warning without locations, which must fall back to its manifest; a
path with a space; diagnostics; an exemption; an unused exception; baseline and `--since`
comparisons; a rule without violations; and the `ios/` prefix.

```mermaid
flowchart LR
    T[run test] --> E{snapshot file exists?}
    E -- no --> W["write it, FAIL:<br/>'Recorded snapshot … Review it'"]
    E -- yes --> C{output == file?}
    C -- yes --> P[pass]
    C -- no --> F["FAIL: first differing line,<br/>expected vs actual"]
    R["STRATA_RECORD_SNAPSHOTS=1"] --> W
```

A new snapshot **fails** the first time on purpose. Otherwise a bug in the very first run
would be recorded as "correct" and never questioned. The snapshots were reviewed by
reading them, and that review caught a real gap: unused exceptions appeared in text and
JSON but not in GitHub annotations or SARIF.

Snapshot files are also the best **documentation** of each format: open one to see exactly
what Strata produces.

---

## 5. Dogfooding: Strata checks itself

With `--format github` working, the honest test was to point Strata at its own repository:

```
✗ no_implicit_dependencies · error · 5
  StrataReportersTests → StrataRules   (imported in 3 files, never declared)
  …
! no_unused_dependencies · warning · 5
  StrataCLI → StrataXcode              (a placeholder, never imported)
  …
```

Five test targets imported `StrataCore` or `StrataRules` without declaring them. That's
exactly the bug class Strata exists for: it built only because SwiftPM exposes transitive
modules. Fixes:

| Finding | Fix |
|---------|-----|
| test targets importing undeclared modules (5) | declared them in `Package.swift` |
| `StrataCLI → StrataXcode`, `StrataReportersTests → StrataTestSupport`, `StrataXcodeTests → StrataTestSupport` unused | removed |
| `StrataXcode → StrataCore` unused | **exception**: placeholder until step 8 |
| `StrataCLITests → StrataCLI` unused | **exception**: declared so `swift test` builds the binary the tests run |

The repository now has its own `strata.yml`. It layers Strata's targets (cli → reporters →
rules → extractors → core), keeps `ArgumentParser` and `Yams` out of `StrataCore`, keeps
the extractors independent of each other, and keeps test support out of the libraries. CI
runs `strata check --format github` on every push, so Strata's architecture is enforced
by Strata, and the GitHub workflow in the README is exercised for real.

---

## 6. Exit codes, completed

| Code | Meaning |
|------|---------|
| 0 | no (new) errors |
| 1 | rules broken (`--strict`: warnings too) |
| 2 | Strata couldn't run: config, project, manifest, git ref, **unwritable `--report` path** |
| 64 | invalid arguments, e.g. `--format xml` (ArgumentParser's standard `EX_USAGE`) |

The format never changes the exit code. `--format json` with violations still exits 1.

---

## 7. How it's tested

- **FormatSnapshotTests:** five snapshots, plus determinism.
- **SARIFTests:** rule indexes, a location on every result, repository-relative and
  percent-encoded URIs, fingerprints equal the stable keys.
- **JUnitTests:** parses with `XMLParser`, 4 test cases and 2 failures, escaping.
- **GitHubTests:** escaping matches GitHub's toolkit, annotation counts, summary last.
- **FormatOptionTests (CLI):** JSON on stdout, exact GitHub output inside and outside a git
  repository (prefix `ios/app/`), `--report` writing SARIF and JUnit alongside text, usage
  errors (64), unwritable report path (2).

---

## 8. Try it yourself

1. Why does the SARIF result for an unused dependency point at `Package.swift` with no
   line number, rather than leaving out the location?
2. A violation's import moves from line 3 to line 40. What happens to its GitHub
   code-scanning alert?
3. Why are warnings passing test cases in JUnit?
4. Strata checks `ios/app` in a repository. Its JSON output says
   `Sources/A.swift`, and its SARIF says `ios/app/Sources/A.swift`. Why the difference?

<details>
<summary>Answers</summary>

1. GitHub code scanning ignores results without a location, so the alert would vanish. The
   manifest is where the dependency is declared, so it's where the fix goes. There's no line
   because Strata doesn't know which line of `Package.swift` declares it.
2. It stays the same alert. GitHub matches alerts by `partialFingerprints`, and
   `strataKey/v1` has no line number in it.
3. So the failure count matches Strata's exit code. JUnit has no "warning" state; counting
   warnings as failures would make the dashboard say "failed" for a run that passed.
4. JSON is for scripts working inside the checked directory. SARIF is read by GitHub, which
   resolves paths from the repository root, so it gets the `git rev-parse --show-prefix`
   prefix.

</details>
