#!/usr/bin/env bash
# Build bru's FFmpeg for the machine you are on (Linux or macOS), with exactly the phone
# component list. Used to test the C reader on a computer (ADR 0021 test layer 3) and to check the
# configure line and the LGPL guards without a phone toolchain.
#
#   tools/ffmpeg/build-host.sh            # → out/host/{lib,include}, configure-args.txt
#
# Needs: a C compiler, make, nasm (x86_64; or pass --disable-x86asm via FF_EXTRA), curl.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

src=$(fetch_source)
build="$FF_WORK/build-host"
prefix="$FF_OUT/host"
rm -rf "$build" "$prefix"
# shellcheck disable=SC2086
run_configure "$src" "$build" host --prefix="$prefix" ${FF_EXTRA:-}
make -C "$build" -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu)"
make -C "$build" install
cp "$build/configure-args.txt" "$build/configure.out" "$prefix/"
log "done: $prefix"
du -sh "$prefix"/lib/*.so* 2>/dev/null | sort -h || du -sh "$prefix"/lib/*.dylib
