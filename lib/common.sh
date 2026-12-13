# shellcheck shell=bash
# Shared by build-android.sh, build-ios.sh and build-host.sh. Source, do not run.

FF_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../VERSION
source "$FF_ROOT/VERSION"
# shellcheck source=guards.sh
source "$FF_ROOT/lib/guards.sh"

FF_WORK="${FF_WORK:-$FF_ROOT/work}"
FF_OUT="${FF_OUT:-$FF_ROOT/out}"
FF_TARBALL="ffmpeg-${FFMPEG_VERSION}.tar.xz"
FF_URL="https://ffmpeg.org/releases/${FF_TARBALL}"

log() { echo "== $*" >&2; }

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# fetch_source: download the pinned tarball (once), check its SHA-256 (and the GPG signature when
# gpg is available), unpack a fresh tree to $FF_WORK/src, apply changes.diff. Prints the tree path.
fetch_source() {
  mkdir -p "$FF_WORK"
  local tar="$FF_WORK/$FF_TARBALL"
  if [[ ! -f "$tar" ]]; then
    log "downloading $FF_URL"
    curl -fsSL --retry 3 -o "$tar.part" "$FF_URL"
    mv "$tar.part" "$tar"
  fi
  local got
  got=$(sha256_of "$tar")
  if [[ "$got" != "$FFMPEG_SHA256" ]]; then
    echo "SHA-256 mismatch for $tar: got $got, want $FFMPEG_SHA256" >&2
    rm -f "$tar"
    return 1
  fi
  if command -v gpg >/dev/null && [[ "${FF_SKIP_GPG:-0}" != 1 ]]; then
    local gnupg
    gnupg=$(mktemp -d)
    curl -fsSL --retry 3 -o "$tar.asc" "$FF_URL.asc"
    curl -fsSL --retry 3 -o "$FF_WORK/ffmpeg-devel.asc" https://ffmpeg.org/ffmpeg-devel.asc
    GNUPGHOME="$gnupg" gpg --quiet --import "$FF_WORK/ffmpeg-devel.asc" 2>/dev/null
    GNUPGHOME="$gnupg" gpg --with-colons --fingerprint 2>/dev/null | grep -q "^fpr:::::::::${FFMPEG_GPG_FINGERPRINT}:" ||
      { echo "FFmpeg signing key fingerprint changed" >&2; rm -rf "$gnupg"; return 1; }
    GNUPGHOME="$gnupg" gpg --quiet --verify "$tar.asc" "$tar" 2>/dev/null ||
      { echo "GPG signature of $tar does not verify" >&2; rm -rf "$gnupg"; return 1; }
    rm -rf "$gnupg"
  fi
  rm -rf "$FF_WORK/src"
  mkdir -p "$FF_WORK/src"
  tar -xJf "$tar" -C "$FF_WORK/src" --strip-components=1
  if [[ -s "$FF_ROOT/changes.diff" ]]; then
    log "applying changes.diff"
    (cd "$FF_WORK/src" && patch -p1 <"$FF_ROOT/changes.diff")
  fi
  echo "$FF_WORK/src"
}

# component_args <platform>: --enable-<kind>=<name> for every line of components.txt that applies.
component_args() {
  local platform="$1" kind name
  guard_components "$FF_ROOT/components.txt" || return 1
  while read -r kind name _; do
    [[ -z "$kind" || "$kind" == \#* ]] && continue
    case "$kind" in
      hwaccel-ios) [[ "$platform" == ios ]] && echo "--enable-hwaccel=$name" ;;
      *) echo "--enable-$kind=$name" ;;
    esac
  done <"$FF_ROOT/components.txt"
}

# The flags every platform shares (ADR 0039 "Flags"). Shared libraries, nothing autodetected.
BASE_FLAGS=(
  --disable-everything
  --disable-programs
  --disable-doc
  --disable-network
  --disable-autodetect
  --disable-avdevice
  --disable-avfilter
  --enable-shared
  --disable-static
  --enable-pic
)
# Not --enable-small (-Os would slow the software decoders) and not --disable-debug (the unstripped
# copies are kept next to the release for crash symbolication; the shipped ones are stripped).

# configure_args <platform>: the full, deterministic argument list (also written to the release).
configure_args() {
  local platform="$1"
  printf '%s\n' "${BASE_FLAGS[@]}"
  case "$platform" in
    ios) printf '%s\n' --enable-videotoolbox --enable-audiotoolbox ;;
    android | host) ;;
    *) echo "unknown platform $platform" >&2; return 1 ;;
  esac
  component_args "$platform"
}

# run_configure <src> <build dir> <platform> <extra args…>: guard, configure, guard again.
run_configure() {
  local src="$1" build="$2" platform="$3"
  shift 3
  local args=()
  mapfile -t args < <(configure_args "$platform")
  args+=("$@")
  guard_args "${args[@]}" || return 1
  mkdir -p "$build"
  printf '%s\n' "${args[@]}" >"$build/configure-args.txt"
  log "configure ($platform) in $build"
  (cd "$build" && "$src/configure" "${args[@]}" | tee configure.out) || {
    echo "configure failed; see $build/ffbuild/config.log" >&2
    return 1
  }
  guard_configured "$build" "$build/configure.out"
}
