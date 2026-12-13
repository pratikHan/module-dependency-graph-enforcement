# Step 2 — The SPM extractor

**Goal:** point Strata at a directory and get back a `ModuleGraph` of every Swift package
inside it: modules, the dependencies their manifests declare, and where each module's
source files live. All of it without building anything, fetching anything, or writing
into the project.

| File | What it does |
|------|--------------|
| `StrataSPM/PackageDiscovery.swift` | Finds every `Package.swift` under the root |
| `StrataSPM/ManifestLoader.swift` | Runs `swift package dump-package` safely, in a child process |
| `StrataSPM/PackageManifest.swift` | Decodes the JSON that `dump-package` prints |
| `StrataSPM/SPMGraphBuilder.swift` | Turns manifests into modules and edges |
| `StrataSPM/SPMExtractor.swift` | Ties it together, loading manifests in parallel |
| `StrataCore/Extraction/*` | `ExtractionResult`, `SourceLayout`, `Diagnostic`, shared by all extractors |

---

## 1. The pipeline

```mermaid
flowchart LR
    R[/repo root/] --> D["PackageDiscovery<br/>find Package.swift files"]
    D --> L["ManifestLoader × N<br/>swift package dump-package<br/>(in parallel)"]
    L --> J["PackageManifest<br/>decode JSON"]
    J --> B["SPMGraphBuilder<br/>modules + declared edges"]
    B --> X[("ExtractionResult<br/>graph · sources · diagnostics")]
    L -. "manifest fails to load" .-> X
```

```swift
let result = try await SPMExtractor().extract(root: repoURL)
result.graph        // ModuleGraph: modules + declared dependencies
result.sources      // [SourceLayout]: where to look for imports (used by step 3)
result.diagnostics  // problems found along the way
```

---

## 2. Choosing how to read a manifest

`Package.swift` is a Swift program, not a data file. To know what it declares you must
run it, and only SwiftPM can do that. SwiftPM offers two commands that print the result as
JSON. I tried both on a probe package before deciding:

| | `swift package describe --type json` | `swift package dump-package` |
|---|---|---|
| Runs the manifest | ✅ | ✅ |
| Says which package a product comes from | ❌ only `"product_dependencies": ["LibProduct"]` | ✅ `{"product": ["LibProduct", "Lib", …]}` |
| Checks the source layout | ✅ fails on any layout problem, even ones irrelevant to us | ❌ just reports what's declared |
| Gives resolved target paths | ✅ | ❌ only explicit `path:` arguments, so we infer the defaults (§7) |
| Creates `.build/` in the project | yes | **yes, unless `--scratch-path` is given** |

The deciding row is the second one. With `describe`, `.product(name: "Domain", package: "Core")`
loses the `"Core"` part, so we couldn't tell whether `Domain` is our own module or a remote
library.

### A lesson in checking your assumptions

My first probe concluded "`dump-package` writes nothing to the project". That was wrong.
I had checked with `ls`, which hides directories starting with `.`, so I missed the
`.build/` directory SwiftPM creates for its bookkeeping. Writing the fixture for this step
exposed it (`ls -a` showed it). The fix:

```sh
swift package --package-path <pkg> --scratch-path /tmp/strata-<uuid> dump-package
```

Each load gets its **own** throwaway scratch directory, deleted afterwards. A shared one
wouldn't work, because SwiftPM locks its scratch directory, and parallel loads would
queue up behind each other.

The test `extractionDoesNotWriteIntoTheProject` snapshots every file path in a fixture,
runs the extractor, and checks that nothing changed, so this can't silently come back
(NFR-4: read-only).

---

## 3. Finding packages

A repository can be one package, several packages side by side, or an Xcode app with local
packages in a `Packages/` folder. So the extractor walks the whole tree:

```
repo/                       ← Package.swift?  yes → package ""
├── Packages/
│   ├── Core/               ← Package.swift → package "Packages/Core"
│   └── Features/           ← Package.swift → package "Packages/Features"
├── .build/checkouts/…      ✗ hidden directory: build output and fetched dependencies
├── Pods/  Carthage/        ✗ third-party code
├── DerivedData/            ✗ Xcode build output
└── Examples/Demo/          ✗ only if listed in excludedPaths
```

Packages nested inside other packages are found too: they're separate packages.

Paths are compared after **canonicalizing** them (`standardizedFileURL.resolvingSymlinksInPath()`).
On macOS `/tmp` is really `/private/tmp`, and a manifest may say `../Core/`. Without
canonical paths, the same package could look like two different ones.

---

## 4. Decoding `dump-package` JSON

SwiftPM encodes Swift enums as an object with **one key, the case name**, holding an
**array of the associated values**:

```swift
.product(name: "LibProduct", package: "Lib")      // in Package.swift
```
```json
{ "product": ["LibProduct", "Lib", null, null] }
```

The four slots are name, package, module aliases and platform condition. `"Helper"` becomes
`{"byName": ["Helper", null]}`, and `.target(name: "Custom", condition: …)` becomes
`{"target": ["Custom", {"platformNames": ["ios"]}]}`.

