#!/usr/bin/env bash
# Tests for lib/guards.sh and the configure line (no FFmpeg source needed; runs in milliseconds).
#   bash tools/ffmpeg/test/guards.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/../lib/common.sh"

pass=0
failures=0
ok() { pass=$((pass + 1)); }
bad() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
expect_ok() { local name="$1"; shift; if "$@" 2>/dev/null; then ok; else bad "$name"; fi; }
expect_fail() { local name="$1"; shift; if "$@" 2>/dev/null; then bad "$name"; else ok; fi; }

mapfile -t android < <(configure_args android)
mapfile -t ios < <(configure_args ios)

# The generated lines pass the guard.
expect_ok "android args pass" guard_args "${android[@]}"
expect_ok "ios args pass" guard_args "${ios[@]}"
expect_ok "components.txt passes" guard_components "$FF_ROOT/components.txt"

# Licence and shape switches are refused.
for f in --enable-gpl --enable-nonfree --enable-version3 --enable-static --disable-shared \
  --enable-avfilter --enable-network --enable-libx264 --enable-libfdk-aac --enable-libopencore-amrnb \
  --enable-encoder=aac --enable-muxer=mp4 --enable-filter=scale; do
  expect_fail "refuses $f" guard_args "${android[@]}" "$f"
done

# The decoders ruled out (ADR 0021): Dolby only through system decoders, no DTS/TrueHD.
for d in ac3 eac3 ac3_fixed ac3_at eac3_at dca truehd mlp; do
  expect_fail "refuses decoder $d" guard_args "${android[@]}" "--enable-decoder=$d"
  expect_fail "refuses decoder $d in a list" guard_args "${android[@]}" "--enable-decoder=flac,$d"
done
expect_fail "needs --disable-everything" guard_args --enable-shared --enable-decoder=flac

# None of them is in the generated lines, and the hwaccels are iOS-only.
for d in ac3 eac3 dca truehd mlp; do
  printf '%s\n' "${android[@]}" "${ios[@]}" | grep -qx -- "--enable-decoder=$d" && bad "decoder $d in configure line" || ok
done
printf '%s\n' "${android[@]}" | grep -q -- '--enable-hwaccel=' && bad "hwaccel on android" || ok
printf '%s\n' "${ios[@]}" | grep -qx -- '--enable-hwaccel=h264_videotoolbox' && ok || bad "ios hwaccel missing"
printf '%s\n' "${ios[@]}" | grep -qx -- '--enable-videotoolbox' && ok || bad "ios videotoolbox missing"

# A components file with a forbidden decoder is refused.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf 'demuxer matroska\ndecoder dca\n' >"$tmp/components.txt"
expect_fail "components with dca" guard_components "$tmp/components.txt"
printf 'encoder aac\n' >"$tmp/components.txt"
expect_fail "components with unknown kind" guard_components "$tmp/components.txt"

# guard_configured reads configure's own verdict.
mkdir -p "$tmp/b"
printf 'License: LGPL version 2.1 or later\n' >"$tmp/b/configure.out"
printf '#define CONFIG_GPL 0\n#define CONFIG_NONFREE 0\n#define CONFIG_VERSION3 0\n' >"$tmp/b/config.h"
printf '#define CONFIG_FLAC_DECODER 1\n#define CONFIG_AC3_DECODER 0\n#define CONFIG_AAC_ENCODER 0\n' >"$tmp/b/config_components.h"
expect_ok "clean configure passes" guard_configured "$tmp/b" "$tmp/b/configure.out"
printf 'License: GPL version 2 or later\n' >"$tmp/b/gpl.out"
expect_fail "GPL licence line fails" guard_configured "$tmp/b" "$tmp/b/gpl.out"
printf '#define CONFIG_DCA_DECODER 1\n' >>"$tmp/b/config_components.h"
expect_fail "dca enabled fails" guard_configured "$tmp/b" "$tmp/b/configure.out"
printf '#define CONFIG_FLAC_DECODER 1\n#define CONFIG_MP4_MUXER 1\n' >"$tmp/b/config_components.h"
expect_fail "muxer enabled fails" guard_configured "$tmp/b" "$tmp/b/configure.out"

# guard_page_size with a stand-in readelf.
mkdir -p "$tmp/lib16" "$tmp/lib4"
touch "$tmp/lib16/libavcodec.so" "$tmp/lib4/libavcodec.so"
cat >"$tmp/readelf" <<'EOF'
#!/usr/bin/env bash
case "$2" in
  */lib16/*) echo "  LOAD 0x000000 0x0 0x0 0x1000 0x1000 R E 0x4000"; echo "  LOAD 0x004000 0x4000 0x4000 0x10 0x10 RW 0x10000" ;;
  */lib4/*) echo "  LOAD 0x000000 0x0 0x0 0x1000 0x1000 R E 0x4000"; echo "  LOAD 0x001000 0x1000 0x1000 0x10 0x10 RW 0x1000" ;;
esac
EOF
chmod +x "$tmp/readelf"
expect_ok "16 KB aligned passes" env READELF="$tmp/readelf" bash -c "source '$FF_ROOT/lib/guards.sh'; guard_page_size '$tmp/lib16' >/dev/null"
expect_fail "4 KB aligned fails" env READELF="$tmp/readelf" bash -c "source '$FF_ROOT/lib/guards.sh'; guard_page_size '$tmp/lib4'"
expect_fail "empty dir fails" bash -c "source '$FF_ROOT/lib/guards.sh'; guard_page_size '$tmp'"

echo "ffmpeg guards: $pass passed, $failures failed"
[[ $failures == 0 ]]
