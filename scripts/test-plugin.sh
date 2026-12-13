#!/usr/bin/env bash
# End-to-end test of the SwiftPM command plugin: a copy of a fixture depends on this
# repository by path, the way a user's package would, and runs `swift package strata`.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp -R "$root/Tests/Fixtures/spm-implicit-imports" "$work/consumer"
cd "$work/consumer"

# Depend on Strata, like a user would (by path instead of URL).
python3 - "$root" <<'PY'
import sys
path = sys.argv[1]
s = open("Package.swift").read()
s = s.replace("// swift-tools-version: 5.9", "// swift-tools-version: 6.0")
s = s.replace("platforms: [.iOS(.v16), .macOS(.v13)],", f'platforms: [.iOS(.v16), .macOS(.v14)],\n    dependencies: [.package(path: "{path}")],')
open("Package.swift", "w").write(s)
PY

fail() { echo "FAIL: $*" >&2; exit 1; }

echo "· check reports violations as diagnostics and fails"
if output="$(swift package strata 2>&1)"; then fail "check should fail on this fixture"; fi
grep -q "error: no_implicit_dependencies: CheckoutFeature → Networking" <<<"$output" || fail "missing the implicit dependency: $output"
grep -q "warning: no_unused_dependencies: CheckoutFeature → Analytics" <<<"$output" || fail "missing the unused dependency"
grep -q "error: Strata found violations." <<<"$output" || fail "missing the failure summary"

echo "· other commands pass through"
swift package strata explain CheckoutFeature Persistence 2>&1 | grep -q "'CheckoutFeature' depends on 'Persistence'" || fail "explain"
swift package strata graph --format mermaid 2>&1 | grep -q "flowchart TD" || fail "graph to stdout"

echo "· commands that write explain the sandbox"
if output="$(swift package strata baseline 2>&1)"; then fail "baseline should be refused in the sandbox"; fi
grep -q "swift package --disable-sandbox strata baseline" <<<"$output" || fail "missing the hint: $output"

echo "· and work without it"
swift package --disable-sandbox strata baseline >/dev/null 2>&1 || fail "baseline with --disable-sandbox"
[ -f strata-baseline.json ] || fail "no baseline written"
swift package strata >/dev/null 2>&1 || fail "check should pass once everything is in the baseline"

echo "Plugin OK"