`Codable` can't synthesize this shape, so `TargetDependency` decodes by hand:

```mermaid
flowchart LR
    O["{ key: [values…] }"] --> K{key}
    K -- byName --> A[".byName(values[0])"]
    K -- target --> B[".target(values[0])"]
    K -- product --> C[".product(name: values[0],<br/>package: values[1] or nil)"]
```

`AnyKey` is a `CodingKey` that accepts any string, so we can ask the container "which key
do you have?" (`container.allKeys.first`).

Two choices keep this robust across Swift versions:

- **Decode only what we use.** Unknown fields (`settings`, `resources`, `traits`, …) are
  ignored, so new toolchain fields don't break us.
- **Unknown target kinds fall back to `.regular`.** A future `"type": "someNewKind"`
  doesn't fail the whole run.

---

## 5. Running a child process without deadlocking

### 5.1 The pipe trap

A child process writes to two pipes: stdout (our JSON) and stderr (errors). A pipe holds
only ~64 KB. When it's full, the writer **blocks** until someone reads.

```mermaid
sequenceDiagram
    participant S as Strata
    participant C as swift package
    S->>C: start
    Note over S: reads stdout until it closes…
    C->>C: writes 64 KB of warnings to stderr
    Note over C: stderr full → blocks, never closes stdout
    Note over S,C: both wait forever 💀
```

The fix: read stderr on a second thread **at the same time** as stdout, so neither pipe
can fill up. `ProcessRunner.runBlocking` does exactly that with a `DispatchGroup`.

### 5.2 Why GCD and not just `async`?

Swift concurrency runs tasks on a small **cooperative pool**, about one thread per CPU
core. `waitUntilExit()` blocks its thread. If every pool thread were blocked waiting for
`swift` processes, no other task in the program could run. So the blocking work goes to a
GCD queue, and `withCheckedThrowingContinuation` turns "GCD finished" into a value an
`async` function can `await`.

---

## 6. Loading manifests in parallel

Each `dump-package` takes 0.3–0.5 s, mostly compiling `Package.swift`. 30 packages one
after another would take ~12 s. In parallel it takes about as long as the slowest few.
But starting 300 compilers at once would thrash the machine, so the extractor uses a
**sliding window** of at most `maxConcurrentLoads` (default: number of CPU cores):

```mermaid
flowchart LR
    S["start the first N loads"] --> W["wait for any one to finish"]
    W --> R["store result at its index"]
    R --> M{"more packages?"}
    M -- yes --> N["start the next one"] --> W
    M -- no --> E{"all finished?"}
    E -- no --> W
    E -- yes --> D[done]
```

Loads finish in random order, but each result is stored **at its package's index**, so
the output never depends on timing. `resultIsTheSameWhateverOrderManifestsFinishLoading`
runs the same 20 packages with 1 and with 8 parallel loads and compares the results.

---

## 7. Where are a target's sources?

`dump-package` only reports `path:` when the manifest spells it out. Otherwise we apply
SwiftPM's default rule: `<predefined directory>/<target name>`, trying these in order:

| Target kind | Predefined directories tried |
|-------------|------------------------------|
| regular, executable, macro | `Sources`, `Source`, `src`, `srcs` |
| test | `Tests`, `Sources`, `Source`, `src`, `srcs` |
| plugin | `Plugins` |

Each module gets a `SourceLayout`: its directory plus the manifest's `exclude:` and
`sources:` lists. The exclusions matter. In the probe package, target `Custom` lives in
`Sources/Custom` and target `Helper` in `Sources/Custom/dir`. Without honoring
`exclude: ["dir"]`, step 3 would attribute `Helper`'s imports to `Custom` as well.

Binary, system-library and plugin targets get no `SourceLayout`: they have no Swift
sources whose imports matter.

---

## 8. Turning dependencies into edges

The tricky part: in `Package.swift` you depend on **products**, but in Swift code you
`import` **modules**. The graph must use modules, otherwise declared edges and imports
(step 3) would never line up.

```mermaid
flowchart TD
    D[target dependency] --> K{kind?}
    K -- ".target(name:)" --> T[edge to that module]
    K -- "byName" --> BN{"a target in<br/>this package?"}
    BN -- yes --> T
    BN -- no --> LP{"a product of a<br/>local package we loaded?"}
    K -- ".product(name:package:)" --> PK{"package is local<br/>and was loaded?"}
    PK -- yes --> PT["edges to every module<br/>in the product"]
    LP -- yes --> PT
    PK -- no --> EX["edge to an external module<br/>named after the product<br/>origin: externalPackage"]
    LP -- no --> EX
```

### Matching a product's `package:` to a dependency

`.product(name: "Domain", package: "Core")` refers to the dependency whose **identity**
is `core`. The identity is the lowercased last path component: `../Core` → `core`,
`https://github.com/apple/swift-collections` → `swift-collections`. Older manifests use the
dependency's *declared name* instead, so that's accepted too.

