# Step 10 — Getting Strata to people: plugin, Xcode, binaries, Homebrew

**Goal:** a tool nobody can install doesn't enforce anything. This step builds every way to
get and run Strata (FR-24, FR-25, FR-26) and verifies each one. Publishing (a tag, a GitHub
Release, a Homebrew tap) happens in step 11, after a deliberate go-ahead: those steps are
public and hard to take back.

| File | What it does |
|------|--------------|
| `Plugins/StrataPlugin/StrataPlugin.swift` | Command plugin for SwiftPM and Xcode |
| `StrataReporters/XcodeReporter.swift` | `--format xcode`: `path:line: error: …` |
| `scripts/release.sh` | Universal binary → tarball + `.artifactbundle` + checksums |
| `scripts/homebrew-formula.sh` | Writes the formula for a release |
| `scripts/test-plugin.sh` | The plugin, end to end, in a consumer package (runs in CI) |
| `.github/workflows/release.yml` | On a `v*` tag: test, build, smoke-test, publish the release |

---

## 1. The channels

```mermaid
flowchart LR
    subgraph Built from source
        SRC[git clone + swift build]
        MINT[Mint]
        PLUG["SwiftPM plugin<br/>(builds Strata as a dependency)"]
    end
    subgraph Prebuilt, per release
        TAR["strata-X-macos.tar.gz<br/>universal binary"]
        BUNDLE["strata-X.artifactbundle.zip<br/>SwiftPM binaryTarget"]
        BREW["Homebrew formula<br/>(installs the tarball)"]
    end
    TAR --> BREW
    REL[release.sh] --> TAR & BUNDLE
    SRC & MINT & PLUG & TAR & BREW --> CLI([strata])
    BUNDLE --> CLI
```

| Channel | For | Verified how |
|---------|-----|--------------|
| SwiftPM plugin | Swift package repos | `scripts/test-plugin.sh` in CI: a real consumer package |
| Xcode plugin | Xcode projects (context menu) | type-checked against Xcode's `XcodeProjectPlugin`; not run in the Xcode UI |
| Run Script phase | issues on every Xcode build | `--format xcode` snapshot + absolute-path test |
| tarball | downloads, Homebrew | built universal; `--version` and `check` smoke-tested |
| artifact bundle | prebuilt tool in SwiftPM | used as a `binaryTarget` by a scratch package; checksum matches SwiftPM's |
| Homebrew formula | `brew install` | Ruby syntax checked; formula audit needs a tap (step 11) |
| Mint | Mint users | **not verified**: needs Mint installed and a release tag |

---

## 2. The SwiftPM command plugin

```sh
swift package strata                 # = strata check
swift package strata explain A B     # any subcommand
```

A *command plugin* is Swift code that SwiftPM compiles and runs on request. Strata's plugin
finds the `strata` tool (built from source as a dependency), runs it in the package
directory, and turns its output into **SwiftPM diagnostics**: real `error:` and `warning:`
entries with a file and line, which Xcode shows in the Issue navigator.

```mermaid
sequenceDiagram
    participant U as swift package strata
    participant P as StrataPlugin (sandboxed)
    participant S as strata check --format xcode
    participant M as swift package dump-package
    U->>P: performCommand
    P->>S: run in the package directory, STRATA_IN_PLUGIN=1
    S->>M: --disable-sandbox (we're already inside one)
    M-->>S: manifest JSON
    S-->>P: "path:line: error: …" lines
    P-->>U: Diagnostics.error(message, file:, line:)
```

### Three things the plugin sandbox taught

Plugins run in a macOS sandbox. Every lesson below came from running the plugin for real,
not from reading documentation:

1. **A write permission costs every run.** Declaring `.writeToPackageDirectory` (needed for
   `init`, `baseline`, `graph` to a file) made SwiftPM refuse **even a read-only `check`**
   unless you pass `--allow-writing-to-package-directory`, and that fails outright in CI. So
   the plugin declares no permission. Read-only commands just work, and writing commands
   fail with a message that names the way out:

   ```
   error: Strata couldn't run (exit code 2). `strata baseline` writes files, which plugins can't
   do without permission: run it with the strata command-line tool, or as
   `swift package --disable-sandbox strata baseline`.
   ```

   (A first attempt guessed up front whether a command would write, and probed the file
   system to see if the sandbox was off. That was more code that was wrong in more ways.
   Running the command and explaining a failure is simpler and always right.)

2. **Sandboxes don't nest.** Strata runs `swift package dump-package`, and SwiftPM compiles
   manifests inside *its own* sandbox, which can't start inside the plugin's:

   ```
   sandbox-exec: sandbox_apply: Operation not permitted
   ```

   The plugin sets `STRATA_IN_PLUGIN=1`, and the manifest loader then adds
   `--disable-sandbox`. This is safe: the whole process is still inside the plugin's
   sandbox, which is at least as strict as SwiftPM's.

3. **A tool's name is its target's name.** `context.tool(named: "strata")` failed: the
   executable *product* is `strata`, but plugins see the *target*, `StrataCLI`.

### The Xcode half

