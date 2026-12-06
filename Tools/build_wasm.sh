#!/bin/sh
# Build a WASI preview 1 command with the official Swift SDK. Environment
# overrides support preprovisioned Swift SDK stores and separate scratch dirs.
set -eu
root=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)
out=${1:-"$root/.build/browser/baren.wasm"}
case "$out" in /*) ;; *) out="$PWD/$out";; esac
cd "$root"
sdk=swift-6.4.3-RELEASE_wasm
if ! swift --version | head -1 | grep -Eq 'Swift version 6\.4\.3([ (]|$)'; then
  echo "Select Swift 6.4.3 and its matching WASM SDK." >&2
  exit 2
fi
scratch=${BAREN_WASM_SCRATCH:-$root/.build/wasm}
set -- --build-system native --swift-sdk "$sdk" --scratch-path "$scratch" -c release
if [ -n "${BAREN_SWIFT_SDKS_PATH:-}" ]; then set -- "$@" --swift-sdks-path "$BAREN_SWIFT_SDKS_PATH"; fi
# Compile the large layout module file by file to bound peak memory on a clean build.
# Swift's per-object incremental LLVM hash includes build-local inputs.
# A distributable release does not reuse that metadata. Keep the module's
# bytes independent of the package root and clean SwiftPM scratch directory.
# Measuring a stored box can enter layout while a preceding paragraph is still
# in flight. Reserve an explicit guest stack for these nested Swift frames.
swift build "$@" --product baren-wasm -j "${BAREN_SWIFT_JOBS:-3}" \
  -Xswiftc -Osize -Xswiftc -no-whole-module-optimization -Xswiftc -gnone \
  -Xswiftc -file-prefix-map -Xswiftc "$root=/baren" -Xswiftc -file-prefix-map -Xswiftc "$scratch=/baren-build" \
  -Xswiftc -Xfrontend -Xswiftc -disable-incremental-llvm-codegen \
  -Xlinker --strip-all -Xlinker -z -Xlinker stack-size=4194304 -Xlinker --max-memory=268435456
bin=$(swift build "$@" --show-bin-path)/baren-wasm.wasm
mkdir -p "$(dirname "$out")"
tmp=$(mktemp "$(dirname "$out")/.baren-wasm.XXXXXX")
trap 'rm -f "$tmp"' EXIT
cp "$bin" "$tmp"
chmod 644 "$tmp"
mv "$tmp" "$out"
printf '%s\n' "$out"
