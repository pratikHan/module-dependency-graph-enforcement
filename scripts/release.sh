#!/usr/bin/env bash
# Builds the release artifacts for a version:
#   strata-<version>-macos.tar.gz          universal (arm64 + x86_64) binary, for Homebrew and downloads
#   strata-<version>.artifactbundle.zip    the same binary as a SwiftPM artifact bundle (binaryTarget)
#   checksums.txt                          SHA-256 of both (also the binaryTarget checksum)
#
# Usage: scripts/release.sh <version> [output directory]
set -euo pipefail

version="${1:?usage: scripts/release.sh <version> [output directory]}"
root="$(cd "$(dirname "$0")/.." && pwd)"
out="${2:-$root/.build/release-artifacts}"
cd "$root"

# The binary reports Strata.version; refuse to ship one that says something else.
if ! grep -q "static let version = \"$version\"" Sources/StrataCore/Strata.swift; then
    echo "error: Sources/StrataCore/Strata.swift doesn't say version \"$version\". Update it before releasing." >&2
    exit 1
fi

echo "Building strata $version for arm64 and x86_64…"
swift build -c release --arch arm64 --arch x86_64 --product strata
binary="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/strata"
archs="$(lipo -archs "$binary" | tr ' ' '\n' | sort | tr '\n' ' ')"
[ "$archs" = "arm64 x86_64 " ] || { echo "error: expected a universal binary, got: $archs" >&2; exit 1; }
[ "$("$binary" --version)" = "$version" ] || { echo "error: the built binary doesn't report $version" >&2; exit 1; }

rm -rf "$out"
mkdir -p "$out"
name="strata-$version-macos"

# Tarball: one top-level directory, as Homebrew expects.
mkdir -p "$out/$name/bin"
cp "$binary" "$out/$name/bin/strata"
cp LICENSE README.md "$out/$name/"
tar -czf "$out/$name.tar.gz" -C "$out" "$name"

# Artifact bundle: info.json describes the executable and the platforms it runs on.
bundle="$out/strata.artifactbundle"
mkdir -p "$bundle/$name/bin"
cp "$binary" "$bundle/$name/bin/strata"
cp LICENSE "$bundle/"
cat > "$bundle/info.json" <<JSON
{
  "schemaVersion": "1.0",
  "artifacts": {
    "strata": {
      "version": "$version",
      "type": "executable",
      "variants": [
        {
          "path": "$name/bin/strata",
          "supportedTriples": ["arm64-apple-macosx", "x86_64-apple-macosx"]
        }
      ]
    }
  }
}
JSON
(cd "$out" && zip -qry "strata-$version.artifactbundle.zip" strata.artifactbundle)

(cd "$out" && shasum -a 256 "$name.tar.gz" "strata-$version.artifactbundle.zip" > checksums.txt)
echo
echo "Artifacts in $out:"
cat "$out/checksums.txt"
