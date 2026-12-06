#!/bin/bash
# Builds android/app/src/main/jniLibs/arm64-v8a/liblmaec3.so: WebRTC AEC3 (the pinned Enaium/webrtc-aec3
# checkout, BSD-3-Clause) + the JNI bridge in android/aec3 (ported from PerfTrack phone/android/aec3, #663).
# Needs the Android SDK (NDK 28.2.13676358, CMake 3.22.1): source /Volumes/MacEnter/local/sdk/env.sh first.
set -euo pipefail
PIN=4252234fc2101396d30820ada8c9fc28050cc697
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${AEC3_SRC:-/Volumes/MacEnter/local/aec3-work/webrtc-aec3}"
BUILD="${AEC3_BUILD:-/Volumes/MacEnter/local/aec3-work/build-arm64}"
if [ ! -d "$SRC/.git" ]; then
  git clone -q https://github.com/Enaium/webrtc-aec3.git "$SRC"
fi
git -C "$SRC" checkout -q "$PIN"
[ "$(git -C "$SRC" rev-parse HEAD)" = "$PIN" ] || { echo "AEC3 checkout must be at $PIN" >&2; exit 1; }
[ -z "$(git -C "$SRC" status --porcelain -- src)" ] || { echo "AEC3 source has local changes" >&2; exit 1; }
NDK="$ANDROID_HOME/ndk/28.2.13676358"
CMAKE="$ANDROID_HOME/cmake/3.22.1/bin/cmake"
NINJA="$ANDROID_HOME/cmake/3.22.1/bin/ninja"
"$CMAKE" -G Ninja -S "$ROOT/android/aec3" -B "$BUILD" -DCMAKE_MAKE_PROGRAM="$NINJA" \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" -DANDROID_ABI=arm64-v8a \
  -DANDROID_PLATFORM=android-26 -DANDROID_STL=c++_static -DCMAKE_BUILD_TYPE=Release \
  -DAEC3_SRC="$SRC" --log-level=WARNING
"$CMAKE" --build "$BUILD" --target lmaec3 -- -j8
OUT="$ROOT/android/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$OUT"
"$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-strip" --strip-unneeded -o "$OUT/liblmaec3.so" "$BUILD/liblmaec3.so"
ls -l "$OUT/liblmaec3.so"
