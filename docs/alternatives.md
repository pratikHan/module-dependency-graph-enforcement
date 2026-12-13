# Alternatives, and when to use them

Strata isn't the only way to keep a modular iOS codebase in shape. This page says what
each alternative does well, so you can pick the right tool, or combine them.

| | Works on | Unit | Layering rules | Implicit / unused deps | Cycles via imports | Graph and metrics |
|-|----------|------|----------------|------------------------|--------------------|-------------------|
| **Strata** | Swift packages, Xcode projects, mixed and Tuist-generated | module | yes, from a config | yes | yes | HTML, DOT, Mermaid, metrics, diff |
| **SwiftPM** | Swift packages | module | no | warns about implicit ones during the build | declared only | no |
| **Tuist** | Tuist-managed projects | module | no | yes (`tuist inspect dependencies`) | declared only | `tuist graph` |
| **SwiftLint custom rules** | any Swift code | file | by regex over paths and `import` lines | no | no | no |
| **Harmonize** | any Swift code | type, function | yes, written as unit tests | no | no | no |

## SwiftPM itself

Recent SwiftPM versions (seen with Swift 6.4) warn when a target imports a module it
doesn't declare:

```
warning: 'CheckoutFeature' is missing a dependency on 'Networking' because dependency scan
of Swift module 'CheckoutFeature' discovered a dependency on 'Networking'
```

That's useful, but it's a warning among hundreds of build lines, it only covers Swift
packages, and SwiftPM has no notion of layers or of which dependencies your architecture
allows. Strata turns the same fact into a failing check with a file and line, alongside
the rules that SwiftPM can't express.

## Tuist

If your project is generated with Tuist, `tuist inspect dependencies` finds implicit and
redundant dependencies, and `tuist graph` draws the graph. Use them. Strata adds layering
and allow/deny rules, documented exceptions, a baseline for legacy code, and the same
checks for code that isn't managed by Tuist. Strata reads Tuist-*generated* Xcode
projects, so the two work side by side.

## SwiftLint custom rules

A common workaround is a regex rule: "files under `Features/` must not contain
`import Persistence`". It works for one or two rules, but it sees one file at a time. It
can't see manifests (declared but unused dependencies), cycles, or transitive paths,
and every new module needs a new regex. Strata works on the module graph: one
`features: "*Feature"` line covers modules that don't exist yet.

## Harmonize

[Harmonize](https://github.com/perrystreetsoftware/Harmonize) enforces architecture
*inside* modules: "every ViewModel must be `@MainActor`", "use cases must not reference
UIKit types". Rules are unit tests over the code's syntax. It's a complement, not an
alternative: Harmonize checks how code is written, and Strata checks which modules
depend on which. Many teams will want both.

## Outside the Swift world

The idea isn't new. [ArchUnit](https://www.archunit.org) and
[Konsist](https://docs.konsist.lemonappdev.com) enforce architecture on the JVM, and
[dependency-cruiser](https://github.com/sverweij/dependency-cruiser) does it for
JavaScript and TypeScript. Strata brings the module-level part of that to iOS, where the
graph is split across `Package.swift` files and Xcode projects.
