# Step 8 — Reading Xcode projects

**Goal:** most iOS apps aren't pure Swift packages. They're Xcode projects, often with local
packages beside them, sometimes split into many projects in a workspace (as Tuist generates).
This step reads all of it into the same `ModuleGraph`, so every rule from steps 4–7 works on
Xcode targets unchanged (FR-2, decisions D2 and D5).

| File | What it does |
|------|--------------|
| `StrataXcode/XcodeExtractor.swift` | Public API, project discovery |
| `StrataXcode/XcodeProjectReader.swift` | Reads projects with XcodeProj (macOS only) |
| `StrataXcode/XcodeNaming.swift` | Module names, kinds, linked files: pure rules, testable anywhere |
| `StrataProject/ProjectExtractor.swift` | **New library:** SPM + Xcode + imports → one graph |
| `StrataCore/Support/DirectoryWalker.swift` | One directory walk with one skip list, shared by both extractors |
| `Tests/Fixtures/generate_xcode_fixtures.py` | Generates the Xcode fixture projects |

---

## 1. Decisions, and what changed them

**D2: parse `.pbxproj` ourselves, or use tuist/XcodeProj?** XcodeProj, chosen by you.
Then, while adding it, I found two things nobody had planned for:

1. **Xcode 27 introduced a new project format.** Next to the old `project.pbxproj` (an
   "OpenStep" property list), an `.xcodeproj` can now contain `project.xcproj`: JSON5,
   documented by Apple in the new open-source package
   [apple/xcode-project-format](https://github.com/apple/xcode-project-format):

   ```json5
   {
     "kind": "group",
     "path": "ShopApp",
     "children": [
       { "path": "ShopApp.swift", "target-membership": [ "ShopApp/compile-sources" ] },
     ],
   }
   ```

   XcodeProj 9.17 reads both formats into the **same object model**, using Apple's library
   for the new one. Strata's code doesn't know or care which format it got.

2. **XcodeProj 9.17 requires macOS 14**, and SwiftPM refuses to build a package for an
   older OS than its dependencies need. The choice was:
   - pin XcodeProj 9.16 and keep macOS 13, but be unable to read Xcode 27 projects; or
   - require macOS 14 (released 2023).

   Not reading current projects would make the tool useless for new apps, so **NFR-1
   changed to macOS 14+**. A decision written down in step 0 was revisited when the facts
   changed, and the requirements now record why.

The new format also needs Swift tools 6.1, so the Linux CI job moved from `swift:6.0` to
`swift:6.2`.

**Linux:** Xcode projects only exist on Macs, so `Package.swift` builds XcodeProj
**only on macOS**:

```swift
.product(name: "XcodeProj", package: "XcodeProj", condition: .when(platforms: [.macOS]))
```

The reader is wrapped in `#if canImport(XcodeProj)`, and on Linux the extractor returns an
empty result. The pure naming rules stay outside the `#if`, so their tests run everywhere.

**D5: Tuist.** Tuist generates ordinary Xcode projects, one per module, in a workspace,
wired together with *cross-project references*. Reading generated projects correctly means
reading those references, which §4 covers.

---

## 2. From Xcode concepts to the graph

| Xcode | Strata |
|-------|--------|
| native target | module |
| `PRODUCT_MODULE_NAME`, else `PRODUCT_NAME`, else the target name | module name (as a C99 identifier: `Search-Feature` → `Search_Feature`) |
| product type: framework, static/dynamic library, bundle | `kind: library` |
| product type: app, app extension, watch app, tool, XPC service | `kind: executable` |
| product type: unit / UI test bundle | `kind: test` |
| target dependency (same or other project) | declared edge |
| linked framework built by a target | declared edge to that target's module |
| linked SDK framework (`UIKit.framework`) | declared edge to a `system` module |
| linked prebuilt `.framework`/`.xcframework` | declared edge to an `externalPackage` module, tagged `binary` |
| remote Swift package product | declared edge to an `externalPackage` module, tagged `package:<repo>` |
| local Swift package product | resolved later (§5) |
| the project file | the module's manifest (where reports point when there's no import line) |

Not modules: `.tbd`/`.dylib`/`.a` libraries (no Swift module), and CocoaPods' umbrella
`Pods_App.framework`. CocoaPods is a non-goal; skipping its umbrella avoids nonsense
"unused" warnings in CocoaPods projects.

### Module names come from build settings

Code says `import X`, where X is the **module** name, not the target name. Usually they
match, but not always:

```
target "Search Feature"                          → import Search_Feature
target "Search", PRODUCT_NAME = SearchKit        → import SearchKit
target "Search", PRODUCT_MODULE_NAME = Search    → import Search
PRODUCT_NAME = $(TARGET_NAME:c99extidentifier)   → can't evaluate → target name
```

