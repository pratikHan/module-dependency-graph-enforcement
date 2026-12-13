# Commands

Every command takes the repository as an optional last argument (default: the current
directory) and `--config` to use a config file other than `strata.yml`. `strata help
<command>` prints the full options.

| Command | Does |
|---------|------|
| [`strata init`](#strata-init) | writes a starter `strata.yml` |
| [`strata check`](#strata-check) | checks the rules; the command CI runs |
| [`strata baseline`](#strata-baseline) | records existing violations, so only new ones fail |
| [`strata graph`](#strata-graph) | draws the graph: interactive HTML, Mermaid or DOT |
| [`strata explain`](#strata-explain) | every path from one module to another, and why each step exists |
| [`strata metrics`](#strata-metrics) | fan-in, fan-out, depth, rebuild impact |
| [`strata diff`](#strata-diff) | how the graph changed between two git refs |

---

## `strata init`

```sh
strata init            # writes strata.yml
strata init --stdout   # prints it instead
```

Groups modules by common naming conventions (`*App`, `*Feature`, `*Interface`,
`*Networking`, `*Domain`, `*DesignSystem`, `*Core`, …), stacks the groups in the usual
order (app, features, interfaces, data, domain, UI, core) and adds the built-in checks. It's a starting point: read it, rename the groups, and decide which rules you
actually want. `--force` replaces an existing config.

## `strata check`

```sh
strata check
strata check --since origin/main                    # only violations this branch adds
strata check --format github --report sarif=strata.sarif
strata check --strict                               # warnings fail too
```

| Option | |
|--------|-|
| `--format` | what goes to stdout: `text` (default), `json`, `sarif`, `junit`, `github` (workflow annotations) or `xcode` (`path:line: error: …`) |
| `--report FORMAT=PATH` | also write a report to a file; repeatable |
| `--since REF` | hide violations that already existed at the merge base with `REF` |
| `--baseline PATH`, `--no-baseline` | use another baseline file, or ignore it |
| `--strict` | exit 1 on warnings too |
| `--no-color` | plain text (color is already off when stdout isn't a terminal) |

Exit codes: `0` no (new) errors, `1` rules broken, `2` Strata couldn't run, `64` bad
arguments.

**`--since`** analyzes the repository a second time, as it was at the merge base (taken
with `git archive`, so your working tree is untouched), and hides violations that existed
there. It compares results, not changed files: a change to `Package.swift` that creates a
violation in a file you didn't touch is still caught.

## `strata baseline`

```sh
strata baseline                 # writes strata-baseline.json: commit it
strata baseline --include-new   # also record violations that aren't in it yet
```

`strata check` hides violations recorded in `strata-baseline.json` and fails only on new
ones. The baseline is a ratchet: running `strata baseline` again removes violations that
were fixed, but never adds new ones unless you pass `--include-new`. Entries are matched
by rule and dependency, not line numbers, so editing a file doesn't invalidate them.

## `strata graph`

```sh
strata graph                                  # → strata-graph.html
strata graph --format mermaid                 # GitHub renders it in Markdown
strata graph --format dot | dot -Tsvg > graph.svg
strata graph --focus SearchFeature --depth 2  # one module's neighborhood
strata graph --external --system              # include packages and SDK frameworks
```

The HTML page is one self-contained file with no network access: layers as colored
bands, violations in red, cycles in purple, edges styled by evidence (solid: declared and
imported; dashed: imported but not declared; dotted: declared but not imported). It has
search, zoom, a "problems only" filter, and a details panel with each module's metrics and
the import lines behind each edge.

## `strata explain`

```
$ strata explain HomeFeature Persistence
'HomeFeature' depends on 'Persistence' in 2 ways:

  HomeFeature → Domain → Persistence
    HomeFeature → Domain   declared and imported (Packages/Features/Sources/HomeFeature/HomeScreen.swift:3)
    Domain → Persistence   declared and imported (Packages/Core/Sources/Domain/Cart.swift:2)  ✗ layers
  …
```

Answers "why does this module pull in that one?" Each path is listed shortest first,
with how each step is known and which rules it breaks. `--limit` caps the number of paths
(default 20).

## `strata metrics`

```sh
strata metrics --sort impact
strata metrics --format csv > metrics.csv
```

| Column | Meaning |
|--------|---------|
| Fan-in / Fan-out | direct dependents / direct dependencies |
| Instability | fan-out ÷ (fan-in + fan-out): 0 is depended on and stable, 1 depends on others and is easy to change |
| Depth | longest chain of dependencies below the module |
| Transitive | everything it depends on, directly or not |
| Rebuild impact | modules that depend on it transitively: what changing it rebuilds |

Below the table: the longest dependency chain, cycles, and *hubs* (modules in the top
10% for both fan-in and fan-out, through which change spreads). Sort by `name`, `fan-in`,
`fan-out`, `instability`, `depth`, `transitive` or `impact`. Formats: `text`, `json`,
`csv`.

## `strata diff`

```sh
strata diff main...HEAD                     # what this branch changes
strata diff v1.0..v2.0                      # between two releases
strata diff main                            # main compared with the working tree
strata diff main...HEAD --format markdown   # ready to post as a PR comment
```

Lists modules added and removed, and dependencies added, removed or changed (for
example, from "declared and imported" to "imported, not declared"). Ranges work like
`git diff`: `A...B` compares `B` with its merge base with `A`. For the violations a
branch introduces, use `strata check --since`.
