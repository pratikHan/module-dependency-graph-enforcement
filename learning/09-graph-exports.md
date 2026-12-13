# Step 9 — Seeing the graph: exports, `explain`, `metrics`, `diff`

**Goal:** until now Strata only *judged* the graph. This step lets people *look* at it
(FR-21, FR-22), ask why a dependency exists (FR-18), measure it (FR-15–17), and see how a
change moves it (FR-23).

| Command | What it answers |
|---------|-----------------|
| `strata graph [--format html\|dot\|mermaid] [--focus M --depth N]` | What does our architecture look like? |
| `strata explain A B` | Why does A pull in B? |
| `strata metrics [--sort …] [--format text\|json\|csv]` | Which modules are risky to change? |
| `strata diff A..B \| A...B \| A` | What did this branch do to the graph? |

| File | What it does |
|------|--------------|
| `StrataCore/Algorithms/Neighborhood.swift` | `--focus`: a module plus N steps of dependencies and dependents |
| `StrataCore/Graph/GraphDiff.swift` | Added, removed and changed modules and edges |
| `StrataReporters/Graph/GraphDocument.swift` | What to draw: graph, layers, violations, and how to style each edge |
| `StrataReporters/Graph/GraphLayout.swift` | Layered layout with dummy nodes |
| `StrataReporters/Graph/{DOT,Mermaid,HTML}Exporter.swift` | The three formats |
| `StrataReporters/Commands/*.swift` | Text for `explain`, `metrics`, `diff` |
| `StrataRules/Support/Suggestion.swift` | "Did you mean …?" for module names (moved here from the config parser) |

---

## 1. Two dimensions per edge

Every edge carries two independent facts, so it gets two independent visual channels:

| Channel | Shows | Values |
|---------|-------|--------|
| **line style** | the *evidence* | solid: declared and imported · dashed: imported, not declared · dotted: declared, not imported |
| **color** | the *verdict* | purple: in a cycle · red: breaks an error rule · amber: a warning · grey: fine |

Mixing them up, say making "implicit" its own color, would lose information. An
implicit import is dashed whatever the rules say, and its color says whether it's an
error (`no_implicit_dependencies: error`) or allowed (`off`). Modules get the color of their
**layer**; external modules a dashed outline; modules in a cycle a purple border.

---

## 2. Laying out a graph: Sugiyama, simplified

Drawing a dependency graph well is a studied problem. The classic method (Sugiyama, 1981)
has four phases. Strata uses a simple version of each:

```mermaid
flowchart LR
    A["1. Rows<br/>row = max depth − depth<br/>(step 1's condensation)"] --> B["2. Dummy nodes<br/>a waypoint in every row<br/>a long edge crosses"]
    B --> C["3. Order within rows<br/>barycenter sweeps,<br/>down and up, 8 times"]
    C --> D["4. Coordinates<br/>pack each row by width,<br/>center it"]
```

1. **Rows from depth.** A module's depth is the longest chain below it. Putting depth-0
   modules at the bottom makes **every arrow point down**, the way people read
   architecture diagrams. Cycles are collapsed first (step 1), so a cycle's modules share
   a row.
2. **Dummy nodes.** The first render had every module in one column, and edges that
   skipped rows ran straight *through* the boxes in between. One error edge was completely
   hidden behind another edge. Sugiyama's answer: give a long edge an invisible waypoint
   in each row it crosses. Waypoints are ordered like real modules, so long edges get
   their own lane, and the edge is drawn as a smooth curve through them.

   | Before dummy nodes | After |
   |---|---|
   | `App → SearchFeature` passed behind `ProfileFeature`; the red `ProfileFeature → Networking` was hidden behind `SearchFeature → Networking` | each long edge has a lane beside the boxes; both errors are visible |

3. **Order within rows: the barycenter heuristic.** Start alphabetically. Then, row by
   row, move each item to the average position of its neighbors in other rows, and sort.
   Connected things drift together, and most crossings disappear. Sweeping alternately top
   to bottom and bottom to top lets each row's improvements propagate.
4. **Coordinates.** Each row is packed left to right using estimated label widths, then
   centered. Everything is deterministic, so the same graph always produces the same
   picture, and the tests can check *properties*: every edge points down (except within a
   cycle), boxes in a row never overlap, waypoints descend one row at a time.

The layout runs in Swift, not in the browser. It's testable, the page stays simple, and DOT
gets nothing from it anyway, because Graphviz has its own (better) layout engine.

