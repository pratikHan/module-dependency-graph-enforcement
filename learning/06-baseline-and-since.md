# Step 6 — Baselines and `--since`: only what's new

**Goal:** make Strata adoptable by projects that already break their own rules, which is
almost every project. Two features answer the same question, "which violations are new?",
for two situations:

| Situation | Feature | "New" means |
|-----------|---------|-------------|
| Turning Strata on in a legacy codebase | **baseline** (FR-12) | not recorded in `strata-baseline.json` |
| Checking a pull request | **`--since <ref>`** (FR-13) | not present where this branch started |

| File | What it does |
|------|--------------|
| `StrataRules/Engine/Violation.swift` | `Violation.key`: the stable fingerprint |
| `StrataRules/Baseline/Baseline.swift` | The baseline file, and `ViolationComparison` |
| `StrataCLI/BaselineCommand.swift` | `strata baseline` |
| `StrataCLI/Git.swift` | Snapshot of the project at the merge base |
| `StrataCLI/CheckCommand.swift` | `--baseline`, `--no-baseline`, `--since` |
| `StrataCore/Support/ProcessRunner.swift` | Moved here from `StrataSPM`, now shared with git |

---

## 1. One idea: fingerprints

Both features compare **today's violations** with a **set of known violations**. That only
works if the same problem gets the same identity every time, even after the code around it
changes. So every violation has a `key`:

```
no_implicit_dependencies CheckoutFeature -> Networking
no_cycles Core,Utilities
limits App -> max_fan_out
```

### What goes into a key, and what doesn't

| Included | Left out, and why |
|----------|-------------------|
| rule id | |
| the modules (`from -> to`) | |
| for cycles: the **set** of modules | the starting point: `A → B → A` and `B → A → B` are one cycle |
| for limits: which metric | the measured value: 12 → 13 dependencies isn't a *new* problem |
| | **line numbers**: adding a line above an import would make every violation "new" |
| | **file paths**: moving a file isn't a new problem |
| | **the reason text**: rewording a message in a Strata release mustn't invalidate every baseline |

The test `keysIgnoreLinesFilesAndWording` locks this in.

### The comparison

```swift
let comparison = ViolationComparison(currentViolations, knownKeys: keys)
comparison.new        // not known: these count
comparison.known      // already known: hidden
comparison.fixedKeys  // known, but gone: worth celebrating, and cleaning up
```

```mermaid
flowchart LR
    C["current violations"] --> K{"key in known set?"}
    K -- no --> N["new: shown, can fail the build"]
    K -- yes --> H["known: hidden, counted"]
    KS["known keys"] --> F{"still occurring?"}
    F -- no --> FX["fixed: reported"]
```

Set operations on strings, nothing more. All the subtlety lives in choosing the key.

---

## 2. Baselines (FR-12)

### The file

```json
{
  "entries" : [
    {
      "from" : "CheckoutFeature",
      "key" : "no_implicit_dependencies CheckoutFeature -> Networking",
      "reason" : "'CheckoutFeature' imports 'Networking' but doesn't declare it as a dependency.",
      "rule" : "no_implicit_dependencies",
      "to" : "Networking"
    }
  ],
  "version" : 1
}
```

Designed to be **committed and reviewed**:
- Only `key` is used for matching. The other fields make a code-review diff readable:
  "this PR removes the `CheckoutFeature → Networking` entry" is self-explanatory.
- **Sorted entries, sorted JSON keys, no timestamp, no line numbers.** The same
  violations always produce the same bytes. A timestamp alone would make every
  regeneration a merge conflict.
- `version` lets a future Strata change the format and recognize old files.

### The ratchet: a baseline only shrinks

```mermaid
stateDiagram-v2
    [*] --> Recorded: strata baseline (first run)\nrecords everything
    Recorded --> Recorded: someone fixes a violation\n→ check reports it as fixed\n→ strata baseline removes it
    Recorded --> Blocked: someone adds a violation\n→ check fails (exit 1)
    Blocked --> Recorded: fix it
    Blocked --> Recorded: strata baseline --include-new\n(an explicit, reviewable decision)
```