### The multi-package fixture, extracted

```mermaid
flowchart TD
    subgraph AppPkg[package App]
        App --> AppSupport
    end
    subgraph FeaturesPkg[package Features]
        SearchFeature
        ProfileFeature
    end
    subgraph CorePkg[package Core]
        Networking --> Domain
        NetworkingTests --> Networking
    end
    App --> SearchFeature & ProfileFeature & Networking
    App --> Alamofire[(Alamofire<br/>external)]
    SearchFeature --> Domain
    ProfileFeature -- "CoreKit product" --> Domain
    ProfileFeature -- "CoreKit product" --> Networking
```

`ProfileFeature` depends on the `CoreKit` product, which contains two modules, so it gets
two edges. `Alamofire` is remote: we know only its product name, so it becomes one
external node tagged `package:alamofire`.

### Kinds and origins

| SPM target type | `Module.kind` | `Module.origin` |
|-----------------|---------------|-----------------|
| `regular` | library | firstParty |
| `executable` | executable | firstParty |
| `test` | test | firstParty |
| `macro` | macro | firstParty |
| `plugin` | plugin | firstParty |
| `binary` | library | externalPackage (prebuilt, code not in repo) |
| `system` | library | system (wraps a C library) |
| remote product | library | externalPackage |

Every first-party module is tagged `package:<package name>`, so `strata.yml` (step 4) can
group modules by package.

---

## 9. When things go wrong: diagnostics, not crashes

A CI tool that stops at the first problem is frustrating. You fix one thing, rerun, and
hit the next. So the extractor **keeps going** and collects `Diagnostic`s:

| Situation | Diagnostic | What happens |
|-----------|-----------|--------------|
| A `Package.swift` doesn't compile | error, with SwiftPM's message | other packages still load |
| Two packages define the same module name | warning | the first package (by path) wins |
| No `Package.swift` anywhere | warning | empty graph |
| Root directory doesn't exist | — | throws: nothing sensible to return |

SwiftPM's error output includes the full compiler command line (hundreds of characters
of flags). The loader drops that line and keeps the actual error and source excerpt.

Why does the first package win for duplicates? Module names must be unique *within one
build*, but two unrelated packages in a monorepo (say two sample apps) can both have a
`Networking` target. Merging them into one node would mix their edges into nonsense.
Keeping the first, sorted by path, is deterministic, and the warning tells the user to
exclude one of them.

---

## 10. Known limitations (for now)

- **Remote packages are opaque.** A remote product is assumed to be one module with the
  product's name. True for most libraries (`Alamofire`), not all. Seeing inside would
  require resolving, i.e. fetching. We may read `Package.resolved` + `.build/checkouts`
  if present later.
- **Multi-module products** produce an edge to every module. *(Handled in step 5: edges
  remember their product, and the product counts as used when any of its modules is imported.)* If you only `import` one of
  them, the others will look "unused" to `no_unused_dependencies`. The rule engine (step 5)
  will need to treat a product as used when any of its modules is imported.
- **Platform conditions** (`condition: .when(platforms: [.iOS])`) are ignored: the edge
  counts on every platform.
- **Caching** (FR-6) isn't implemented yet. Every run evaluates every manifest.

---

## 11. How it's tested

`Tests/StrataSPMTests` (19 tests):

- **ManifestDecodingTests:** real `dump-package` JSON, including every enum shape,
  `null` package names, unknown target kinds and missing fields.
- **SPMGraphBuilderTests:** hand-written manifests, no processes: local targets,
  multi-module products, remote products, local packages outside the root, kinds/origins,
  source layouts, duplicate names.
- **SPMExtractorTests:** a fake `ManifestLoading` and temporary directory trees:
  discovery and skipping, broken manifests, empty and missing roots, determinism under
  parallel loading.
- **FixtureExtractionTests:** the real `swift` toolchain on the fixtures, checking
  exact edge lists, and that nothing is written into the project.

The `ManifestLoading` protocol is what makes the fast tests possible: the extractor
doesn't care whether manifests come from a process or from memory.

---

## 12. Try it yourself

1. A target declares `dependencies: ["Utilities"]`, and `Utilities` is not a target in its
   package. Which branch of the §8 flowchart handles it?
2. Why does the `spm-import-cycle` fixture have no cycles after this step?
3. If two loads finish in the order (P3, P1, P2), why is the result still identical to a
   serial run?
4. What would go wrong if two parallel loads shared one `--scratch-path`?

<details>
<summary>Answers</summary>

1. `byName` → not a local target → look for a product named `Utilities` in the loaded
   local dependencies → if none, an external module `Utilities`.
2. Its cycles exist only through `import` statements that aren't declared. This step reads
   manifests only. Step 3 adds the imports, and the cycles appear.
3. Each result is written to `outcomes[index]` for its package's position in the sorted
   directory list. Arrival order is never used.
4. SwiftPM locks the scratch directory. The second load would wait for the first to
   finish, so the loads would run one at a time, and one might print a "waiting for
   lock" message.

</details>
