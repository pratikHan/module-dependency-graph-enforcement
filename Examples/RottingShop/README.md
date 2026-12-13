# RottingShop

A small shopping app whose architecture has quietly rotted. It **builds without errors**,
and every problem in it is one that real modular iOS codebases accumulate. Use it to see
what Strata finds, and to try the commands before running them on your own code.

```
RottingShop/
├── Package.swift                 App (the shell)
├── strata.yml                    the architecture it was designed with
└── Packages/
    ├── Core/Package.swift        Utilities, DesignSystem, Domain, Networking,
    │                             Persistence, CartInterface, ProfileInterface
    └── Features/Package.swift    Home, Search, Cart, Checkout, ProfileFeature
```

The intended architecture, from `strata.yml`:

```
app         App
features    *Feature          features talk to each other only through interfaces
interfaces  *Interface
data        Networking, Persistence
domain      Domain            plain Swift: no UI frameworks
shared      DesignSystem, Utilities
```

Each layer may only depend on the layers below it.

## 1. Find the rot

From this directory, with `strata` installed (or `swift run --package-path ../.. strata`):

```
$ strata check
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

! no_unused_dependencies · warning · 1

  ProfileFeature → Networking
    'ProfileFeature' declares a dependency on 'Networking' but never imports it.
    Packages/Features/Package.swift

! small-shared-modules · warning · 1

  Utilities
    'Utilities' has a fan-in of 10, above the limit of 8 (max_fan_in).
    Packages/Core/Package.swift

1 violation is exempted by exceptions in strata.yml.

✗ 4 errors, 2 warnings in 13 modules (47 dependencies).
```

(This output is checked by Strata's test suite, so it stays accurate.)

| Finding | What happened | Why it matters |
|---------|---------------|----------------|
| `SearchFeature → ProfileFeature` | Search shows a seller's profile by importing the Profile *feature* instead of using `ProfileRoute` from `ProfileInterface`. | Search can no longer build, test or preview without Profile and everything Profile needs. Two features are now one. |
| `Domain → Persistence` | `Cart.add` saves itself to the key-value store. | The domain layer depends on storage, so every module that uses `Domain` (that is, all of them) also depends on `Persistence`. Try `strata explain HomeFeature Persistence`. |
| `CheckoutFeature → Networking` | Checkout calls the API without declaring `Networking` in `Package.swift`. | It builds only because Search and Profile declare `Networking`, so it's built first. Remove those and Checkout breaks for no visible reason. SwiftPM prints a warning for this, buried in the build log. Xcode projects usually don't. |
| `Domain → SwiftUI` | `Product` stores a `Color`. | The domain can't be reused in a widget, a server or a command-line tool, and its tests need a UI framework. |
| `ProfileFeature → Networking` (unused) | Left over from a refactor. | Profile rebuilds whenever `Networking` changes, for nothing. |
| `Utilities` fan-in 10 | Everything imports it. | Changing it rebuilds 12 of 13 modules (`strata metrics --sort impact`). |
| `CartFeature → CheckoutFeature` (exempt) | A known violation, documented in `strata.yml` with a ticket. | Exceptions are explicit and need a reason, so they're visible in review instead of forgotten. |

## 2. Look at it

```sh
strata graph                                  # → strata-graph.html, open it in a browser
strata explain HomeFeature Persistence        # why does Home depend on the data layer?
strata metrics --sort impact                  # what does changing each module rebuild?
strata graph --format mermaid                 # paste into a PR description
```

![RottingShop's graph: violations in red, the undeclared import dashed, the unused dependency dotted](../../docs/images/rotting-shop-graph.png)

Red edges break a rule. Dashed edges are imported but not declared, dotted ones declared
but never imported. The header notes one more violation on a module the graph doesn't
draw: `Domain → SwiftUI`, because system frameworks are hidden unless you pass `--system`.

## 3. Adopt Strata without fixing everything first

A real codebase can't stop to fix all of this before turning a check on. Record what's
there, and fail only on new problems:

```
$ strata baseline
Recorded 6 violations in strata-baseline.json. `strata check` now fails only on new ones.

$ strata check
1 violation is exempted by exceptions in strata.yml.

6 violations already recorded in strata-baseline.json are hidden.

✓ No new violations in 13 modules (47 dependencies).
```

Now add some new rot. In `Packages/Features/Sources/HomeFeature/HomeScreen.swift`, change
`import CartInterface` to `import CartFeature`:

```
$ strata check
✗ features-isolated · error · 1
  …
  HomeFeature → CartFeature
    'features' must not depend on 'features'.
    Packages/Features/Sources/HomeFeature/HomeScreen.swift:1

✗ no_implicit_dependencies · error · 1
  …
✗ 2 new errors, 1 new warning in 13 modules (48 dependencies).
```

The old violations stay hidden; the new one fails the build. As you fix old ones, run
`strata baseline` again: the file only ever shrinks.

## 4. Fix it

Each fix is small once it's visible:

1. **SearchFeature:** depend on `ProfileInterface` and navigate with `ProfileRoute`; the app
   shell maps the route to `ProfileScreen`.
2. **Domain:** move saving out of `Cart` into a `CartRepository` in the data layer.
3. **CheckoutFeature:** declare `Networking` in `Packages/Features/Package.swift`.
4. **Domain:** store a color *name* in `Product`, and turn it into a `Color` in
   `DesignSystem`.
5. **ProfileFeature:** delete the unused `Networking` dependency.

Fix them one at a time and watch `strata check` count down.
