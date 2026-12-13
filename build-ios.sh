#!/usr/bin/env bash
# Build bru's FFmpeg for iOS as dynamic frameworks packed into one .xcframework per library
# (ADR 0039): arm64 device + arm64 simulator.
#
#   tools/ffmpeg/build-ios.sh        # macOS with Xcode only
#
# UNTESTED: written on Linux (2026-12-13) without a Mac. The first run on a Mac (or the public
# repo's macOS workflow) is its test; expect small fixes (install names, Info.plist keys).
#
# Output: out/ios/<Library>.xcframework for libavcodec, libavformat, libavutil, libswresample,
# libswscale; configure-args per slice; SHA256SUMS of the zipped xcframeworks.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

[[ "$(uname -s)" == Darwin ]] || { echo "build-ios.sh needs macOS and Xcode" >&2; exit 1; }
MIN_IOS="${IOS_DEPLOYMENT_TARGET:-15.1}"
LIBS=(libavutil libswresample libswscale libavcodec libavformat)

src=$(fetch_source)
rm -rf "$FF_OUT/ios"
mkdir -p "$FF_OUT/ios"

build_slice() {
  local slice="$1" sdk target
  case "$slice" in
    device) sdk=iphoneos target="arm64-apple-ios${MIN_IOS}" ;;
    simulator) sdk=iphonesimulator target="arm64-apple-ios${MIN_IOS}-simulator" ;;
  esac
  local sysroot cc build prefix
  sysroot=$(xcrun --sdk "$sdk" --show-sdk-path)
  cc="$(xcrun --sdk "$sdk" -f clang)"
  build="$FF_WORK/build-ios-$slice"
  prefix="$FF_OUT/ios/$slice"
  rm -rf "$build" "$prefix"
  run_configure "$src" "$build" ios \
    --prefix="$prefix" \
    --target-os=darwin \
    --arch=arm64 \
    --enable-cross-compile \
    --cc="$cc" \
    --sysroot="$sysroot" \
    --disable-stripping \
    --extra-cflags="-target $target -O2" \
    --extra-ldflags="-target $target -Wl,-headerpad_max_install_names" \
    --install-name-dir='@rpath'
  make -C "$build" -j"$(sysctl -n hw.ncpu)"
  make -C "$build" install
  cp "$build/configure-args.txt" "$build/configure.out" "$prefix/"
}

# One dynamic .framework per library and slice: the binary, its public headers, an Info.plist,
# install name @rpath/<Lib>.framework/<Lib>, and dependent libraries rewritten to the same form.
make_framework() {
  local slice="$1" lib="$2"
  local prefix="$FF_OUT/ios/$slice" fw="$FF_OUT/ios/frameworks/$slice/$lib.framework"
  mkdir -p "$fw/Headers"
  local dylib
  dylib=$(ls "$prefix/lib/$lib".*.dylib | head -1)
  cp "$dylib" "$fw/$lib"
  install_name_tool -id "@rpath/$lib.framework/$lib" "$fw/$lib"
  local dep base
  for dep in $(otool -L "$fw/$lib" | awk 'NR > 1 { print $1 }' | grep '@rpath/lib'); do
    base=$(basename "$dep" | cut -d. -f1)
    install_name_tool -change "$dep" "@rpath/$base.framework/$base" "$fw/$lib"
  done
  cp -R "$prefix/include/$lib/." "$fw/Headers/"
  local version
  version="$FFMPEG_VERSION"
  cat >"$fw/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$lib</string>
  <key>CFBundleIdentifier</key><string>org.ffmpeg.$lib</string>
  <key>CFBundleName</key><string>$lib</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>MinimumOSVersion</key><string>$MIN_IOS</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$([[ $slice == device ]] && echo iPhoneOS || echo iPhoneSimulator)</string></array>
</dict>
</plist>
PLIST
  # Keep the dSYM-able unstripped binary aside, strip the shipped one (local symbols only).
  mkdir -p "$FF_OUT/ios/unstripped/$slice"
  cp "$fw/$lib" "$FF_OUT/ios/unstripped/$slice/$lib"
  xcrun strip -x "$fw/$lib"
}

for slice in device simulator; do
  build_slice "$slice"
  for lib in "${LIBS[@]}"; do make_framework "$slice" "$lib"; done
done

cd "$FF_OUT/ios"
: >SHA256SUMS
for lib in "${LIBS[@]}"; do
  xcodebuild -create-xcframework \
    -framework "frameworks/device/$lib.framework" \
    -framework "frameworks/simulator/$lib.framework" \
    -output "$lib.xcframework"
  ditto -c -k --keepParent "$lib.xcframework" "$lib.xcframework.zip"
  echo "$(sha256_of "$lib.xcframework.zip")  $lib.xcframework.zip" >>SHA256SUMS
done
log "done: $FF_OUT/ios"
