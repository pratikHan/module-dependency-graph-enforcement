# Configuration: `strata.yml`

Strata reads `strata.yml` (or `strata.yaml`) from the root of the repository. Without one,
`strata check` still runs the built-in checks: cycles, and undeclared or unused
dependencies. `strata init` writes a starter config inferred from your module names.

```yaml
version: 1
exclude: [Tests/Fixtures]

groups:
  app: App
  features: "*Feature"
  interfaces: "*Interface"
  data: [Networking, Persistence]
  domain: Domain

layers: [app, features, interfaces, data, domain]

rules:
  - id: features-isolated
    from: features
    deny: features
    message: "Features talk to each other through *Interface modules."
  - no_unused_dependencies: warning

exceptions:
  - from: LegacyCheckoutFeature
    to: ProfileFeature
    rule: features-isolated
    reason: "JIRA-1234, remove after the checkout rewrite"
```

Every key is checked. A typo is an error with its line number and a suggestion
(`strata.yml:4: error: Unknown key 'layer' in the config. Did you mean 'layers'?`), so a misspelled rule can't silently do
nothing.

| Key | What it is |
|-----|------------|
| [`version`](#version) | Always `1` for now. |
| [`exclude`](#exclude) | Paths Strata ignores. |
| [`groups`](#groups) | Named sets of your modules. Rules are written in terms of groups. |
| [`layers`](#layers) | Groups in order, top first. Each may only depend on the ones below it. |
| [`rules`](#rules) | Dependency rules, built-in checks and size limits. |
| [`exceptions`](#exceptions) | Documented exemptions, each with a reason. |

---

## `version`

```yaml
version: 1
```

Optional. If present it must be `1`, so a future format change can't be misread.

## `exclude`

```yaml
exclude: [Tests/Fixtures, Vendor/SomeSDK]
```

Paths relative to the repository root. Packages, Xcode projects and source files under
them are ignored. Strata always skips hidden directories (`.build`, `.git`, `.swiftpm`),
`DerivedData`, `Pods`, `Carthage` and `node_modules`.

## `groups`

A group is a named set of **first-party** modules: modules defined in your repository,
not external packages or system frameworks.

**Short form:** one pattern or a list of patterns that match module names.

```yaml
groups:
  app: App
  features: "*Feature"              # quote patterns that start with *
  data: [Networking, Persistence, "*Repository"]
```

**Long form:** select modules by name, path, tag or kind.

```yaml
groups:
  features:
    modules: ["*Feature"]
    except: [FeatureFlags]          # names to leave out
    kinds: [library]                # leaves out test targets, e.g. SearchFeatureTests
  core:
    paths: ["Packages/Core/**"]     # where the module's sources are
  legacy:
    tags: ["project:LegacyApp"]     # every target of one Xcode project
```

| Field | Matches modules… |
|-------|------------------|
| `modules` | whose name matches a pattern |
| `paths` | whose source directory, relative to the repository root, matches a path pattern |
| `tags` | with a tag: `package:<name>` for targets of a Swift package, `project:<name>` for targets of an Xcode project |
| `kinds` | of a kind: `library`, `executable`, `test`, `macro`, `plugin` |
| `except` | **not** matching any of these name patterns |

A module is in the group when it matches any of `modules`, `paths` or `tags` (or only
`kinds` is given), has one of the `kinds` if any are listed, and matches none of `except`.

**Patterns.** `*` matches any run of characters and `?` one character. In `paths`, `*`
and `?` stay within one directory, `**` crosses directories, and `**/` matches zero or
more whole directories. Matching is case-sensitive, like Swift module names.

A group or pattern that matches no module is a **warning**: usually a typo or a renamed
module.

> **Test targets.** `"*Feature*"` also matches `SearchFeatureTests`. Use `"*Feature"`, or
> add `kinds: [library]`, if tests should be left out.

## `layers`

```yaml
layers: [app, features, interfaces, data, domain]
```

Group names, **top layer first**. A module may depend on modules in layers *below* its
own, and on modules in its own layer. Depending on a layer above is a `layers` violation.

Modules that aren't in any layer aren't checked by this rule. A module can be in only one
layer: if two layered groups both match it, that's an error.

**Long form:**

```yaml
layers:
  order: [app, features, interfaces, data, domain]
  allow_same_layer: false     # modules in one layer may not depend on each other
  severity: warning           # error (default), warning or off
```

## `rules`

A list. Each item is one of three things.

### Dependency rules

```yaml
rules:
  - id: features-isolated          # shown in reports; used by exceptions and baselines
    from: features                 # a group or a list of groups
    deny: features                 # groups `from` must not depend on
    message: "Features talk to each other through *Interface modules."
    severity: error                # error (default), warning or off

  - id: features-use-interfaces
    from: features
    allow: [interfaces, domain, shared]   # the ONLY first-party groups `from` may use

  - id: pure-domain
    from: domain
    deny_modules: [UIKit, SwiftUI, "Firebase*"]   # any module by name, external and system ones too
```

| Field | Meaning |
|-------|---------|
| `id` | Required. A short name for the rule. |
| `from` | Required. The groups the rule restricts. |
| `deny` | Groups that `from` must not depend on. |
| `allow` | When present, `from` may depend only on first-party modules in these groups. External and system modules aren't affected (restrict those with `deny_modules`). |
| `deny_modules` | Module name patterns that `from` must not depend on, including external packages and system frameworks. |
| `message` | Printed with every violation: say *why* the rule exists and what to do instead. |
| `severity` | `error` (default), `warning` or `off`. |

### Built-in checks

```yaml
rules:
  - no_cycles: error                  # default: error
  - no_implicit_dependencies: error   # default: error
  - no_unused_dependencies: warning   # default: warning
```

These run whether or not they're listed. List one to change its severity, or set it to
`off`. See [rules.md](rules.md) for exactly what each one checks.

### Limits

```yaml
rules:
  - limits:
      id: small-shared-modules       # optional; default "limits"
      from: shared                   # optional; default every first-party module
      max_fan_in: 40                 # modules that depend on it directly
      max_fan_out: 15                # modules it depends on directly
      max_transitive_dependencies: 120
      max_depth: 8                   # longest chain of dependencies below it
      severity: warning              # default: warning
```

Only the limits you set are checked. Limits measure your architecture, so system
frameworks and test targets aren't counted. `strata metrics` shows the current values.
List `limits` more than once, with different `id`s, for different limits per group.

## `exceptions`

```yaml
exceptions:
  - from: LegacyCheckoutFeature
    to: ProfileFeature
    rule: features-isolated     # optional: without it, every rule is exempted
    reason: "JIRA-1234, remove after the checkout rewrite"
```

A dependency from `from` to `to` (both may be patterns) doesn't break `rule`. `reason`
is required, so every exemption explains itself in review. For a cycle, an exception on
any one of its edges exempts the cycle.

An exception that no longer matches any violation is reported, so it gets deleted once
the problem is fixed instead of lingering.

**Exceptions or a baseline?** Use an exception for a dependency you've decided to accept,
with a reason. Use a [baseline](commands.md#strata-baseline) for the existing violations
you plan to fix but can't fix today.

## How Strata finds modules

| Source | What becomes a module |
|--------|-----------------------|
| `Package.swift` (every one in the repository) | each target; its declared dependencies come from the manifest |
| `.xcodeproj` (`.pbxproj` and Xcode 27's `.xcproj`) | each native target that builds Swift or Objective-C code, plus the local packages it uses |
| `import` statements | an "imported" edge from the module whose source file contains them |
| Remote packages, binary frameworks | external modules: they appear in the graph but aren't in groups |
| `UIKit`, `Foundation`, … | system modules: shown only with `strata graph --system` |

A dependency can be **declared** (in a manifest or project), **imported** (in source), or
both. Declared but never imported is *unused*; imported but not declared is *implicit*.
