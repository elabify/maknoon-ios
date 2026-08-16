#!/usr/bin/env bash
#
# Prove, rather than assert, that the iOS SDK's module boundary holds.
#
# WHY THIS RUNS A COMPILER instead of grepping. The first cut of the package put
# the engine in a SEPARATE SwiftPM target that the `MaknoonSDK` product did not
# export, on the understanding that a consumer then could not reach it. That is
# false: Swift module search paths are transitive, so a consumer of the product
# could `import MusnadEngine` and call into it. It was only found by building a
# throwaway consumer, which is exactly what this does.
#
# A grep could not have found it, and neither could the package's own test suite:
# both would have been looking at source that was correct. The question is what a
# CONSUMER can reach, and only a consumer's build answers it.
#
# Three assertions, in both directions so a pass means something:
#
#   1. `import MusnadEngine` from a consumer FAILS ("no such module").
#   2. Naming an internal engine type through the product FAILS.
#   3. The product itself resolves and compiles from a clean checkout, with the
#      package cache emptied, so the package really has no unpublished
#      dependency. This is the assertion that would catch a `binaryTarget`
#      pointing at a release that does not exist yet.
#
#   bash scripts/check-ios-sdk-boundary.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Two layouts, because this file is copied verbatim into the public iOS mirror
# (as .github/ios-sdk-boundary.sh, the way leak-scan.sh is). The monorepo nests
# components under code/; the mirror has them at the root. Resolving both here
# keeps ONE definition of the check, which matters more than tidiness: two copies
# of a security gate drift, and the copy that drifts is the one nobody runs.
PKG=""
for candidate in "$ROOT/code/ios-sdk-musnad" "$ROOT/ios-sdk-musnad" \
                 "$(pwd)/code/ios-sdk-musnad" "$(pwd)/ios-sdk-musnad"; do
  if [ -f "$candidate/Package.swift" ]; then PKG="$candidate"; break; fi
done

if [ -z "$PKG" ]; then
  echo "check-ios-sdk-boundary: no iOS SDK package found (nothing to check)"
  exit 0
fi

if ! command -v swift >/dev/null 2>&1; then
  # Loud rather than a silent skip. A gate that quietly passes when its tool is
  # missing reports "clean" for a boundary it never looked at.
  echo "FAIL: swift is not on PATH, so the boundary could not be checked."
  echo "  This gate must not pass by default. Install the toolchain or skip it explicitly."
  exit 1
fi

WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

mkdir -p "$WORK/Sources/Consumer"
cat > "$WORK/Package.swift" <<EOF
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "BoundaryProbe",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "$PKG")],
    targets: [
        .target(
            name: "Consumer",
            dependencies: [.product(name: "MaknoonSDK", package: "ios-sdk-musnad")]
        )
    ]
)
EOF

fail=0

probe() {
  local name="$1" source="$2" want="$3"   # want = "compiles" | "fails"
  printf '%s\n' "$source" > "$WORK/Sources/Consumer/Consumer.swift"
  local log="$WORK/$name.log"
  if (cd "$WORK" && swift build) > "$log" 2>&1; then
    if [ "$want" = "fails" ]; then
      echo "FAIL: [$name] compiled and must not have."
      sed 's/^/    /' "$log" | tail -5
      fail=1
    else
      echo "  ok: $name"
    fi
  else
    if [ "$want" = "compiles" ]; then
      echo "FAIL: [$name] did not compile and must have."
      grep -E "error:" "$log" | sed 's/^/    /' | head -5
      fail=1
    else
      echo "  ok: $name (rejected as required)"
    fi
  fi
}

echo "check-ios-sdk-boundary: probing $PKG"

# 1. The engine module must be unreachable.
probe "engine-module-unreachable" 'import MusnadEngine
public let x = 1' fails

# 2. Internal engine types must be unnameable through the product.
probe "engine-types-unnameable" 'import MaknoonSDK
public func x() -> MaknoonSDK.RegistryConfig? { nil }' fails

# 3. The public product must resolve and compile from an empty cache.
rm -rf "$WORK/.build"
probe "product-resolves-and-compiles" 'import Foundation
import MaknoonSDK
public func probe() throws -> String {
    let sdk = try MaknoonSDK(config: MaknoonConfig(
        mode: .softwareOnly,
        allowedIssuerHosts: ["issuer.example.com"],
        pinnedFingerprintsByHost: [:]
    ))
    _ = sdk.identity
    _ = sdk.credentials
    _ = sdk.issuance
    _ = sdk.presentation
    _ = sdk.chain
    _ = sdk.wallet
    _ = sdk.hardware
    return MaknoonSDK.version
}' compiles

# The one product rule, from the manifest itself. Two products would restore the
# transitive-import hole that this shape exists to close.
products=$(grep -cE '^\s*\.library\(' "$PKG/Package.swift" || true)
if [ "$products" != "1" ]; then
  echo "FAIL: the package vends $products library products; it must vend exactly one."
  echo "  A second product puts its module back on every consumer's search path."
  fail=1
else
  echo "  ok: exactly one library product"
fi

if [ "$fail" -ne 0 ]; then
  echo "FAIL: the iOS SDK boundary does not hold."
  exit 1
fi

echo "check-ios-sdk-boundary: clean"
