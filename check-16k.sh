#!/usr/bin/env bash
# Check that every .so in the given folders has LOAD segments aligned to at least 16 KB.
#   tools/ffmpeg/check-16k.sh out/android/arm64-v8a/lib [more dirs …]
# READELF=/path/to/llvm-readelf overrides the readelf used.
set -euo pipefail
source "$(dirname "$0")/lib/guards.sh"
[[ $# -gt 0 ]] || { echo "usage: $0 <lib dir> [...]" >&2; exit 2; }
status=0
for d in "$@"; do guard_page_size "$d" || status=1; done
exit $status
