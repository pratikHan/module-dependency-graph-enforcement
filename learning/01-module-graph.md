# Step 1 — The module graph and its algorithms

**Goal:** one data structure that holds "who depends on whom", plus the algorithms every
later step needs: find cycles, explain paths, and measure how healthy each module is.
Everything lives in `StrataCore`, which has no dependencies.

| File | What it does |
|------|--------------|
| `Graph/Module.swift` | A node: one module and what we know about it |
| `Graph/Dependency.swift` | An edge, with evidence: declared? imported where? |
| `Graph/ModuleGraph.swift` | The graph: add facts, merge them, read them back sorted |
| `Algorithms/IndexedGraph.swift` | Fast integer-indexed snapshot the algorithms run on |
| `Algorithms/StronglyConnectedComponents.swift` | Tarjan's algorithm → cycles |
| `Algorithms/Condensation.swift` | Collapse cycles → depth and longest chain |
| `Algorithms/Reachability.swift` | Transitive dependencies and dependents |
| `Algorithms/Paths.swift` | All paths A → B (for `strata explain`), shortest path |
| `Algorithms/Metrics.swift` | Fan-in, fan-out, instability, depth, rebuild impact |

---

## 1. The running example

Most examples below use this small app (it's `layeredGraph` in the tests):

```mermaid
flowchart TD
    App --> SearchFeature
    App --> ProfileFeature
    SearchFeature --> SearchInterface
    SearchFeature --> DesignSystem
    ProfileFeature --> DesignSystem
    SearchInterface --> Domain
```

An arrow `A → B` means "A depends on B": A imports B, and B must be built before A.

---

## 2. The data model

### 2.1 Module (node)

```swift
public struct Module {
    var name: String        // identity: Swift module names are unique in a build
    var kind: Kind          // library, executable, test, macro, plugin, unknown
    var origin: Origin      // firstParty, externalPackage, system, unknown
    var path: String?       // where its sources live
    var tags: Set<String>   // free-form labels, used later for grouping in strata.yml
}
```

`origin` answers FR-5: rules care about *your* modules, but they may still need to say
"no `UIKit` in `Domain`", so system and external modules are nodes too. Reporters will
hide them by default.

### 2.2 Dependency (edge) holds evidence

A dependency can be known from two independent sources:

- the **manifest** says so (`isDeclared`);
- a **source file** says `import X` (`importLocations`, a sorted list of `file:line`).

Instead of keeping two separate edge lists, one edge holds both. That makes the two most
important checks one-liners:

| Declared? | Imported? | Meaning | Property |
|:--:|:--:|---|---|
| ✅ | ✅ | Normal, healthy dependency | — |
| ❌ | ✅ | **Implicit**: builds only by luck | `isImplicit` |
| ✅ | ❌ | **Unused**: costs build time for nothing | `isUnused` |

### 2.3 Merging facts

Extractors run independently: the SPM extractor adds declared edges, and the import
scanner adds imports. They may run in any order, and may mention a module before anyone
has described it. `ModuleGraph.add(_:)` merges everything:

```mermaid
flowchart TD
    A["add(Dependency from: F, to: N)"] --> B{"from == to?"}
    B -- yes --> X[ignore: a module can't depend on itself]
    B -- no --> C["ensure F and N exist<br/>(unknown placeholder if new)"]
    C --> D{"edge F→N already exists?"}
    D -- no --> E[store it]
    D -- yes --> F["merge:<br/>isDeclared = old OR new<br/>imports = union, sorted, deduplicated"]
    E & F --> G["record F in incoming[N]<br/>(for fast 'who depends on N?')"]
```

Modules merge the same way. If the import scanner first adds `UIKit` as a placeholder
(`origin: .unknown`) and later the system-framework list says `origin: .system`, the known
value wins. A later, less-informed fact never erases a known one.

### 2.4 Deterministic output

Every accessor (`modules`, `dependencies`, `dependents(of:)`, …) returns results **sorted
by name**. Swift dictionaries have no stable order, and running the same command twice must
produce byte-identical output (NFR-5); otherwise baselines and snapshot tests would change
randomly.

### 2.5 Subgraphs

```swift
graph.subgraph(modules: \.isFirstParty)       // drop UIKit, Alamofire, …
graph.subgraph(dependencies: \.isDeclared)    // only what manifests say
```

Every algorithm below works on any graph, so you choose *which* graph to analyze by
filtering first, instead of each algorithm needing its own options.

---

## 3. IndexedGraph: the fast internal form

Algorithms don't run on `ModuleGraph` directly. They first make an `IndexedGraph`:

```
names:        ["App", "DesignSystem", "Domain", "ProfileFeature", "SearchFeature", "SearchInterface"]
index:          0         1              2          3                 4                 5
successors:   [[3,4],   [],            [],        [1],              [1,5],            [2]]
predecessors: [[],      [3,4],         [5],       [0],              [0],              [4]]
```

- **Integers instead of strings.** Arrays indexed by `Int` are much faster than
  dictionaries keyed by `String`, and an array of `Bool` makes a cheap "visited" set.
- **Numbered in name order, lists sorted.** Every traversal visits nodes in the same
  order, so ties are always broken alphabetically, and results are deterministic for free.
- **Both directions.** `successors` answers "what do I depend on?"; `predecessors`
  answers "who depends on me?". Many algorithms simply run on the reversed direction.

---

## 4. Finding cycles: Tarjan's strongly connected components

### 4.1 What's a strongly connected component (SCC)?

A group of modules where **every module can reach every other** by following arrows.

- A module that's not in any cycle is a group of one.
- Every cycle lies entirely inside one SCC.
- Overlapping cycles (A→B→C→A and A→D→A) merge into one SCC {A, B, C, D}.

So "find all cycles" becomes "find all SCCs with more than one module". (Listing every
individual cycle can be exponential, so we report one SCC per problem, with one concrete
example cycle; see §4.5.)

### 4.2 The idea in one paragraph

Do a depth-first search (DFS). Number each module in the order you first reach it
(`index`). Also track `lowLink`: the smallest index this module can get back to through
modules *still on the stack*. When you finish a module and its `lowLink` equals its own
`index`, nothing below it can get back above it. It's the "entry point" of a closed group,
so pop everything above it off the stack: that's one SCC.

### 4.3 Worked example

Graph: `A → B`, `B → C`, `C → A`, `C → D`.

```mermaid
flowchart LR
    A --> B --> C --> A
    C --> D
```

| Step | Action | index | lowLink | stack |
|-----:|--------|-------|---------|-------|
| 1 | visit A | A=0 | A=0 | A |
| 2 | A→B: visit B | B=1 | B=1 | A B |
| 3 | B→C: visit C | C=2 | C=2 | A B C |
| 4 | C→A: A is on the stack → `low[C] = min(2, 0)` | | C=**0** | A B C |
| 5 | C→D: visit D | D=3 | D=3 | A B C D |
| 6 | D finished: `low == index` (3 = 3) → pop **{D}** | | | A B C |
| 7 | back in C: `low[C] = min(0, low[D]=3)` = 0. C finished: 0 ≠ 2, stays | | | A B C |
| 8 | back in B: `low[B] = min(1, 0)` = 0. B finished: 0 ≠ 1, stays | | B=0 | A B C |
| 9 | back in A: A finished: `low == index` (0 = 0) → pop **{A, B, C}** | | | — |

Result: `{D}`, then `{A, B, C}`.

Notice the **order**: `{D}` came out before `{A, B, C}`, which depends on it. Tarjan
always emits a group *after* every group it depends on (reverse topological order). §5
relies on this.

### 4.4 Why iterative instead of recursive?

The textbook version is recursive. Each recursive call uses stack memory, and a chain of
20,000 modules would overflow the thread's stack and crash. The code keeps its own
`callStack` array of `(node, nextSuccessor)` frames instead:

```mermaid
flowchart TD
    S[take top frame: node, position] --> Q{"more successors?"}
    Q -- yes --> N{"next visited?"}
    N -- "no" --> P["discover(next)<br/>push frame (next, 0)<br/>= 'recursive call'"] --> S
    N -- "yes, and on stack" --> L["low[node] = min(low[node], index[next])"] --> S
    N -- "yes, not on stack<br/>(already in a finished SCC)" --> S
    Q -- no --> R["pop frame = 'return'<br/>low[parent] = min(low[parent], low[node])"]
    R --> C{"low[node] == index[node]?"}
    C -- yes --> E[pop stack down to node → one SCC] --> S
    C -- no --> S
```

`deepGraphDoesNotOverflowTheStack` tests a 20,001-module cycle.

### 4.5 Turning an SCC into a readable cycle

"{Core, Utilities} is a cycle" is accurate, but a person wants to see the loop. For each
SCC, `shortestCycle` runs a **breadth-first search** (BFS) from its alphabetically first
module, only stepping on members of the SCC, until an arrow leads back to the start:

```
Cycle(modules: ["A", "B", "C", "D"], path: ["A", "D", "A"])
```

BFS explores by distance, so the first way back it finds is the shortest, which is the
easiest one to fix.

---

## 5. Condensation: making cycles disappear (temporarily)

"How deep is this module?" means "how long is the longest chain of arrows below it?" With
a cycle, you could walk around forever, so the question has no answer. The fix: **collapse
each SCC into a single node**. The result is the *condensation*, and it never has cycles
(it's a DAG, a directed acyclic graph).

```mermaid
flowchart LR
    subgraph Original
        App1[App] --> A1[A]
        A1 --> B1[B]
        B1 --> A1
        B1 --> Leaf1[Leaf]
    end
    subgraph Condensed
        App2[App] --> AB["{A, B}"] --> Leaf2[Leaf]
    end
    Original ==> Condensed
```

### 5.1 Depth by dynamic programming

```
depth(sink) = 0
depth(c)    = 1 + max(depth(s) for every successor s of c)
```

To compute `depth(c)` we need its successors' depths first. Tarjan's output order (§4.3)
already gives exactly that, so one pass over the components in order is enough. No
recursion, no extra sort.

Modules in the same SCC share its depth (A and B both get depth 1 above).

### 5.2 Longest chain (FR-17)

The longest chain is the **critical path** of a build: even with unlimited CPU cores, these
modules must build one after another. Shortening it speeds up clean builds.

1. Start at the component with the greatest depth (ties → alphabetically first).
2. Repeatedly step to a successor whose depth is exactly one less.

For the running example: `App → SearchFeature → SearchInterface → Domain`
(depths 3 → 2 → 1 → 0).

Each step is a *group* of names (`[["App"], ["A", "B"], ["Leaf"]]`) so a cycle on the
critical path stays visible instead of being hidden.

---

## 6. Reachability

`transitiveDependencies(of: X)`: BFS from X along `successors`.
`transitiveDependents(of: X)`: the same BFS along `predecessors`.

```
transitiveDependencies(of: "SearchFeature") = [DesignSystem, Domain, SearchInterface]
transitiveDependents(of: "DesignSystem")    = [App, ProfileFeature, SearchFeature]
```

The second list is "everything that rebuilds when DesignSystem changes".

---

## 7. Paths: "why does A pull in B?" (FR-18)

### 7.1 The problem: paths explode

Count the paths in a chain of diamonds:

```mermaid
flowchart LR
    N0 --> L0 & R0 --> N1 --> L1 & R1 --> N2 --> more["…"]
```

Each diamond doubles the count: 10 diamonds give 2¹⁰ = 1,024 paths, and 30 give over a
billion. Real module graphs are full of diamonds (everything reaches `Utilities` many
ways). So the search has a **limit** (default 100). `isTruncated` says if more exist, and
`shortestPath` gives the single most useful answer cheaply.

### 7.2 The search, with pruning

```mermaid
flowchart TD
    A["Mark every module that can reach the target<br/>(BFS backwards from the target along predecessors)"] --> B{"source marked?"}
    B -- no --> Z[no paths]
    B -- yes --> C["DFS from source.<br/>Step onto a successor only if it is<br/>marked AND not already on the path"]
    C --> D{"successor == target?"}
    D -- yes --> E{"limit reached?"}
    E -- no --> F[record path] --> C
    E -- yes --> T["isTruncated = true, stop"]
    D -- no --> G["push, recurse, pop (backtrack)"] --> C
```

**Why the backwards marking matters:** without it, DFS would explore every dead-end
branch, for example all 200 modules below `DesignSystem` when asked for paths to
`Domain`. With it, every step the search takes is guaranteed to lead to the target
eventually, so the work is proportional to the paths found, not to the size of the graph.

**"Not already on the path"** keeps paths *simple* (no module twice). Without it, a cycle
like `A ⇄ B` would produce `A→B→A→B→…` forever.

`isTruncated` is exact: it's only set when a path *beyond* the limit is actually found, so
asking for 1,024 paths in a graph with exactly 1,024 reports `false`.

Results are sorted shortest first, then alphabetically.

---

## 8. Metrics (FR-16)

### 8.1 Definitions

| Metric | Definition | Question it answers |
|--------|-----------|---------------------|
| **fan-in (Ca)** | arrows pointing **in** | How many modules rely on me directly? |
| **fan-out (Ce)** | arrows pointing **out** | How many modules do I rely on directly? |
| **instability (I)** | Ce / (Ca + Ce) | Am I easy to change (1) or risky to change (0)? |
| **depth** | longest chain below (§5.1) | How far am I from the bottom? |
| **transitive deps** | size of `transitiveDependencies` | How much do I drag in? |
| **rebuild impact** | size of `transitiveDependents` | "Changing me rebuilds N modules." |

Ca and Ce are "afferent" and "efferent" coupling, from Robert C. Martin's package design
principles.

### 8.2 Instability, intuitively

- **I = 0 (stable):** many depend on it, it depends on nothing. Changing it is risky
  because everyone feels it. `Domain`, `DesignSystem`.
- **I = 1 (unstable):** nothing depends on it. Changing it is free. `App`, features.
- **Stable Dependencies Principle:** arrows should point from unstable to stable. A
  feature (I≈1) depending on a core module (I≈0) is fine; the reverse means the core
  module can't change without breaking things.

A module with no arrows at all gets `instability == nil`, because 0/0 has no meaningful
value. Reporting it as 0 or 1 would be misleading.

### 8.3 Worked example (checked by `layeredGraphMetrics`)

| Module | fan-in | fan-out | instability | depth | transitive deps | rebuild impact |
|--------|-------:|--------:|------------:|------:|----------------:|---------------:|
| App | 0 | 2 | 2/2 = **1.00** | 3 | 5 | 0 |
| SearchFeature | 1 | 2 | 2/3 = **0.67** | 2 | 3 | 1 |
| ProfileFeature | 1 | 1 | 1/2 = **0.50** | 1 | 1 | 1 |
| SearchInterface | 1 | 1 | 1/2 = **0.50** | 1 | 1 | 2 |
| DesignSystem | 2 | 0 | 0/2 = **0.00** | 0 | 0 | 3 |
| Domain | 1 | 0 | 0/1 = **0.00** | 0 | 0 | 3 |

Try a row yourself: `SearchInterface` is depended on by `SearchFeature` (fan-in 1) and
depends on `Domain` (fan-out 1). Who rebuilds if it changes? `SearchFeature`, and through
it `App`: rebuild impact 2.

In a cycle, a module never counts itself: in `App → A ⇄ B → Leaf`, A's transitive
dependencies are {B, Leaf} (2), not {A, B, Leaf}.

---

## 9. Cost

V = number of modules, E = number of edges.

| Operation | Time |
|-----------|------|
| Build `IndexedGraph` | O(V + E) after sorting names |
| Tarjan SCC | O(V + E), each node and edge visited once |
| Condensation + depths + longest chain | O(V + E) |
| Reachability of one module | O(V + E) |
| All metrics | O(V · (V + E)): one BFS per module, twice |
| Paths | proportional to the paths returned, thanks to pruning (capped by `limit`) |

For a 300-module app with ~3,000 edges, the metrics' 600 BFS runs are about 2 million
steps, a few milliseconds. If that ever matters for huge graphs, reachability can be
computed once over the condensation with bitsets, but simple code wins until a benchmark
says otherwise.

---

## 10. How it's tested

`Tests/StrataCoreTests` (25 tests):

- **ModuleGraphTests:** merging declared + imported evidence, implicit/unused flags,
  placeholder modules filled in later, self-edges ignored, sorted accessors, subgraphs.
- **CycleTests:** no false positives on a DAG, two separate cycles (same shape as the
  `spm-import-cycle` fixture), overlapping cycles, a 20,001-module cycle (no stack overflow).
- **PathTests:** all paths shortest-first, unreachable targets, exact truncation on
  1,024 diamond paths, paths through cycles stay simple, reachability.
- **MetricsTests:** the hand-computed table above, isolated modules, cycles sharing
  depth, longest chain with a cycle on it.

Tests write graphs compactly with a helper: `graph("App -> A", "A -> B")`.

---

## 11. Try it yourself

1. In `A → B → C`, `A → C`, what are the fan-in, fan-out and instability of `C`?
2. Add `C → A` to the graph above. What does `cycles()` return, and what is its `path`?
3. Why would `paths(from:to:)` be slow on a big graph without the backwards marking step?
4. A "Utilities" module has fan-in 80 and instability 0.05. Is that a problem? What
   about a "Core" module with fan-in 80 and instability 0.6?

<details>
<summary>Answers</summary>

1. Fan-in 2 (A, B), fan-out 0, instability 0/2 = 0.
2. One cycle: `modules ["A", "B", "C"]`. BFS from A reaches C directly (A → C), and C → A
   closes the loop, so `path ["A", "C", "A"]`.
3. The DFS would wander into every branch that never reaches the target, backtracking out
   of each, with time proportional to the whole graph, repeatedly.
4. Utilities: high fan-in is expected for a stable leaf; it's fine as long as it stays
   small and rarely changes. Core: everyone depends on it *and* it depends on many things.
   Any change below it ripples to 80 modules. That's a "god module" (FR-15).

</details>