`XcodeCommandPlugin` makes the same plugin appear in an Xcode project's context menu. That
code only compiles inside Xcode, where the `XcodeProjectPlugin` module exists, so a normal
`swift build` silently skips it. To check it anyway, it was type-checked against the
`XcodeProjectPlugin` module shipped inside Xcode.app. To prove that check wasn't silently
skipping the code too, a deliberately broken copy was type-checked and **failed**. A check
that can't fail proves nothing.

---

## 3. Issues in Xcode on every build (FR-26)

FR-26 offered "a build-tool plugin *or* an Xcode build phase". The build phase is the
better fit:

```sh
# Build Phases → New Run Script Phase
strata check "$SRCROOT" --format xcode
```

`--format xcode` prints the compiler's diagnostic format, with absolute paths so Xcode can
link each issue to its file:

```
/Users/me/ShopApp/ProfileFeature/ProfileView.swift:1: error: no_implicit_dependencies: ProfileFeature → Networking: …
/Users/me/ShopApp/ShopApp.xcodeproj/project.pbxproj: warning: …
```

Why not a build-tool plugin? They run once per *target* on every build. They must declare
output files. Their "prebuild" form can only run *prebuilt* tools. And they'd run nested
SwiftPM inside the build. Strata checks the whole repository once, which is a Run Script
phase's job. A plugin would be more machinery for a worse fit.

---

## 4. Release artifacts

`scripts/release.sh <version>` produces:

```
strata-0.1.0-macos.tar.gz           strata-0.1.0-macos/{bin/strata, LICENSE, README.md}
strata-0.1.0.artifactbundle.zip     strata.artifactbundle/{info.json, strata-0.1.0-macos/bin/strata}
checksums.txt                       SHA-256 of both
```

- **Universal binary.** `swift build --arch arm64 --arch x86_64` builds both slices and
  joins them. The script checks with `lipo -archs`. (`lipo -verify_arch` rejected its own
  documented argument order on this toolchain. When a check tool misbehaves, use a
  simpler one rather than skipping the check.)
- **The version must match.** The script refuses to build if `Strata.version` in the source
  isn't the version being released, and checks that the built binary reports it. A
  `strata --version` that lies is worse than none.
- **Artifact bundle.** SwiftPM's format for prebuilt tools: an `info.json` naming the
  executable and the platforms (target triples) each variant supports. Verified by a scratch
  package that used it as a `binaryTarget` and ran `strata check` through a plugin, with no
  Strata source involved. The SHA-256 in `checksums.txt` equals SwiftPM's own
  `compute-checksum`, which is the value a `binaryTarget(url:checksum:)` needs.

### Homebrew

`scripts/homebrew-formula.sh <version> <sha256>` writes a formula that installs the
prebuilt binary, requires macOS 14 (`depends_on macos: :sonoma`), and has a `test do`
block that runs `strata check` on a tiny package. `brew style` outside a tap lints it as
generic Ruby: it wants Sorbet sigils and a frozen-string comment, which Homebrew's own
formulae don't have. A proper `brew audit` needs a tap, created at release time.

### The release workflow

```mermaid
flowchart LR
    T["git push origin v0.1.0"] --> A[swift test] --> B["release.sh 0.1.0"] --> C["smoke test:<br/>--version, check"] --> D["formula from<br/>the tarball's sha256"] --> E["gh release create<br/>tarball · bundle · checksums · formula<br/>+ binaryTarget snippet in the notes"]
```

It only runs on a version tag. Its steps were run locally with a simulated tag (everything
except the final `gh release create`), so the first real release won't be the first time
they run.

---

## 5. How it's tested

- **CI, every push:** `scripts/test-plugin.sh` builds a consumer package that depends on
  Strata by path. It checks that `check` fails with the right diagnostics, `explain` and
  `graph` pass through, `baseline` is refused with the hint, and works with
  `--disable-sandbox`, after which `check` passes.
- **Unit tests:** the `xcode` format snapshot, and absolute paths when the root is known.
- **Once, by hand (recorded here):** the artifact bundle as a `binaryTarget`, the checksum
  agreement, the Xcode plugin type-check (and its deliberate failure), the release workflow
  steps, the formula syntax.

---

## 6. Try it yourself

1. Why does `swift package strata baseline` fail but `swift package strata check` work?
2. Inside the plugin, why is passing `--disable-sandbox` to `dump-package` not a security
   hole?
3. Why does the release script compare the binary's `--version` with the tag?
4. Why a Run Script phase rather than a build-tool plugin?

<details>
<summary>Answers</summary>

1. The plugin has no permission to write into the package. Declaring one would make
   SwiftPM demand a flag on *every* run, including `check`. `baseline` writes a file;
   `check` doesn't.
2. Only SwiftPM's inner manifest sandbox is turned off. The process still runs inside the
   plugin's sandbox, which already restricts it at least as much.
3. Users report bugs by version. A binary that says `0.1.0-dev` but ships as `0.1.0` makes
   every report ambiguous. The script refuses to ship a mismatch.
4. Strata checks the whole repository once. A build-tool plugin runs once per target, must
   declare outputs, and can only run prebuilt tools as a prebuild step. That's a lot of
   machinery for a worse fit.

</details>