`strata baseline` on an existing file **never adds** violations by default. Why? If it did,
the easiest way to make a failing check pass would be to run `strata baseline` and commit,
and the baseline would quietly grow forever. With the ratchet, adding debt requires
`--include-new`, which shows up in code review.

Baselines and exceptions look similar but mean different things:

| | Exception (step 4) | Baseline entry |
|---|---|---|
| Meaning | "this is allowed, on purpose" | "this is wrong, and we know" |
| Requires | a `reason` | nothing: it's bookkeeping |
| Lives in | `strata.yml`, hand-written | `strata-baseline.json`, generated |
| Expected to | stay as long as the reason holds | disappear |

### In `check`

If `strata-baseline.json` exists, `check` uses it automatically. `--baseline <file>` picks
another file, and `--no-baseline` shows everything. The report says what it hid:

```
2 violations already recorded in strata-baseline.json are hidden.
1 violation recorded in strata-baseline.json is fixed. Run `strata baseline` to remove it:
  no_unused_dependencies: CheckoutFeature → Analytics

✓ No new violations in 7 modules (12 dependencies).
```

A corrupt or unreadable baseline is exit code **2**: silently ignoring it would suddenly
fail the build on hundreds of old violations, and silently treating it as empty is the same.

---

## 3. `--since <ref>` (FR-13)

### Two ways to find "new in this PR"

| Approach | How | Weakness |
|----------|-----|----------|
| Filter by changed files | `git diff --name-only`, keep violations located in changed files | misses effects at a distance: a PR that adds a dependent pushes *another* module over `max_fan_in`; a manifest-only change creates a cycle whose imports are all in untouched files |
| **Analyze both versions** | run the whole analysis on the old version too, compare keys | costs a second extraction |

Strata analyzes both. It's the same `ViolationComparison` as the baseline, just with the
known keys coming from a second analysis instead of a file. And it's correct for every rule,
including the ones that are about the whole graph.

### Which old version? The merge base

```mermaid
gitGraph
    commit id: "A"
    commit id: "B (merge base)"
    branch feature
    commit id: "F1"
    checkout main
    commit id: "M1: adds a violation"
    checkout feature
    commit id: "F2 (working tree)"
```

Why not compare with `main`'s tip (M1)? Because `main` keeps moving, and its changes would
be blamed on the branch. Suppose `main` **fixes** a violation in M1. The branch, which
started before the fix, still has it, so compared with M1 it looks like the branch
*introduced* it. Compared with B, where the branch actually started, it's correctly seen
as pre-existing. `git merge-base <ref> HEAD` finds B.

Once the branch merges `main` in, the merge base moves to `main`'s tip, and whatever came
in with that merge isn't the branch's doing either. The test
`violationsAddedOnMainAfterBranchingDontCountAgainstTheBranch` checks exactly that.

The **working tree** is the "after" side, so uncommitted changes count. That's useful
locally, and in CI it's the same as HEAD.

### Getting the old version without touching the repository

```mermaid
sequenceDiagram
    participant S as strata
    participant G as git
    participant T as temp dir
    S->>G: rev-parse --show-prefix  (where is the project? e.g. "ios/app/")
    S->>G: rev-parse --verify <ref>^{commit}  (does the ref exist?)
    S->>G: merge-base <ref> HEAD
    S->>G: cat-file -e <base>:ios/app  (did the project exist then?)
    S->>G: archive <base>:ios/app -o snapshot.tar  (run from the top level)
    S->>T: tar -xf → tree/
    S->>S: Analysis.run(tree/) with the CURRENT config
    S->>T: delete
```

- **`git archive`** reads committed objects and writes a tar file. It doesn't check
  anything out, doesn't touch the index or the working tree, and creates no worktree
  metadata. The test checks `git status --porcelain` is unchanged (NFR-4).
- **`<commit>:<path>`** names a directory's tree, so only the project is extracted, not the
  whole monorepo.
