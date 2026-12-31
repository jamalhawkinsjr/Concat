#!/usr/bin/env bash
# Builds the Concat Rust engine for iOS (device or simulator), generates the
# UniFFI Swift bindings, and packages libconcat_mobile.a + C FFI headers into
# ios-native/Generated/ConcatMobileFFI.xcframework.
#
#   ios-native/build-rust.sh [release|debug] [aarch64-apple-ios|aarch64-apple-ios-sim]
#
# Run src/scripts/ffmpeg-mobile.sh <target> first.
set -euo pipefail

profile=${1:-release}
target=${2:-aarch64-apple-ios}
case "$target" in
  aarch64-apple-ios|aarch64-apple-ios-sim) ;;
  *) echo "build-rust.sh: unsupported iOS target '$target'" >&2; exit 2 ;;
esac

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)
workspace=$repo/src
vendor_from=$workspace
if [ ! -d "$workspace/vendor/ffmpeg/$target" ]; then
  main=$(git -C "$repo" worktree list --porcelain | sed -n '1s/^worktree //p')
  if [ -n "$main" ] && [ -d "$main/src/vendor/ffmpeg/$target" ]; then
    vendor_from=$main/src
  fi
fi
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$vendor_from/target}

eval "$("$vendor_from/scripts/mobile-env.sh" "$target")"

flags=()
[ "$profile" = release ] && flags+=(--release)

cd "$workspace"
started=$(date +%s)
cargo rustc "${flags[@]}" -p concat-mobile --target "$target" --lib --crate-type=staticlib
echo "cargo rustc ($target, $profile) took $(( $(date +%s) - started ))s"

lib=$CARGO_TARGET_DIR/$target/$profile/libconcat_mobile.a
[ -f "$lib" ] || { echo "build-rust.sh: missing $lib" >&2; exit 1; }

generated=$here/Generated
swift_out=$generated/Swift
headers_out=$generated/Headers
xcframework=$generated/ConcatMobileFFI.xcframework

rm -rf "$swift_out" "$headers_out" "$xcframework"
mkdir -p "$swift_out" "$headers_out"

# Generate Swift bindings using the workspace-matched uniffi-bindgen host tool.
(
  unset RUSTFLAGS SDKROOT IPHONEOS_DEPLOYMENT_TARGET
  cd "$repo/android-native/uniffi-bindgen"
  cargo run -q --release -- \
    generate --library "$lib" --language swift --no-format \
    --out-dir "$swift_out"
)

# Separate the C header and modulemap into a dedicated headers directory so
# xcodebuild -create-xcframework bundles them cleanly as a Clang module.
mv "$swift_out/concat_mobileFFI.h" "$headers_out/"
mv "$swift_out/concat_mobileFFI.modulemap" "$headers_out/module.modulemap"

xcodebuild -create-xcframework \
  -library "$lib" \
  -headers "$headers_out" \
  -output "$xcframework"

echo "Built $xcframework and Swift bindings in $swift_out"
ls -la "$swift_out" "$headers_out"
