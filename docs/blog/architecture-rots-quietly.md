# Architecture rots quietly: enforcing module boundaries in iOS apps

*Pratik Hanchate · December 2026*

Every modular iOS app starts with a diagram. Features on top, then interfaces, domain,
data, and a small shared layer at the bottom. Arrows point down. Each feature builds,
tests and previews on its own. Build times are good.

Two years later, the diagram is still in the wiki, and it's wrong. Nobody decided to
break it. It broke one reasonable change at a time.

This post is about why that happens, why code review doesn't stop it, and a tool I built
to make the diagram enforceable: [Strata](https://github.com/pratikHan/module-dependency-graph-enforcement).

## Every step looks reasonable

Here's how a codebase rots, in four pull requests that each pass review.

**1. "Search needs to show a seller's profile."** `ProfileScreen` already exists, so
SearchFeature adds a dependency on ProfileFeature and pushes it. It's two lines. The
alternative is adding a route to ProfileInterface and teaching the app shell to resolve
it, which is more code for the same screen. The reviewer approves the smaller diff.

Search can no longer build, test or preview without Profile, and everything Profile
needs. Two features are now one.

**2. "Save the cart when items are added."** The quickest place is `Cart.add`, in the
domain layer, which imports Persistence. Now the domain depends on storage, so every
module that uses `Domain` (all of them) depends on Persistence too.

**3. "Checkout calls the payments API."** CheckoutFeature imports Networking. The author
forgets to add it to `Package.swift`, and it builds anyway: other features declare
Networking, so it's always built first. Nothing in the diff looks wrong, because the
missing line is in a file the diff doesn't touch.

**4. "`Product` gets a brand color."** `import SwiftUI` in the domain model, for one
`Color`. The domain can no longer be shared with a widget's timeline provider, a server,
or a command-line tool, and its tests need a UI framework.

None of these is a bad engineer making a bad decision. Each is a local optimum. The cost
is global, and it arrives later: slower builds, modules you can't extract, tests that need
half the app, a refactor that nobody can estimate.

## Why code review doesn't catch it

Review looks at a diff. Architecture is a property of the whole graph.

- **The rule isn't in the diff.** "Features don't import features" lives in a wiki page,
  or in someone's head. The reviewer has to remember it *and* notice that `ProfileFeature`
  is a feature.
- **The dependency isn't in the diff either.** An `import` in a Swift file is one line. A
  dependency in `Package.swift` is in another file, often another package. An
  *undeclared* import shows up nowhere at all, because it builds.
- **The consequence is transitive.** `Domain → Persistence` is one edge. That it makes
  *every* module depend on Persistence only shows up if you walk the graph.

SwiftPM does notice one of these. With Swift 6.4, building the example app prints:

```
warning: 'CheckoutFeature' is missing a dependency on 'Networking' because dependency scan
of Swift module 'CheckoutFeature' discovered a dependency on 'Networking'
```

That's a warning, in a log of hundreds of lines, that nobody reads on a green build.

## Make the diagram executable

The fix is to write the diagram down in a form a machine can check, and check it on
every pull request. That's what Strata does:

```yaml
# strata.yml
groups:
  app: App
  features: "*Feature"
  interfaces: "*Interface"
  data: [Networking, Persistence]
  domain: Domain
  shared: [DesignSystem, Utilities]

layers: [app, features, interfaces, data, domain, shared]

rules:
  - id: features-isolated
    from: features
    deny: features
    message: "Features talk to each other through *Interface modules."
  - id: pure-domain
    from: domain
    deny_modules: [UIKit, SwiftUI, AppKit]
```

Strata builds the module graph from two sources:

1. **What's declared:** every `Package.swift` in the repository, and every Xcode project,
   including Xcode 27's new `.xcproj` format, cross-project workspaces and
   Tuist-generated projects.
2. **What's used:** every `import` in every source file, found by a small lexer that skips
   comments and strings and understands `@testable`, `@_exported` and `#if`.

Then it checks the rules against the combined graph. An undeclared import is still a
dependency, so it still breaks layering, and it can still close a cycle no manifest shows.

## The example: RottingShop

To show this on code you can run, the repository includes
[RottingShop](../../Examples/RottingShop): a small shopping app with all four of the
changes above, plus a leftover dependency and a `Utilities` module everything imports.
It builds. Here's what Strata says:

```
✗ features-isolated · error · 1
  Features talk to each other through *Interface modules, so each one builds and tests alone.

  SearchFeature → ProfileFeature
    'features' must not depend on 'features'.
    Packages/Features/Sources/SearchFeature/SearchScreen.swift:4

✗ layers · error · 1

  Domain → Persistence
    Layer 'domain' must not depend on layer 'data', which is above it.
    Packages/Core/Sources/Domain/Cart.swift:2

✗ no_implicit_dependencies · error · 1

  CheckoutFeature → Networking
    'CheckoutFeature' imports 'Networking' but doesn't declare it as a dependency.
    Packages/Features/Sources/CheckoutFeature/CheckoutButton.swift:4

✗ pure-domain · error · 1
  The domain layer is plain Swift: no UI frameworks.

  Domain → SwiftUI
    'domain' must not depend on 'SwiftUI'.
    Packages/Core/Sources/Domain/Product.swift:2
  …
✗ 4 errors, 2 warnings in 13 modules (47 dependencies).
```

Every violation names the rule, the dependency, why it's forbidden and the line that
created it. In CI the same results become annotations on the pull request, at that line.

The graph makes the damage visible. Red edges break a rule, dashed edges are imported but
not declared, and dotted ones are declared but never imported:

![RottingShop's module graph](../images/rotting-shop-graph.png)

And `strata explain` answers the question every refactor starts with:

```
$ strata explain HomeFeature Persistence
'HomeFeature' depends on 'Persistence' in 2 ways:

  HomeFeature → Domain → Persistence
    HomeFeature → Domain   declared and imported (Packages/Features/Sources/HomeFeature/HomeScreen.swift:3)
    Domain → Persistence   declared and imported (Packages/Core/Sources/Domain/Cart.swift:2)  ✗ layers
  …
```

## Adopting it without stopping the world

A rule nobody can turn on is worthless, and no real codebase passes on day one. Strata
has two ways in:

- **A baseline.** `strata baseline` records today's violations in a JSON file you commit.
  `strata check` then fails only on *new* ones. The file is a ratchet: fixing a violation
  removes it, but new ones are never added unless you ask. The count only goes down.
- **`--since`.** `strata check --since origin/main` analyzes the repository a second time
  as it was at the merge base, and hides what already existed there. It compares
  *results*, not changed files, which matters: a one-line change to `Package.swift` can
  create a violation in a Swift file the pull request never touched.

Accepted exceptions live in the config, each with a mandatory reason, and Strata reports
exceptions that no longer match anything, so they get deleted once the problem is gone:

```yaml
exceptions:
  - from: CartFeature
    to: CheckoutFeature
    rule: features-isolated
    reason: "SHOP-212: checkout moves behind CheckoutInterface in the payments rewrite."
```

## Things I learned building it

**Implicit dependencies are the dangerous ones.** A declared dependency that breaks a
rule is visible in review if you know where to look. An undeclared one is invisible: it's
in no manifest, and it builds. It's also how "impossible" cycles get in. Treating imports
as first-class edges, not a lint on the side, was the most important design decision.

**Don't guess.** When a module imports something Strata can't identify, it might be an
SDK framework missing from Strata's list. Strata doesn't report it. A false positive
costs more trust than a missed edge case, because one wrong error teaches a team to
ignore the tool.

**Never pass by accident.** If a manifest doesn't load, or Xcode's script sandbox hides
the project, the honest answer is "I couldn't check", with exit code 2 and the reason,
not a green "no violations" over half a graph. CI can then tell "you broke the
architecture" from "the check is broken".

**Sandboxes are everywhere.** SwiftPM plugins run in one, and SwiftPM's own manifest
compilation runs in another, and the two can't nest. Xcode's Run Script phases have one
by default in projects created since Xcode 15, and it only allows reading declared input files. Each of these
was found by running the real thing, not by reading documentation, and each now has a
test or a clear error message.

**Output is an interface.** Deterministic sorting so results diff cleanly in git, stable
fingerprints so baselines survive edits, SARIF for code scanning, JUnit for every other
CI, and Xcode's `path:line: error:` format. The rules are the easy part. Getting the
results in front of the right person, at the right line, is most of the work.

## Try it

```sh
git clone https://github.com/pratikHan/module-dependency-graph-enforcement
cd module-dependency-graph-enforcement
swift build -c release
cd Examples/RottingShop && ../../.build/release/strata check
```

Then run `strata init` in your own repository, and see what your diagram really looks
like.