---

## 3. The interactive HTML report

![The report for the xcode-app fixture](images/graph-report.png)

One file, nothing loaded from the network: CSS, script and data are all inline.

- **Data, not code, goes into the page.** The graph is embedded as JSON in a
  `<script type="application/json">` element. JSON escapes `/`, so the data can never
  contain `</script>` and end the element early. Module names reach the page through
  `textContent`, never `innerHTML`, so a module can't inject markup. The page title is
  HTML-escaped. Tests check all three.
- **Interaction:** drag to pan, scroll or `+`/`−` to zoom, *Fit*; type to find modules
  (Enter jumps to the first match); click a module to dim everything unrelated and open its
  details. *Problems only* keeps what the rules flagged: rule verdicts, not raw evidence,
  so an app embedding its extension isn't shown as a problem.

![A selected module](images/graph-report-selected.png)

- **Themes and small screens.** Colors are CSS variables with a dark variant. Under
  600 px the search field takes its own line and the details panel becomes a bottom sheet.

### Checking it by looking at it

A page can be valid HTML and still be wrong. So every iteration was rendered in headless
Chrome and the screenshot inspected:

| What the screenshot showed | Fix |
|----------------------------|-----|
| all modules in one column, edges through boxes, an error edge hidden | dummy nodes (§2) |
| layer "bands" behind rows overlapped (rows come from depth, not layers) | removed: node fill shows the layer |
| "Problems only" kept the app→extension edge | filter on rule verdicts |
| zoom buttons cut off at phone width, panel numbers off-screen | search on its own line; grid column `minmax(0, 1fr)` |
| still "cut off" at 390 px | not a bug: headless Chrome's minimum window is 500 px, measured with an in-page probe (`innerWidth=500`) |

The page's script also passes `node --check` in the test suite, where node is available.

---

## 4. DOT and Mermaid

**DOT** (Graphviz) is for people who want Graphviz's layout or an SVG/PDF:
`strata graph --format dot | dot -Tsvg > graph.svg`. Layers become *clusters*, boxes around
their modules. Edges with violations get a `tooltip` listing them (visible on hover in
SVG). Both snapshots were parsed with a real DOT parser (pydot), with matching counts of
clusters, modules and edges.

**Mermaid** renders directly in GitHub Markdown, so a graph can live in a README or a PR
comment. One quirk shaped the exporter: Mermaid has no separate dashed and dotted arrows.
So every edge is a plain `-->`, and its dash pattern, color and width are set with
`linkStyle <n>`, where `n` is the edge's position in the file. The edge order is sorted,
so those numbers are stable. Node ids are `m0, m1, …`, because module names may contain
characters Mermaid ids can't.

External modules are left out by default (FR-5: "collapsed by default in output"):
`--external` adds packages, `--system` adds SDK frameworks. With `--focus SearchFeature
--depth 2`, only the module and two steps around it are drawn, and violations outside that
view are dropped, so the picture never shows a red edge that isn't there.

---

## 5. `explain`: why does A depend on B?

```
'App' depends on 'Domain' in 3 ways:

  App → ProfileFeature → Domain
    App → ProfileFeature      declared and imported (Sources/App/App.swift:1)
    ProfileFeature → Domain   imported, not declared (Sources/ProfileFeature/P.swift:2)  ✗ no_implicit_dependencies
  …
```

Step 1's path search does the work: pruned, simple paths, shortest first, with a
`--limit`. `explain` adds the *evidence* for each step and any rules each step breaks,
which is what you need to decide which edge to cut. If there's no path but the reverse
exists, it says so and suggests the reverse command. A mistyped module name gets the same
"Did you mean …?" as the config does.

---

## 6. `metrics`: where change hurts

```
Module           Fan-in  Fan-out  Instability  Depth  Transitive  Rebuild impact
───────────────  ──────  ───────  ───────────  ─────  ──────────  ──────────────
DesignSystem          2        0         0.00      0           0               3
…
Longest dependency chain (4 steps): App → SearchFeature → SearchInterface → Domain
Cycles: none
Hubs: none
```

Sortable by any column (`--sort impact` puts the modules whose changes rebuild the most
first), as text, JSON or CSV (for spreadsheets). Measured like `limits`: without system
frameworks and test targets.

### Hubs, and a definition that had to change

