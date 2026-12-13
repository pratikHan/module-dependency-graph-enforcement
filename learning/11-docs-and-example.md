# Step 11 — Docs, an example that rots, and getting ready to release

**Goal:** make Strata usable by someone who wasn't here for steps 0–10: documentation
for every key, rule and command; an example to try it on; a walkthrough explaining why
it exists; and a release. Writing it all down turned up two real problems, both fixed
here.

| File | What it is |
|------|------------|
| `docs/` | configuration, rules, commands, integrations, alternatives |
| `docs/blog/architecture-rots-quietly.md` | the blog post / walkthrough |
| `Examples/RottingShop/` | a small app with deliberately rotted architecture |
| `Tests/StrataCLITests/ExampleTests.swift` | checks the example's README against real output |
| `scripts/pre-commit` | a git hook that refuses commits adding violations (FR-27) |

---

## 1. An example that rots realistically

```mermaid
flowchart TD
    App --> HomeFeature & SearchFeature & CartFeature & ProfileFeature
    SearchFeature -->|"✗ features-isolated"| ProfileFeature
    CartFeature -.->|"exempt (SHOP-212)"| CheckoutFeature
    CheckoutFeature -.->|"✗ imported, not declared"| Networking
    ProfileFeature -.->|"! declared, never imported"| Networking
    Domain -->|"✗ layers"| Persistence
    Domain -->|"✗ pure-domain"| SwiftUI
    HomeFeature & SearchFeature & CartFeature & CheckoutFeature & ProfileFeature --> Domain
    Domain & Networking & Persistence --> Utilities["Utilities<br/>! fan-in 10"]
```

Design rules for the example:

1. **Every rot is a change a reasonable person would make.** Search shows a profile by
   importing the Profile feature. `Cart.add` saves itself. `Product` stores a `Color`. A
   demo full of obviously silly code teaches nothing.
2. **It must build.** "It builds, and it's still wrong" is the whole point. CI runs
   `swift build --package-path Examples/RottingShop` to keep that true.
3. **One finding per rule**, plus one exempted violation, so each part of the output shows
   up exactly once.
4. **Several packages.** Real apps split `Core` and `Features` into separate packages,
   and the undeclared import crosses a package boundary.

The build itself taught something: SwiftPM (Swift 6.4) *does* warn about the undeclared
import:

```
warning: 'CheckoutFeature' is missing a dependency on 'Networking' because dependency scan of Swift module 'CheckoutFeature' discovered a dependency on 'Networking'
```

That's a warning in a long build log, it only covers Swift packages, and it knows nothing
about layers. Documentation should say what the platform already does, which is why
`docs/alternatives.md` quotes it.

## 2. Docs that can't drift

The example's README shows the full `strata check` output. Output changes as Strata
evolves, and a README that disagrees with the tool is worse than none. So the README
**is** the test's expected value:

```mermaid
flowchart LR
    R["README.md: the block after<br/>$ strata check"] -->|extract it| E[expected]
    S["strata check Examples/RottingShop"] --> A[actual stdout]
    E & A --> T{equal?}
    T -->|no| F[test fails: update the README]
```

`ExampleTests` finds the fenced block that starts with `$ strata check` and compares it
with the real output, byte for byte. To prove the test can fail, the README was changed
by one character (`fan-in of 10` → `9`) and the test failed, then it was restored.

The rest of the docs were checked the slow way: every claim against the code. That
caught several things written from memory that were wrong:

- `strata diff` doesn't report violations (it reports added, removed and *changed*
  dependencies; `check --since` reports new violations);
- `strata init` doesn't infer layer order from the graph (it uses a conventional order);
- an invented example output for `no_cycles`, replaced with the fixture's real output;
- a performance claim that had never been measured, removed.

**Lesson:** documentation is code that isn't compiled. Test what you can, and check the
rest against the source, not against your memory of it.

## 3. A header that disagreed with `check`

The example's HTML report said **3 errors** while `strata check` said **4**. The fourth,
`Domain → SwiftUI`, is on a system framework, which the graph hides by default. The
filter itself was right (you can't highlight an edge you don't draw), but it dropped the
violation from the count silently.

Now `GraphDocument` remembers how many violations it hid, and the header says so:

```
13 modules · 35 dependencies · 3 errors · 2 warnings · 1 more violation on modules not shown
```

Hovering explains how to see it (`strata check`, or `strata graph --system --external`).
Two summaries of the same run must never disagree without saying why.

## 4. Xcode's script sandbox

The README recommended a Run Script phase. Testing it on a real Xcode build (Xcode 27.2)
showed it **doesn't work** in a new project:

```
error: Sandbox: strata(20154) deny(1) file-read-data …/ShopApp.xcodeproj
ShopApp.xcodeproj: error: Could not read the Xcode project: The project doesn't contain a .pbxproj file …
```

*User Script Sandboxing* (`ENABLE_USER_SCRIPT_SANDBOXING`, on by default for new
projects) lets a script read only the files listed as its inputs. Strata reads the whole
repository.

Two details made this subtle:

1. **The first test passed.** The scratch copy lived under `/tmp`, which the sandbox
   allows. Only a copy under the home directory showed the problem. *Test in the
   conditions users have, not the ones convenient for you.*
2. **The error was misleading.** "The project doesn't contain a .pbxproj file" sends
   people hunting for a missing file. Worse, with partial read access Strata might have
   checked half a project and passed.

Xcode exports every build setting to the script's environment, so Strata can tell:

```mermaid
flowchart LR
    A[strata starts] --> B{"ENABLE_USER_SCRIPT_SANDBOXING<br/>== YES?"}
    B -->|yes| C["error: Xcode's User Script Sandboxing stops Strata from reading the project.<br/>Turn it off for the target…<br/>exit 2"]
    B -->|no| D[read the repository, check]
```

Verified with `xcodebuild` both ways: with sandboxing on, the build fails with that
message; with it off, the build fails on the fixture's real violation, linked to the
file. The docs now include the setting, plus the `PATH` line (Xcode's script `PATH`
doesn't include Homebrew).

## 5. A pre-commit hook (FR-27)

```mermaid
flowchart TD
    A[git commit] --> B{"staged Swift/ObjC, manifest,<br/>project or config?"}
    B -->|no| OK[commit]
    B -->|yes| C{strata installed?}
    C -->|no| W[warn, commit]
    C -->|yes| D{HEAD exists?}
    D -->|yes| E["strata check --since HEAD"]
    D -->|"no (first commit)"| F[strata check]
    E & F -->|exit 0| OK
    E & F -->|exit ≠ 0| X[refuse the commit]
```

- `--since HEAD` blocks only what *this commit* adds, so old violations never block
  anyone.
- The first commit has no `HEAD`, so `--since HEAD` would fail with exit 2; the hook
  falls back to a plain check.
- A missing `strata` warns instead of blocking, so one teammate's hook can't lock out
  another who hasn't installed it.

Tested in scratch repositories: a harmless commit passes; a commit that adds
`import CartFeature` to HomeFeature is refused; a first commit works.

## 6. Release readiness (not yet done)

- **The name.** Homebrew core has no `strata` formula, but GitHub has many Swift
  projects called Strata, and one (a SwiftData migration library) is on the Swift
  Package Index. SwiftPM identifies packages by URL, so nothing breaks, but search
  results will be crowded. That's the owner's call (decision D6).
- **A real-world case study.** Running Strata on a large open-source app means running
  `swift package dump-package`, which compiles and runs that repository's
  `Package.swift`: someone else's code on this machine. That needs an explicit
  go-ahead, so it wasn't done.
- **The release itself.** Tagging `v0.1.0` publishes binaries and can't be taken back,
  so it waits for a deliberate decision.

---

## 7. Try it yourself

1. Why must RottingShop *build*, when Strata never compiles it?
2. The graph header now says "1 more violation on modules not shown". Why not just
   draw system frameworks whenever they have a violation?
3. Why did the sandbox test pass under `/tmp` but fail under the home directory, and
   what's the general lesson?
4. Why does the pre-commit hook use `--since HEAD` rather than a baseline?
5. How does `ExampleTests` stop the example's README from going stale, and what's the one
   thing you must do to trust a test like that?

<details>
<summary>Answers</summary>

1. The example's message is "this builds, and it's still broken". If it didn't build,
   the compiler would already be enforcing the architecture, and the demo would argue
   against itself. CI builds it so that stays true.
2. It would change the graph depending on the rules, so the same project would look
   different under different configs, and `--focus` neighborhoods would grow
   unpredictably. Keeping the view stable and *saying* what's hidden is simpler and
   honest.
3. The sandbox profile allows temporary directories, so everything there was readable.
   Users' projects live under their home directory. Test under the same conditions users
   have.
4. A pre-commit hook should only object to what the commit changes. `--since HEAD`
   compares with the last commit and needs no file to maintain. A baseline is for
   repository-wide adoption, and it works alongside the hook.
5. The README's `$ strata check` block is extracted and compared byte for byte with the
   real output. To trust it, see it fail once: change the README deliberately and watch
   the test catch it.

</details>
