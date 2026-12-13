# Step 4 — The config: `strata.yml`

**Goal:** let teams write down their architecture as data: which modules form which
groups, how groups are layered, which dependencies are forbidden. Read it reliably, report
every mistake with its line number, and resolve each group to real modules. Checking the
rules against the graph is step 5. This step makes sure the rules themselves make sense.

| File | What it does |
|------|--------------|
| `StrataRules/Config/StrataConfig.swift` | The model: groups, layers, rules, limits, exceptions, severities |
| `StrataRules/Config/ConfigParser.swift` | YAML → model, with line-accurate errors and "did you mean" |
| `StrataRules/Config/Glob.swift` | `*Feature`, `Packages/**/Sources` pattern matching |
| `StrataRules/Config/ResolvedConfig.swift` | Config + graph → which modules are in which group and layer |
| `StrataRules/Config/ConfigLoader.swift` | Finds and reads `strata.yml` |
| `Tests/Fixtures/spm-layered/strata.yml` | A complete, valid example |

New dependency: [Yams](https://github.com/jpsim/Yams) 5.4, the standard Swift YAML
library (decision D1: YAML, because non-Swift people can edit it too).

---

## 1. A tour of the format

```yaml
version: 1
exclude: [Tests/Fixtures]               # paths Strata ignores

groups:                                 # named sets of YOUR modules
  app: App                              # one name
  features:                             # long form
    modules: ["*Feature"]               # name patterns (quote anything starting with *)
    kinds: [library]                    # only libraries: leaves out SearchFeatureTests
    except: [FeatureFlags]              # never these
  interfaces: ["*Interface", "*API"]    # short form: a list of patterns
  data: { paths: ["Packages/Data/**"] } # by source location
  core: { tags: ["package:Core"] }      # by tag (step 2 tags every module with its package)

layers: [app, features, interfaces, data, core]   # top first; each may only depend downward

rules:
  - id: features-isolated               # a dependency rule
    from: features
    deny: features
    message: "Features must talk through *Interface modules."
  - id: features-only-down
    from: features
    allow: [interfaces, core]           # allow-list: any other first-party group is forbidden
  - id: pure-domain
    from: core
    deny_modules: [UIKit, SwiftUI]      # module patterns, external and system modules too
  - no_cycles: error                    # built-in checks: just a severity
  - no_implicit_dependencies: error
  - no_unused_dependencies: warning
  - limits:                             # size limits
      from: features
      max_fan_out: 10
      max_depth: 6

exceptions:                             # documented exemptions
  - from: LegacyCheckoutFeature
    to: ProfileFeature
    rule: features-isolated             # optional: omit to exempt from every rule
    reason: "JIRA-1234, remove after the checkout rewrite"   # required
```

### Defaults

An **empty file is a valid config**. Every built-in check runs with its default:

| Rule | Default | Why |
|------|---------|-----|
| `no_cycles` | error | cycles are always a defect (FR-7: "on by default") |
| `no_implicit_dependencies` | error | the build works by accident, and will break when someone else changes their manifest |
| `no_unused_dependencies` | warning | wasted build time, but harmless |
| `layers` | error | only runs when `layers` is configured |
| dependency rules | error | |
| `limits` | warning | thresholds are judgment calls |

`severity: off` disables a rule.

---

## 2. The model

```mermaid
flowchart LR
    subgraph strata.yml
        G[groups] --> L[layers]
        G --> DR[dependency rules<br/>from / allow / deny]
        G --> LI[limits<br/>from]
        R[rule ids] --> EX[exceptions<br/>rule]
        BI[built-in checks<br/>no_cycles · no_implicit · no_unused]
    end
    G -. "resolve against<br/>the graph" .-> M[(modules)]
```

Rules refer to **groups**, never to module names directly. That's deliberate: "features
may not depend on features" survives adding the 40th feature module, while a list of
module names wouldn't. Module names appear only where they must: in group patterns, in
`deny_modules` (for external modules like `UIKit`, which can't be in groups), and in
exceptions.

Every rule has an **id**. Built-ins have fixed ids (`no_cycles`, `layers`, …), and
dependency rules and limits get theirs from the config. Violations (step 5) will name the
rule that was broken, and exceptions name the rule they exempt.

---

## 3. Parsing: why not just `Codable`?

The easy way would be `struct StrataConfig: Decodable` plus `YAMLDecoder`. It fails the
user in exactly the cases that matter:

| Mistake | `Codable` | Node-tree parser |
|---------|-----------|------------------|
| `alow: app` (typo) | silently ignored: the rule allows nothing, and nobody notices | `7: Unknown key 'alow' in a rule. Did you mean 'allow'?` |
| `from: featurs` | decodes fine, and the rule matches nothing | `7: Unknown group 'featurs'… Did you mean 'features'?` |
| three mistakes | reports the first, as a coding path like `rules[1].from` | reports all three, each with its line |
| `features: *Feature` | "found undefined alias" | adds: *patterns that start with '\*' must be quoted* |

So the parser uses Yams only to turn text into a **tree of nodes**. Each node knows its
line (`node.mark?.line`). The parser then walks the tree by hand:

```mermaid
flowchart TD
    T[text] --> Y["Yams.compose → node tree<br/>(syntax errors, duplicate keys)"]
    Y --> K["top level: known keys? version?"]
    K --> G["groups (first, so later parts<br/>can check group names)"]
    G --> L[layers] & R["rules<br/>dependency rule / built-in / limits"]
    R --> E["exceptions<br/>(needs every rule id)"]
    E --> C["whole-config checks<br/>unique ids, allow vs layers"]
    C --> O{"any errors?"}
    O -- no --> OK[StrataConfig + warnings]
    O -- yes --> NO["nil + every error, with line numbers"]
```

The order matters: groups are read before anything that references them, and rule ids
are known before exceptions refer to them.

**Errors are collected, not thrown.** Every helper (`mapping`, `stringList`, `int`,
`severity`, …) records a diagnostic and returns nil on a bad value, and parsing carries on.
One run shows the user everything to fix.

### Telling rule shapes apart

Items under `rules:` come in three shapes, recognized by their keys:

| Keys present | It's a… |
|--------------|---------|
| `id` or `from` | dependency rule: also needs `allow`, `deny` or `deny_modules` |
| exactly one: `no_cycles` / `no_implicit_dependencies` / `no_unused_dependencies` | built-in check: value is a severity or `{ severity: … }` |
| exactly one: `limits` | limits: a mapping with at least one `max_…` |

Anything else gets a targeted message, e.g. `layers` under `rules` says *"Configure
'layers' at the top level"*.

### YAML traps, handled

- **`off` is a boolean in YAML 1.1** (like `yes`, `no` and `on`, the "Norway problem":
  the country code `NO` becomes `false`). The parser reads the scalar's **raw text**, so
  `no_unused_dependencies: off` means the word "off".
- **`*` starts an alias** in YAML, so `*Feature` must be quoted. The raw error is "found
  undefined alias", so the parser adds the explanation.
- **Duplicate keys** (`app:` twice) are rejected by Yams. We turn its error into one
  message per repeated key, with the line of the repeat.

### "Did you mean …?"

Suggestions use the **edit distance** (Levenshtein distance): the fewest single-character
insertions, deletions or substitutions that turn one word into another. It's computed
with a small dynamic-programming table. For `alow` → `allow`:

|   |   | a | l | l | o | w |
|---|---|---|---|---|---|---|
|   | 0 | 1 | 2 | 3 | 4 | 5 |
| a | 1 | **0** | 1 | 2 | 3 | 4 |
| l | 2 | 1 | **0** | **1** | 2 | 3 |
| o | 3 | 2 | 1 | 1 | **1** | 2 |
| w | 4 | 3 | 2 | 2 | 2 | **1** |

Each cell is `min(left + 1, up + 1, diagonal + (letters differ ? 1 : 0))`. The bottom-right
corner, 1, is the answer: insert one `l`. A suggestion is shown when the distance is at most
2, or a third of the word's length for long words, so `grups` → `groups` is suggested, but
`banana` → `layers` isn't.

---

## 4. Glob patterns

| Pattern | Module names | Paths |
|---------|-------------|-------|
| `*` | any characters | any characters **except `/`** (one directory level) |
| `?` | one character | one character except `/` |
| `**` | (same as `*`) | anything, across directories |
| `**/` | — | zero or more whole directories |

```
*Feature               matches SearchFeature, Feature           not SearchFeatureTests
Packages/*/Sources     matches Packages/Core/Sources            not Packages/A/B/Sources
Packages/**/Sources    matches Packages/A/B/Sources, Packages/Sources
```

### How matching works

The pattern becomes a list of **tokens** (`literal`, `?`, `*`, `**/`), and a
dynamic-programming table answers "do tokens *t…* match text *s…*?", filled from the end:

```
matches[t][s] =
  literal c : text[s] == c  AND matches[t+1][s+1]
  ?         : one allowed char AND matches[t+1][s+1]
  *         : matches[t+1][s]                ← the star matches nothing more
              OR (allowed char AND matches[t][s+1])   ← the star eats one more character
  **/       : matches[t+1][s]                ← zero directories
              OR some later '/' at k with matches[t+1][k+1]
```

The naive approach, trying every way to split the text for each `*`, can be exponential
on patterns like `*a*a*a*b`. The table computes each (token, position) pair once.

---

## 5. Who is in a group?

Groups contain **first-party modules only**. External and system modules are restricted
by name with `deny_modules` instead. (Otherwise `modules: ["*"]` would quietly pull
`UIKit` into your app layer.)

```mermaid
flowchart TD
    M[module] --> FP{first-party?}
    FP -- no --> OUT[not in group]
    FP -- yes --> K{"kinds listed and<br/>module's kind not in them?"}
    K -- yes --> OUT
    K -- no --> X{"matches an 'except' pattern?"}
    X -- yes --> OUT
    X -- no --> S{"any modules / paths / tags given?"}
    S -- "no (kinds only)" --> IN[in group]
    S -- yes --> ANY{"matches ANY of them?"}
    ANY -- yes --> IN
    ANY -- no --> OUT
```

So `modules`, `paths` and `tags` are **alternatives** (OR): "everything named `*Feature`,
plus whatever lives in `Packages/Features`". `kinds` and `except` are **filters** (AND
NOT): "…but only libraries, and never `FeatureFlags`".

A module may be in several groups. It can be in **at most one layer**, though, because
"which layer is this in?" must have one answer.

---

## 6. Two-phase validation

Some mistakes are visible in the file alone. Others only show up next to the real
project:

| Phase | Checks | Example |
|-------|--------|---------|
| **Parse** (`ConfigParser`) | YAML syntax, unknown keys, value types, missing `id`/`from`/`reason`, unknown groups and rule ids, duplicate ids, a rule that allows and denies the same group, `allow` entries the layers forbid (warning) | `Unknown group 'featurs'` |
| **Resolve** (`ResolvedConfig`) | groups that match nothing, patterns that match nothing (typo or renamed module), modules in two layers (error) | `Pattern 'Serach*' in group 'features' matches no module.` |

> **Changed in step 5:** stale exceptions were first detected here, by checking whether
> an exception's modules still exist. Step 5 moved that check into the rule engine, which
> can also see exceptions whose modules exist but which no longer exempt anything.

The stale-exception check keeps the exceptions list from rotting. When a legacy
module is deleted, its exemption is flagged for removal.

`deny_modules` patterns that match nothing are **not** warned about: denying `UIKit` in
the domain layer is meant to prevent the import, so matching nothing is the goal.

---

## 7. What's not here yet

- **Evaluating rules**: step 5 turns `ResolvedConfig` + graph into violations.
- **`exclude:`** is parsed but not yet passed to the extractors. *(Done in step 5.)*
- **`strata init`** (FR-9, infer a starter config from naming conventions). *(Done in step 5.)*
- **Percentile limits** (FR-15: "above the 95th percentile") come with metrics output in
  step 9. Limits take plain numbers for now.

---

## 8. How it's tested

`Tests/StrataRulesTests` (22 tests):

- **GlobTests:** names and paths, `*` vs `**` vs `**/`, case sensitivity, empty strings,
  and a backtracking-heavy pattern.
- **ConfigParserTests:** a full config decoded field by field; defaults; and the *exact*
  messages and line numbers for invalid YAML, unquoted `*`, typos, unknown groups,
  exceptions without reasons, every rule-shape mistake, value errors, duplicate keys and the
  layer conflict warning.
- **ResolvedConfigTests:** membership semantics (OR selectors, `kinds` and `except`
  filters, first-party only), dead patterns, layers, a module in two layers.
- **FixtureConfigTests:** the real `spm-layered/strata.yml` against the real extracted
  graph: no diagnostics, and every first-party module except the test target lands in
  exactly one layer.

Asserting the exact message text is deliberate. Error messages are part of the user
interface, and a test that only checks "there was an error" wouldn't notice a message
becoming unhelpful.

---

## 9. Try it yourself

1. Which modules are in `{ modules: ["*Kit"], tags: ["package:UI"], except: [TestKit] }`
   if the project has `DesignKit` (tag `package:UI`), `TestKit`, `Buttons` (tag
   `package:UI`) and an external `SnapKit`?
2. `Glob("Sources/**/*.swift")`: does it match the path `Sources/A.swift`?
3. Why does the parser read groups before rules, but exceptions after rules?
4. A config sets `layers: [app, features]` and a rule `from: app, allow: [features]`.
   Is there a warning?

<details>
<summary>Answers</summary>

1. `DesignKit` and `Buttons`. `TestKit` is excluded by `except`, and `SnapKit` is external,
   so it's never in a group.
2. Yes. `**/` matches zero directories, then `*.swift` matches `A.swift`.
3. Rules mention groups, so group names must be known first. Exceptions mention rule
   ids, including ids defined by rules, so those must be known first.
4. No. `app` is above `features`, so depending downward is what the layers allow. The
   warning only fires when an allow entry points **up** the stack (or sideways when
   `allow_same_layer: false`).

</details>