FR-15 asks for god-module detection "above a threshold or percentile". Thresholds are the
`limits` rule. For the percentile version, the first definition was "top 10% for both
**rebuild impact** and **transitive dependencies**". The test for it failed, and the
failure was the definition's fault: **everything that depends on a module has more
transitive dependencies than that module**, so in a small graph the hub can never be at the
top of both lists.

The definition now uses **direct** coupling: top 10% for both **fan-in** and **fan-out**,
and at least 2 of each. A module many modules use directly, which itself uses many
directly, is the classic "Core"/"Common" that every change flows through. A utility used
everywhere but using nothing isn't a hub, and neither is an app that uses everything. Tests
cover both.

---

## 7. `diff`: the graph before and after

```
$ strata diff main...HEAD --format markdown
### Module graph changes

From the merge base of main and HEAD (a1b2c3d) to HEAD (e4f5a6b): **1 dependency added.**

| | Dependency | |
|---|---|---|
| ➕ | `App` → `Domain` | imported, not declared |
```

Ranges follow git's conventions, so they mean what developers already expect:

| Range | Compares |
|-------|----------|
| `A..B` | the graph at A with the graph at B |
| `A...B` | the merge base of A and B with B: what a pull request changes |
| `A` | the graph at A with the working tree |

Each side is extracted from a `git archive` snapshot (step 6), or the working tree, and
`GraphDiff` compares the two graphs. Moving an import to another line isn't a change;
an edge going from "imported, not declared" to "declared and imported" is.

`--since` (step 6) answers "which *violations* are new?"; `diff` answers "how did the *graph*
change?". A PR can add dependencies that break no rule, and reviewers still want to see
them.

---

## 8. Things that went wrong, and what they taught

- **A refactor changed an error message.** Splitting the git helpers made "not a git
  repository" come out as "'main' isn't a commit in this repository". It's technically an
  error and misleading. An existing test caught it; the helper now passes git's own
  message through.
- **Two test expectations were wrong, not the code.** The graph counts 11 dependencies
  where `check` counts 13, because the graph leaves out system frameworks. And an edge
  assumed to span adjacent rows actually spans two. In both cases the right move was to
  understand the output before "fixing" anything.
- **One verification was blocked.** Rendering the DOT and Mermaid snapshots with the
  real engines meant loading those libraries from a CDN in Chrome, and the
  environment's safety check didn't allow that. DOT was verified with a local parser
  instead; Mermaid relies on careful review of its snapshot.

---

## 9. How it's tested

- **Core (5):** neighborhoods at depth 0/1/2, edges kept only between included modules;
  diffs of added, removed and changed edges, and moved imports aren't changes.
- **GraphDocument / GraphLayout (6):** evidence and verdicts per edge, violations outside a
  focus dropped; edges point down, waypoints per skipped row, no overlaps, deterministic.
- **Exports (4):** DOT and Mermaid snapshots; HTML title escaping, embedded JSON that parses
  and can't close its `<script>`; the page's script passes `node --check`.
- **explain / metrics / diff reporters (7):** exact outputs, truncation, missing paths,
  sorting, CSV, hubs (and a non-hub), markdown and text diffs.
- **CLI (8):** HTML to a file by default, DOT/Mermaid to stdout, `--focus` and its typo
  message, `--external`, `explain`, `metrics --format csv`, `diff` with all three range
  forms in a real git repository, bad refs.

---

## 10. Try it yourself

1. An edge is dashed and amber. What do you know about it?
2. Why can't a module be in the top 10% for both rebuild impact and transitive
   dependencies in a small graph?
3. `strata diff main` and `strata diff main...HEAD` give different answers on a branch.
   When?
4. Why does the HTML report embed its data as JSON in a `<script type="application/json">`
   instead of a JavaScript variable?

<details>
<summary>Answers</summary>

1. Dashed means the dependency is imported but not declared. Amber means a rule flags it
   as a warning, for example `no_implicit_dependencies: warning`.
2. Every module that depends on it has strictly more transitive dependencies, so the
   module with the most transitive dependencies is never the one others depend on most.
3. When `main` has moved on since the branch started, or there are uncommitted changes.
   `main` alone compares main's *tip* with the *working tree*. `main...HEAD` compares the
   *merge base* with *HEAD*'s commits.
4. It's inert data: the browser never executes it, and `JSON.parse` reads it. JSON's `\/`
   escaping keeps `</script>` out of it. A JavaScript literal would be code, where a crafted
   string could end the script.

</details>
