#!/usr/bin/env bash
# Build bru's FFmpeg for Android as shared libraries (ADR 0039): arm64-v8a, armeabi-v7a, x86_64.
#
#   ANDROID_NDK_HOME=/path/to/ndk tools/ffmpeg/build-android.sh [abi …]
#
# Needs: Android NDK r28 or newer (16 KB page alignment is the default from r28; the linker flag is
# passed anyway), make, curl, readelf (llvm-readelf from the NDK is used when found).
# Output: out/android/<abi>/{lib/*.so,include}, plus configure-args.txt per ABI and SHA256SUMS.
# Every .so is checked: LOAD segments aligned to 16 KB (Google Play, from 1 Feb 2027).
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

: "${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME to an NDK r28+ install}"
API="${ANDROID_API:-24}"
ABIS=("$@")
[[ ${#ABIS[@]} -gt 0 ]] || ABIS=(arm64-v8a armeabi-v7a x86_64)

ndk_major=$(sed -n 's/^Pkg.Revision *= *\([0-9]*\).*/\1/p' "$ANDROID_NDK_HOME/source.properties")
if [[ -z "$ndk_major" || "$ndk_major" -lt 28 ]]; then
  echo "NDK r28 or newer needed (found: ${ndk_major:-unknown})" >&2
  exit 1
fi

case "$(uname -s)" in
  Linux) host=linux-x86_64 ;;
  Darwin) host=darwin-x86_64 ;; # the NDK ships universal binaries under this name
  *) echo "unsupported build host" >&2; exit 1 ;;
esac
TC="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$host"
export READELF="$TC/bin/llvm-readelf"

src=$(fetch_source)

for abi in "${ABIS[@]}"; do
  case "$abi" in
    arm64-v8a) arch=aarch64 cpu=armv8-a triple=aarch64-linux-android extra=() ;;
    armeabi-v7a)
      arch=arm cpu=armv7-a triple=armv7a-linux-androideabi
      extra=(--enable-neon --enable-thumb)
      ;;
    x86_64)
      # Emulator only: plain C (no nasm needed; x86 assembly is not worth it for an emulator).
      arch=x86_64 cpu=x86-64 triple=x86_64-linux-android extra=(--disable-x86asm)
      ;;
    *) echo "unknown ABI $abi" >&2; exit 1 ;;
  esac
  build="$FF_WORK/build-android-$abi"
  prefix="$FF_OUT/android/$abi"
  rm -rf "$build" "$prefix"
  run_configure "$src" "$build" android \
    --prefix="$prefix" \
    --target-os=android \
    --arch="$arch" \
    --cpu="$cpu" \
    --enable-cross-compile \
    --cc="$TC/bin/${triple}${API}-clang" \
    --cxx="$TC/bin/${triple}${API}-clang++" \
    --ar="$TC/bin/llvm-ar" \
    --nm="$TC/bin/llvm-nm" \
    --ranlib="$TC/bin/llvm-ranlib" \
    --strip="$TC/bin/llvm-strip" \
    --sysroot="$TC/sysroot" \
    --disable-stripping \
    --extra-cflags="-O2 -fstack-protector-strong" \
    --extra-ldflags="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -Wl,--build-id=sha1" \
    "${extra[@]}"
  make -C "$build" -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu)"
  make -C "$build" install
  # configure's android target already installs plain names (libavcodec.so, soname without a
  # version), which is how Android loads jniLibs. Keep unstripped copies for crash symbolication
  # and ship stripped ones.
  mkdir -p "$prefix/unstripped"
  for so in "$prefix"/lib/lib*.so; do
    name=$(basename "$so")
    cp "$so" "$prefix/unstripped/$name"
    "$TC/bin/llvm-strip" --strip-unneeded -o "$so" "$prefix/unstripped/$name"
  done
  rm -rf "$prefix/lib/pkgconfig"
  guard_page_size "$prefix/lib"
  cp "$build/configure-args.txt" "$build/configure.out" "$prefix/"
  (cd "$prefix/lib" && for f in *.so; do echo "$(sha256_of "$f")  $f"; done) >"$prefix/SHA256SUMS"
  log "$abi: $(du -ch "$prefix"/lib/*.so | tail -1)"
done
