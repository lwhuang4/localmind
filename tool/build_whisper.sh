#!/bin/bash
# Builds android/app/src/main/jniLibs/arm64-v8a/liblmwhisper.so: whisper.cpp (MIT, pinned commit, with PerfTrack's
# one-line patch: the clip-sized window is set before language detection too) + the JNI wrapper in android/whisper
# (ported from PerfTrack phone/android/jni/ptwhisper.c). With WHISPER_CLI=1 it also builds whisper-cli for a speed
# test on the phone over adb. Needs the Android SDK (NDK 28.2.13676358, CMake 3.22.1): source
# /Volumes/MacEnter/local/sdk/env.sh first.
set -euo pipefail
PIN=c1a24047871444999b79f5e8612828f45881ae12
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${WHISPER_SRC:-/Volumes/MacEnter/local/whisper-work/whisper.cpp}"
BUILD="${WHISPER_BUILD:-/Volumes/MacEnter/local/whisper-work/build-arm64}"
if [ ! -d "$SRC/.git" ]; then
  git clone -q https://github.com/ggml-org/whisper.cpp.git "$SRC"
fi
git -C "$SRC" checkout -q "$PIN" -- . 2>/dev/null || git -C "$SRC" checkout -q "$PIN"
[ "$(git -C "$SRC" rev-parse HEAD)" = "$PIN" ] || git -C "$SRC" checkout -q "$PIN"
[ "$(git -C "$SRC" rev-parse HEAD)" = "$PIN" ] || { echo "whisper.cpp must be at $PIN" >&2; exit 1; }
MARK='// PerfTrack: sized window for language detection'
AT='    // auto-detect language if not specified'
if ! grep -qF "$MARK" "$SRC/src/whisper.cpp"; then
  grep -qF "$AT" "$SRC/src/whisper.cpp" || { echo "whisper.cpp changed: can't apply the window patch" >&2; exit 1; }
  python3 - "$SRC/src/whisper.cpp" "$AT" "$MARK" <<'PY'
import sys
p, at, mark = sys.argv[1:]
s = open(p, encoding='utf-8').read()
s = s.replace(at, '    state->exp_n_audio_ctx = params.audio_ctx;   ' + mark + '\n' + at, 1)
open(p, 'w', encoding='utf-8').write(s)
PY
  echo "patched whisper.cpp: sized window for language detection"
fi
NDK="$ANDROID_HOME/ndk/28.2.13676358"
CMAKE="$ANDROID_HOME/cmake/3.22.1/bin/cmake"
NINJA="$ANDROID_HOME/cmake/3.22.1/bin/ninja"
ARGS=(-G Ninja -DCMAKE_MAKE_PROGRAM="$NINJA" -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake"
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-26 -DANDROID_STL=c++_static -DCMAKE_BUILD_TYPE=Release
  --log-level=WARNING)
"$CMAKE" "${ARGS[@]}" -S "$ROOT/android/whisper" -B "$BUILD" -DWHISPER_SRC="$SRC"
"$CMAKE" --build "$BUILD" --target lmwhisper -- -j8
STRIP="$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-strip"
OUT="$ROOT/android/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$OUT"
"$STRIP" --strip-unneeded -o "$OUT/liblmwhisper.so" "$BUILD/liblmwhisper.so"
ls -l "$OUT/liblmwhisper.so"
if [ "${WHISPER_CLI:-0}" = 1 ]; then
  "$CMAKE" "${ARGS[@]}" -S "$SRC" -B "$BUILD-cli" -DBUILD_SHARED_LIBS=OFF -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF \
    -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16 -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF
  "$CMAKE" --build "$BUILD-cli" --target whisper-cli -- -j8
  "$STRIP" --strip-unneeded -o "$BUILD-cli/whisper-cli.stripped" "$BUILD-cli/bin/whisper-cli"
  ls -l "$BUILD-cli/whisper-cli.stripped"
fi
