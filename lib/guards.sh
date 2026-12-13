# shellcheck shell=bash
# LGPL-2.1-only guards for bru's FFmpeg build (ADR 0039, ADR 0021, decisions of 2026-12-13).
# Sourced by the build scripts and by test/guards.test.sh. Pure bash: no source tree needed for
# guard_args; guard_configured needs a configured build directory.

# Decoders that must never be in bru's FFmpeg (Dolby: system decoders only; DTS/TrueHD: none of
# our own in 1.0, decoding later only behind the remote flag convert.dtsDecode).
FORBIDDEN_DECODERS=(ac3 eac3 ac3_fixed ac3_at eac3_at dca truehd mlp)

# configure switches that would change the licence or the shape of the build.
FORBIDDEN_FLAGS=(
  --enable-gpl
  --enable-nonfree
  --enable-version3
  --enable-static
  --disable-shared
  --enable-avfilter
  --enable-avdevice
  --enable-network
  --enable-encoders
  --enable-muxers
)

guard_fail() {
  echo "LGPL guard: $*" >&2
  return 1
}

# guard_args <configure args…>: refuse forbidden switches, external libraries, encoders, muxers and
# the forbidden decoders before configure even runs.
guard_args() {
  local a name f d
  for a in "$@"; do
    for f in "${FORBIDDEN_FLAGS[@]}"; do
      [[ "$a" == "$f" ]] && { guard_fail "forbidden switch $a"; return 1; }
    done
    case "$a" in
      # No external libraries at all: several are GPL (x264, x265, xvid, vidstab, rubberband),
      # some nonfree (fdk-aac), some LGPL-3 (opencore-amr). bru needs none of them.
      --enable-lib*) guard_fail "external library $a"; return 1 ;;
      --enable-encoder=* | --enable-muxer=* | --enable-filter=* | --enable-outdev=* | --enable-indev=*)
        guard_fail "writing/filter component $a (writing stays with the platform)"; return 1 ;;
      --enable-decoder=*)
        name=${a#--enable-decoder=}
        IFS=',' read -r -a parts <<<"$name"
        for d in "${parts[@]}"; do
          for f in "${FORBIDDEN_DECODERS[@]}"; do
            [[ "$d" == "$f" ]] && { guard_fail "forbidden decoder $d (ADR 0021, decisions of 2026-12-13)"; return 1; }
          done
        done
        ;;
    esac
  done
  # Must start from nothing, so a new FFmpeg release cannot add components silently.
  local has_nothing=0
  for a in "$@"; do [[ "$a" == "--disable-everything" ]] && has_nothing=1; done
  [[ $has_nothing == 1 ]] || { guard_fail "--disable-everything missing"; return 1; }
  return 0
}

# guard_components <components.txt>: the contract file itself must not list a forbidden decoder.
guard_components() {
  local file="$1" kind name f
  while read -r kind name _; do
    [[ -z "$kind" || "$kind" == \#* ]] && continue
    if [[ "$kind" == "decoder" ]]; then
      for f in "${FORBIDDEN_DECODERS[@]}"; do
        [[ "$name" == "$f" ]] && { guard_fail "$file lists forbidden decoder $name"; return 1; }
      done
    fi
    case "$kind" in
      demuxer | decoder | parser | bsf | protocol | hwaccel-ios) ;;
      *) guard_fail "$file: unknown kind '$kind'"; return 1 ;;
    esac
  done <"$file"
}

# guard_configured <build dir> <configure stdout log>: after configure, check what it decided.
guard_configured() {
  local dir="$1" log="$2" f upper
  grep -q '^License: LGPL version 2.1 or later$' "$log" ||
    { guard_fail "configure did not print 'License: LGPL version 2.1 or later'"; return 1; }
  for f in GPL NONFREE VERSION3; do
    grep -q "^#define CONFIG_${f} 0$" "$dir/config.h" ||
      { guard_fail "CONFIG_${f} is not 0 in config.h"; return 1; }
  done
  for f in "${FORBIDDEN_DECODERS[@]}"; do
    upper=$(echo "$f" | tr '[:lower:]' '[:upper:]')
    if grep -q "^#define CONFIG_${upper}_DECODER 1$" "$dir/config_components.h"; then
      guard_fail "decoder $f got enabled"
      return 1
    fi
  done
  if grep -Eq '^#define CONFIG_[A-Z0-9_]+_(ENCODER|MUXER) 1$' "$dir/config_components.h"; then
    guard_fail "an encoder or muxer got enabled:"
    grep -E '^#define CONFIG_[A-Z0-9_]+_(ENCODER|MUXER) 1$' "$dir/config_components.h" >&2
    return 1
  fi
  return 0
}

# guard_page_size <lib dir>: every LOAD segment of every .so aligned to at least 16 KB (Google
# Play requires 16 KB page support for updates from 1 Feb 2027).
guard_page_size() {
  local dir="$1" so bad=0 align
  local readelf_bin="${READELF:-readelf}"
  shopt -s nullglob
  local libs=("$dir"/*.so)
  shopt -u nullglob
  [[ ${#libs[@]} -gt 0 ]] || { guard_fail "no .so files in $dir"; return 1; }
  for so in "${libs[@]}"; do
    while read -r align; do
      # readelf prints the alignment as 0x4000 (16 KB) or larger; anything smaller fails.
      if (( align < 0x4000 )); then
        echo "  $so: LOAD alignment $(printf '0x%x' "$align") < 0x4000" >&2
        bad=1
      fi
    done < <("$readelf_bin" -lW "$so" | awk '$1 == "LOAD" { print $NF }')
  done
  [[ $bad == 0 ]] || { guard_fail "16 KB page alignment check failed"; return 1; }
  echo "16 KB page alignment: ok (${#libs[@]} libraries in $dir)"
}
