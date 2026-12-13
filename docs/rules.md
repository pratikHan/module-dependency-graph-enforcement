# Rules

What each rule checks, what it deliberately ignores, and how to fix a violation. Every
violation names the dependency (`From → To`), says why it's forbidden, and points to the
`import` lines behind it, or to the manifest when there is no import.

| Rule | Default | Catches |
|------|---------|---------|
| [`layers`](#layers) | error, when `layers` is configured | a module depending on a layer above it |
| [dependency rules](#dependency-rules) (`deny`, `allow`, `deny_modules`) | error | forbidden dependencies between groups, or on named modules |
| [`no_cycles`](#no_cycles) | error | dependency cycles, including ones created by undeclared imports |
| [`no_implicit_dependencies`](#no_implicit_dependencies) | error | modules imported without being declared |
| [`no_unused_dependencies`](#no_unused_dependencies) | warning | dependencies declared but never imported |
| [`limits`](#limits) | warning | modules above a fan-in, fan-out, depth or size limit |

All rules see the **same graph**: a dependency counts whether it's declared, imported or
both. An `import` you forgot to declare is still a dependency, and still breaks layering.

---

## `layers`

```
✗ layers · error · 1

  Domain → Persistence
    Layer 'domain' must not depend on layer 'data', which is above it.
    Packages/Core/Sources/Domain/Cart.swift:2
```

Layers are listed top first: `[app, features, interfaces, data, domain]`. A module may
depend downward and within its own layer (unless `allow_same_layer: false`). Modules in no
layer, external packages and system frameworks aren't checked by this rule.

**Fix:** move the code to the right layer, or invert the dependency: the lower layer
declares a protocol, and the upper layer implements it.

## Dependency rules

```yaml
- id: features-isolated
  from: features
  deny: features
  message: "Features talk to each other through *Interface modules."
```

```
✗ features-isolated · error · 1
  Features talk to each other through *Interface modules.

  SearchFeature → ProfileFeature
    'features' must not depend on 'features'.
    Packages/Features/Sources/SearchFeature/SearchScreen.swift:4
```

- **`deny: [groups]`**: modules in these groups are forbidden.
- **`allow: [groups]`**: an allow-list for **first-party** modules: anything outside it is
  forbidden. External packages and system frameworks aren't affected.
- **`deny_modules: [patterns]`**: forbidden modules by name, including external and system
  ones: `UIKit` in the domain layer, `Alamofire` outside the networking layer.

The rule's `message` is printed above its violations. Write it for the person who broke
the rule: why it exists, and what to do instead.

## `no_cycles`

```
✗ no_cycles · error · 1

  Core → Utilities → Core
    Dependency cycle: Core → Utilities → Core.
    Sources/Core/Core.swift:1
    Sources/Utilities/Utilities.swift:1
```

SwiftPM rejects cycles among *declared* dependencies, but an undeclared `import` can close
a cycle that no manifest shows. Strata finds every cycle in the combined graph (Tarjan's strongly connected
components), reports each one once, and prints the shortest loop through it. When more
modules are tangled together than the loop shows, it lists them all.

**Fix:** remove one edge, usually by moving shared code down into a new module both sides
can use. An exception on any one edge of a cycle exempts the cycle.

## `no_implicit_dependencies`

```
✗ no_implicit_dependencies · error · 1

  CheckoutFeature → Networking
    'CheckoutFeature' imports 'Networking' but doesn't declare it as a dependency.
    Packages/Features/Sources/CheckoutFeature/CheckoutButton.swift:4
```

The module builds only because something else made `Networking` available first. Change
the build order, build the module alone, or turn on explicit modules, and it breaks.

Not reported:

- **System frameworks** (`UIKit`, `Foundation`, …), which are never declared.
- **Unknown modules**: a name that isn't any module in the graph might be an SDK framework
  Strata doesn't know. Strata doesn't guess.
- **Re-exports:** if a declared dependency has `@_exported import X`, using `X` is
  legitimate.
- Imports under `#if canImport(X)` are counted, since they're used whenever `X` exists.
  Imports inside comments and string literals aren't imports, and are ignored.

**Fix:** declare the dependency in `Package.swift` or the Xcode target. If the import is
leftover, delete it.

## `no_unused_dependencies`

```
! no_unused_dependencies · warning · 1

  ProfileFeature → Networking
    'ProfileFeature' declares a dependency on 'Networking' but never imports it.
    Packages/Features/Package.swift
```

An unused dependency costs build time, since the module waits for and rebuilds after
something it doesn't use, and it hides the real shape of the graph.

Not reported, because the dependency is used without an `import`:

- **Macros, plugins and executables:** used by the build, or embedded (an app extension).
- **System frameworks**: linking one you don't import is harmless.
- **Products with several modules:** used when *any* of their modules is imported.
- **Re-exports:** depending on a module only for what it re-exports still uses it.

It's a warning by default because some dependencies are used in ways no `import` shows,
like resources and Objective-C runtime lookups. Silence those with an exception.

**Fix:** delete the dependency.

## `limits`

```
! small-shared-modules · warning · 1

  Utilities
    'Utilities' has a fan-in of 10, above the limit of 8 (max_fan_in).
    Packages/Core/Package.swift
```

| Limit | Measures | A high value means |
|-------|----------|--------------------|
| `max_fan_in` | modules that depend on it directly | a "god module": changing it rebuilds a lot |
| `max_fan_out` | modules it depends on directly | it does too much, or it's an app shell |
| `max_transitive_dependencies` | everything it depends on, directly or not | slow to build and test alone |
| `max_depth` | the longest chain of dependencies below it | slow builds: the chain can't be parallelized |

Measured without system frameworks and test targets. `strata metrics` shows every value,
plus each module's *rebuild impact*: how many modules depend on it transitively.

---

## Severities and exit codes

Each rule is `error`, `warning` or `off`. `strata check` exits with:

| Code | When |
|------|------|
| `0` | no errors, or none that are new (see baselines and `--since`) |
| `1` | at least one error. With `--strict`, warnings count too |
| `2` | Strata couldn't run: invalid config, unreadable project or manifest, bad git ref, unwritable report |
| `64` | invalid command-line arguments |

A CI step can therefore tell "your change broke the architecture" (`1`) from "the check
itself is broken" (`2`).
