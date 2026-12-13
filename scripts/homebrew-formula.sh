#!/usr/bin/env bash
# Prints the Homebrew formula for a released version, from the release tarball's checksum.
#
# Usage: scripts/homebrew-formula.sh <version> <sha256 of strata-<version>-macos.tar.gz> [tarball URL]
set -euo pipefail

version="${1:?usage: scripts/homebrew-formula.sh <version> <sha256> [url]}"
sha256="${2:?usage: scripts/homebrew-formula.sh <version> <sha256> [url]}"
url="${3:-https://github.com/pratikHan/module-dependency-graph-enforcement/releases/download/v$version/strata-$version-macos.tar.gz}"

cat <<RUBY
class Strata < Formula
  desc "Architecture rules for modular iOS apps, enforced in CI"
  homepage "https://github.com/pratikHan/module-dependency-graph-enforcement"
  url "$url"
  version "$version"
  sha256 "$sha256"
  license "MIT"

  depends_on macos: :sonoma

  def install
    bin.install "bin/strata"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/strata --version").strip
    (testpath/"Package.swift").write <<~SWIFT
      // swift-tools-version: 5.9
      import PackageDescription
      let package = Package(name: "Demo", targets: [.target(name: "Demo")])
    SWIFT
    (testpath/"Sources/Demo/Demo.swift").write "public enum Demo {}\\n"
    assert_match "No violations", shell_output("#{bin}/strata check #{testpath}")
  end
end
RUBY
