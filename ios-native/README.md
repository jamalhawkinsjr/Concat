# Concat for iOS (Native SwiftUI + Rust Engine)

Native SwiftUI / Metal iOS shell over Concat's Rust engine (`src/crates/concat-mobile`) via UniFFI, reaching functional parity with `android-native/`.

## Building locally on macOS

Prerequisites: Xcode 16+, Rust toolchain with `aarch64-apple-ios` (and optionally `aarch64-apple-ios-sim`), and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
# 1. Build static FFmpeg 8.1.4 with VideoToolbox & AudioToolbox (cached under src/vendor/ffmpeg/)
src/scripts/ffmpeg-mobile.sh aarch64-apple-ios

# 2. Build libconcat_mobile.a, generate UniFFI Swift bindings, and create ConcatMobileFFI.xcframework
ios-native/build-rust.sh release aarch64-apple-ios

# 3. Generate Concat.xcodeproj and build unsigned .app / .ipa
cd ios-native
xcodegen generate
xcodebuild -project Concat.xcodeproj -scheme Concat -configuration Release -sdk iphoneos \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

Package an unsigned `.ipa` for sideloading (AltStore / SideStore / TrollStore):

```bash
mkdir -p build/Payload
cp -R build/Build/Products/Release-iphoneos/Concat.app build/Payload/
(cd build && ditto -c -k --keepParent Payload Concat-ios-arm64.ipa)
```
