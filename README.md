# brucast-ffmpeg

The build scripts for the FFmpeg libraries inside **bru** (a casting app for iPhone and Android,
https://brucast.app). The scripts are kept in bru's app repository under `tools/ffmpeg/` and
copied unchanged to this public repository, `brucast-ffmpeg`. "ADR" numbers in the files refer to
bru's internal design records.

bru uses FFmpeg **only to read** files the phone cannot read itself: it opens containers (MKV,
WebM, AVI, WMV/ASF, FLV, MPEG-PS/TS, Ogg), decodes a few sound and picture formats the phone has no
decoder for, and decodes picture subtitles for burning in. Writing and encoding stay with the
phone's own frameworks (AVFoundation / VideoToolbox on iOS, Media3 / MediaCodec on Android).

## Licence

This software uses code of [FFmpeg](https://ffmpeg.org) licensed under the
[LGPLv2.1](https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html), and its source can be
downloaded here. bru does not own FFmpeg. FFmpeg is a trademark of Fabrice Bellard, originator of
the FFmpeg project.

The build is **LGPL version 2.1 or later only**:

- no `--enable-gpl`, no `--enable-nonfree`, no `--enable-version3`, no external libraries;
- shared (dynamic) libraries with their standard names (`libavcodec`, `libavformat`, `libavutil`,
  `libswresample`, `libswscale`);
- `lib/guards.sh` refuses to build otherwise, and checks that `configure` printed
  `License: LGPL version 2.1 or later`.

The scripts in this repository are offered under the same licence (LGPL-2.1-or-later); the full
text is in `LICENSE`.

### Written source offer

For every bru release that contains FFmpeg, the matching tag of this repository (`v<ffmpeg
version>-<build>`, e.g. `v8.1.4-1`) has a GitHub release with:

1. the exact FFmpeg source tarball, as downloaded from ffmpeg.org (SHA-256 in `VERSION`),
2. `changes.diff`, our changes to FFmpeg (empty: we use FFmpeg unchanged),
3. these build scripts and `components.txt`, and the full `configure` line per platform and ABI
   (`configure-args.txt`),
4. the built libraries and their SHA-256 checksums.

These releases stay available for at least three years after the last bru version that used them.
If a link no longer works, write to support@brucast.app and we send the same files, for no more
than the cost of sending them.

### Replacing the library with your own

You may change FFmpeg and use your changed version with bru:

- **Android:** the libraries are ordinary shared objects in the app (`lib/<abi>/libavcodec.so`
  …). Build your version with `build-android.sh` (same configure line, plus your changes in
  `changes.diff`), replace the `.so` files in the APK, and sign the APK with your own key
  (`apksigner`). bru calls only FFmpeg's public API, so any version with the same major library
  versions works.
- **iOS:** each library is a dynamic framework in the app bundle
  (`Frameworks/libavcodec.framework` …). Build your version with `build-ios.sh` on a Mac, replace
  the framework binaries in the app bundle, and re-sign the app for your own device with your
  Apple developer certificate (`codesign`), e.g. through Xcode or a re-signing tool.

bru's terms do not forbid reverse engineering or modifying the FFmpeg parts for debugging such
changes.

## What is built

- **Version:** FFmpeg 8.1.4 (see `VERSION`; tarball SHA-256 and GPG signature checked).
- **Components:** exactly the list in `components.txt`, on top of `--disable-everything`.
- **Left out on purpose:** the AC-3/E-AC-3 decoders (bru uses only the phone's own system
  decoders for Dolby sound), and the DTS and TrueHD/MLP decoders (bru passes that sound through
  to the TV untouched, or says plainly it cannot play it). All encoders, muxers, filters, devices,
  network protocols and programs.
- **Platforms:** Android arm64-v8a, armeabi-v7a, x86_64 (NDK r28+, 16 KB page alignment checked
  with `readelf`); iOS arm64 device and arm64 simulator as `.xcframework`s of dynamic frameworks.

## Build

```sh
./build-host.sh                                   # this computer (Linux/macOS), for tests
ANDROID_NDK_HOME=/path/to/ndk-r28 ./build-android.sh   # → out/android/<abi>/lib/*.so
./build-ios.sh                                    # macOS + Xcode → out/ios/*.xcframework
./check-16k.sh out/android/arm64-v8a/lib          # 16 KB page alignment (also run by build-android.sh)
bash test/guards.test.sh                          # the licence guards (no download needed)
```

`FF_WORK` and `FF_OUT` move the work and output folders (defaults `work/` and `out/`).

Status (2026-12-13): `build-host.sh` was run on Linux x86_64 (configure line accepted, licence line
`LGPL version 2.1 or later`, no encoder or muxer, the forbidden decoders absent). `build-android.sh`
and `build-ios.sh` have not been run yet: the first runs are on the public repository's workflow
(`.github/workflows/build.yml`) or on a machine with the NDK / a Mac.