Settings are read from the target's Debug configuration, on top of the project's, so a
project-wide `PRODUCT_NAME` still counts. If the names were wrong, every import of that
module would look like an undeclared dependency on an unknown module.

---

## 3. Where are a target's sources?

The import scanner (step 3) needs files. Xcode has two ways to say which files a target
compiles:

```mermaid
flowchart TD
    T[target] --> A{"how are files assigned?"}
    A -- "classic: listed one by one" --> B["Sources build phase<br/>→ each file's path, resolved<br/>through its group hierarchy"]
    A -- "Xcode 16+: synchronized folder" --> C["the whole directory<br/>minus membership exceptions<br/>for this target"]
    C --> D["…and folders of OTHER targets whose<br/>exception sets ADD files to this one"]
    B & C & D --> L[SourceLayout list]
```

- **Classic projects** list every file. A file's path is relative to its *group*, which is
  relative to *its* parent group, and so on. XcodeProj's `fullPath(sourceRoot:)` walks
  that chain.
- **Synchronized folders** (Xcode 16's default for new projects) include a directory as a
  whole: add a file on disk and it's in the target. Exceptions work both ways. In a folder
  the target uses, an exception set *removes* files from it. In a folder the target
  doesn't use, an exception set naming the target *adds* those files to it. Strata handles
  both.

In the `xcode-app` fixture, `ProfileFeature/Legacy.swift` says `import LegacyKit`, but a
membership exception excludes it from the `ProfileFeature` target. If Strata scanned it,
`LegacyKit` would show up as an import. It doesn't, and a test checks the exact source layouts.

A module can now have **several** `SourceLayout`s (a target using two folders). The
scanner never assumed otherwise, so nothing had to change there.

---

## 4. Two passes, for references across projects

A Tuist-style workspace:

```mermaid
flowchart LR
    subgraph App.xcodeproj
        App
    end
    subgraph Features.xcodeproj
        FeedFeature
    end
    subgraph Core.xcodeproj
        Core
    end
    App -- "PBXTargetDependency → proxy<br/>containerPortal: ../Features/Features.xcodeproj<br/>remoteInfo: FeedFeature" --> FeedFeature
    App -. "links FeedFeature.framework<br/>(PBXReferenceProxy)" .-> FeedFeature
    FeedFeature --> Core
    App -. "import Core<br/>(not declared!)" .-> Core
```

`App`'s dependency doesn't point at a target object in its own project. It points at a
**proxy**: "the target named `FeedFeature` in the project at `../Features/Features.xcodeproj`".
To resolve that, every project must be loaded first. So the reader works in two passes:

1. **Load all projects; name every target's module.** Build an index: target object →
   module; (project path, target name) → module; product file (`FeedFeature.framework`) →
   module.
2. **Resolve dependencies** against the index:
   - a target dependency with a direct target → its module;
   - a proxy → the named target in the project the proxy points to (canonical paths, so
     `../Features/Features.xcodeproj` matches however it's spelled);
   - a linked framework → the target building that product, else SDK, else prebuilt.

The `xcode-multi-project` fixture is exactly this layout, and `App`'s undeclared
`import Core` across projects is found.

Workspaces themselves (`.xcworkspace`) aren't parsed: the projects they list are found by
walking the directory anyway, and the walk doesn't look inside `.xcworkspace` bundles.

---

## 5. Joining Xcode and Swift packages: `StrataProject`

A mixed repository: an Xcode app using a product of a **local** package.

```
MixedApp.xcodeproj  ──uses product "CoreKit"──▶  Packages/Core/Package.swift
                                                  CoreKit = [Domain, Networking]
```

The Xcode project only says "product `CoreKit`". Which **modules** that means is in
`Package.swift`, which only the SPM extractor reads. But my own `strata.yml` (step 7) says
extractors must not depend on each other. So:

```mermaid
flowchart TD
    SPM["SPMExtractor<br/>graph + products:<br/>CoreKit → Domain, Networking"] --> P
    X["XcodeExtractor<br/>graph + productDependencies:<br/>MixedApp needs CoreKit (from Packages/Core)"] --> P
    P["ProjectExtractor.merge<br/>MixedApp → Domain, Networking<br/>(tagged with product Core/CoreKit)"] --> I["ImportScanner"] --> G[(one graph)]
```

A new library, **`StrataProject`**, sits above the extractors and does the joining. Each
extractor reports what it can't finish: the SPM extractor lists every local product's
modules (`ExtractionResult.products`), and the Xcode extractor lists the product
dependencies it couldn't resolve (`ExtractionResult.productDependencies`).

Resolution prefers the packages the Xcode project references (`XCLocalSwiftPackageReference`).
XcodeProj doesn't expose *which* local package a product comes from, so a product with no
remote package is matched by name, against those packages first, then any local package.
A product from a local package outside the root becomes an external module, like a remote
one.

Because the edges carry the product (`Core/CoreKit`), step 5's rule applies: the app imports
`Domain` and `Networking`, but importing either one would count as using `CoreKit`.

**Duplicates.** Projects generated from packages build the same module twice. The package's
definition wins, with a warning, so edges from two definitions don't get mixed.

**"Nothing found".** The SPM extractor used to warn "No Package.swift found", which is wrong
for a pure Xcode repository. Now it can stay quiet (`warnsWhenEmpty: false`), and the
project extractor warns only if *neither* kind of project exists.

---

## 6. A rule change the fixtures forced

Running Strata on the Xcode fixture gave two warnings that are wrong for real Xcode apps:

```
ShopApp → ShopWidget   declares a dependency but never imports it
ShopApp → UIKit        declares a dependency but never imports it
```

- An app depends on its **app extension** to build and embed it; nobody imports an
  extension. → `no_unused_dependencies` now skips dependencies on **executables**.
- Linking **UIKit** explicitly is common and harmless; Swift links imported frameworks
  itself. → it skips **system** frameworks too.

A test target depending on its host app is still fine: tests `@testable import` the app.

And Strata immediately told me something about itself. The exception
`StrataCLITests → StrataCLI` in Strata's own `strata.yml` (step 7) was reported as "no
longer matches anything", because `StrataCLI` is an executable. The stale-exception check
from step 5 kept the config honest, and Strata's self-check now passes with **no
exceptions at all**.

---

## 7. Fixtures Xcode itself accepts

Hand-written project files can drift from what Xcode really produces, and a parser tested
only against imitations proves little. So every Xcode fixture is checked by real tools:

| Check | Tool | Result |
|-------|------|--------|
| the project parses | `xcodebuild -list` (Xcode 27.2) | ✅ all five projects |
| it really builds | `xcodebuild build` for the iOS Simulator | ✅ `xcode-app`, `xcode-app-xcproj`, `mixed-xcode-spm`, `xcode-multi-project` (via its workspace) |
| the new format is canonical | `xcprojformatter` (ships with Xcode 27) | ✅ no changes |
| packages resolve | Xcode resolved Alamofire and the local `Core` package | ✅ |

The builds succeed **despite** the planted undeclared imports. That's the whole problem
Strata solves: Xcode happens to build `Networking` before `ProfileFeature`, so the import
compiles today, until someone removes the dependency it was riding on.

The `.pbxproj` files come from `generate_xcode_fixtures.py`. Object IDs are hashes of names,
so the output is deterministic, and regenerating changes nothing unless the script does. The
`.xcproj` copy was converted from `xcode-app` with XcodeProj, and the test
`theXcode27FormatReadsTheSameAsTheLegacyOne` checks both formats produce the **identical**
graph and source layouts.

---

## 8. How it's tested

- **XcodeNamingTests (5, any platform):** module names from build settings, C99
  identifiers, 14 product types → kinds, linked file names, package identities.
- **XcodeFixtureTests (7, macOS):** exact graphs of `xcode-app`; exact source layouts
  including the synchronized folder exception; the Xcode 27 format reads identically;
  local products deferred; cross-project references; discovery skips workspaces, `Pods`,
  `.build` and excluded paths; an unreadable project is an error.
- **ProjectExtractorTests (7):** product resolution (referenced package first, then by
  name, else external), duplicates, the mixed fixture end to end (products + implicit
  import), no false "no packages" warning, one warning for an empty directory.
- **XcodeCheckTests (CLI, macOS):** both formats through `strata check`, layers and
  dependency rules on Xcode targets, `strata init` grouping Xcode targets (the app
  extension joins `app` as an executable).

---

## 9. Try it yourself

1. A target named `Payments-Core` has no `PRODUCT_NAME` setting. What do you `import`?
2. Why does the Xcode reader need two passes over all projects instead of one per project?
3. An app's `Info.plist` embeds a widget extension and the app depends on the widget target.
   Why isn't that flagged as an unused dependency any more?
4. Strata's own `strata.yml` forbids extractors from depending on each other. How does a
   mixed repository's app still get edges to a local package's modules?

<details>
<summary>Answers</summary>

1. `Payments_Core`: `PRODUCT_NAME` defaults to `$(TARGET_NAME)`, and Xcode turns the module
   name into a C99 identifier, so `-` becomes `_`.
2. A target can depend on, or link the product of, a target in *another* project. Its
   module name is only known once that project has been loaded and indexed.
3. The widget is an executable (app extension). Depending on an executable is about
   building and embedding it, not importing it, so `no_unused_dependencies` skips it.
4. Neither extractor resolves it alone. The SPM extractor reports products and their
   modules, the Xcode extractor reports unresolved product dependencies, and
   `StrataProject`, one layer up, joins them.

</details>