- **The current config** judges both versions. If a PR tightens `strata.yml`, the old code
  breaks the new rule too, so those violations aren't blamed on the PR. Diff mode answers
  "what did this change make worse", not "what does the new rule catch".

### Bugs the tests caught

1. **A project in a subdirectory gave an empty snapshot.** When `git archive` runs inside
   `ios/app/`, it limits itself to paths under `ios/app/` **within the tree it's given**.
   That tree is already `ios/app`'s contents, so nothing matched. Every violation then
   counted as new, without any error. Fix: run `git archive` from the repository's top
   level. Found by `projectInASubdirectoryOfTheRepository`.
2. **That failure was silent**, which is worse than the bug. Now, when the old version has no
   Swift packages, the report says so: "There were no Swift packages here at main (…), so
   every violation counts as new." That's also exactly right for a project created on the
   branch.
3. **A project that didn't exist at the ref crashed with exit 2**, because `git archive`
   rejects a path that doesn't exist. `git cat-file -e` checks first, and an empty
   snapshot is used.

### When the old version can't be analyzed

If the old `Package.swift` didn't compile, the old graph is unreliable. Strata shows
**every** violation, with a warning, rather than guessing:

```
warning: Couldn't analyze main (304fc38), so every violation is shown: …
```

Showing too much is recoverable: the developer reads the warning. Hiding real violations
would not be.

| Problem | Result |
|---------|--------|
| not a git repository | exit 2 |
| unknown ref | exit 2: `'nope' isn't a commit in this repository.` |
| project didn't exist at the ref | runs; everything is new, with a note |
| old manifest broken | runs; everything is shown, with a warning |

### Combining with a baseline

Both can apply at once: the baseline hides known debt, then `--since` hides anything else
that predates the branch. Each comparison gets its own line in the report.

---

## 4. Cost

`--since` runs the analysis twice. Extraction is dominated by `dump-package` (step 2), so
a `--since` run takes roughly twice as long as a plain check. The manifest cache (FR-6) will
make the second run nearly free for packages whose manifests didn't change.

---

## 5. How it's tested

- **BaselineTests (6):** key stability (lines, files, wording, cycle rotation, limit
  values), exact JSON output, deduplication, round-trip, corrupt and future-version files,
  the comparison.
- **TextReporterTests (+1):** hidden counts, fixed entries, "new" in the summary.
- **BaselineCommandTests (2):** the full workflow on a copy of a fixture (record → clean
  check → new violation fails and fixed one is reported → update shrinks and refuses to
  add → `--include-new`), and bad baseline files.
- **SinceTests (6):** real temporary git repositories: hidden pre-existing violations,
  uncommitted changes, repository untouched, merge-base semantics after merging `main`,
  project in a subdirectory, project that didn't exist at the ref, broken old manifest,
  not a repository, unknown ref.

---

## 6. Try it yourself

1. A teammate reformats a file, moving an implicit import from line 3 to line 30. Does
   `strata check` with a baseline fail?
2. Someone fixes the cycle `A → B → A`, but in doing so creates `A → C → A`. New?
3. Why does `strata baseline` refuse to add new violations by default?
4. A PR changes only `Package.swift`, adding `Utilities → Core`, which closes a cycle
   through imports in files the PR didn't touch. Would a changed-files filter catch it?
   Does `--since`?

<details>
<summary>Answers</summary>

1. No. Keys have no line numbers: `no_implicit_dependencies X -> Y` is unchanged.
2. Yes. The key is the set of modules: `{A, B}` is fixed and `{A, C}` is new. The report
   shows both: one fixed, one new.
3. Otherwise "make the check pass" and "add the violation to the baseline" would be the
   same command, and the baseline would only ever grow. `--include-new` makes accepting
   debt an explicit, reviewable choice.
4. A changed-files filter wouldn't: the cycle's import locations are all in untouched
   files. `--since` does: the cycle's key isn't in the merge base's analysis.

</details>
