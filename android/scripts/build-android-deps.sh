#!/bin/bash
# Build static libvpx / libyuv / opus / libsodium for Android arm64-v8a (API 24),
# producing android/deps/{include,lib} consumed by libs/scrap/build.rs via
# ANDROID_DEPS_DIR and android/deps/vcpkg-shim consumed by magnum-opus via
# VCPKG_ROOT.
#
# Environment (auto-detected when unset):
#   ANDROID_HOME      Android SDK dir (default: ~/.miragedesk-android/sdk)
#   ANDROID_NDK_HOME  Android NDK dir (default: latest under $ANDROID_HOME/ndk)
#   ANDROID_API       Android API level (default: 24)
set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
ANDROID_DIR="$(cd "$SCRIPTDIR/.." && pwd)"
REPO_ROOT="$(cd "$ANDROID_DIR/.." && pwd)"

ANDROID_API="${ANDROID_API:-24}"
LIBVPX_VERSION="1.16.0"
OPUS_VERSION="1.6.1"

detect_sdk() {
  if [ -n "${ANDROID_HOME:-}" ] && [ -d "$ANDROID_HOME" ]; then
    return 0
  fi
  for d in \
    "$HOME/.miragedesk-android/sdk" \
    "$HOME/Library/Android/sdk" \
    "$HOME/Android/Sdk" \
    "/opt/android-sdk"; do
    if [ -d "$d" ]; then
      ANDROID_HOME="$d"
      return 0
    fi
  done
  return 1
}

detect_ndk() {
  if [ -n "${ANDROID_NDK_HOME:-}" ] && [ -d "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt" ]; then
    return 0
  fi
  if [ -n "${ANDROID_NDK_ROOT:-}" ] && [ -d "$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt" ]; then
    ANDROID_NDK_HOME="$ANDROID_NDK_ROOT"
    return 0
  fi
  if [ -n "${ANDROID_HOME:-}" ] && [ -d "$ANDROID_HOME/ndk" ]; then
    local latest
    latest="$(ls -1d "$ANDROID_HOME/ndk/"* 2>/dev/null | sort -V | tail -n 1 || true)"
    if [ -n "$latest" ] && [ -d "$latest/toolchains/llvm/prebuilt" ]; then
      ANDROID_NDK_HOME="$latest"
      return 0
    fi
  fi
  return 1
}

detect_sdk || true
if ! detect_ndk; then
  echo "ERROR: ANDROID_NDK_HOME not found. Set ANDROID_HOME or ANDROID_NDK_HOME." >&2
  exit 1
fi

CMAKE_BIN="$(command -v cmake || true)"
if [ -z "$CMAKE_BIN" ] && [ -n "${ANDROID_HOME:-}" ] && [ -d "$ANDROID_HOME/cmake" ]; then
  CMAKE_DIR="$(ls -1d "$ANDROID_HOME/cmake/"*/bin 2>/dev/null | sort -V | tail -n 1 || true)"
  [ -n "$CMAKE_DIR" ] && export PATH="$CMAKE_DIR:$PATH"
  CMAKE_BIN="$(command -v cmake || true)"
fi
[ -n "$CMAKE_BIN" ] || { echo "ERROR: cmake not found (install SDK cmake;3.22.1 or cmake)." >&2; exit 1; }
NINJA_BIN="$(command -v ninja || true)"
GENERATOR_ARGS=()
if [ -n "$NINJA_BIN" ]; then
  GENERATOR_ARGS=(-G Ninja)
fi

PREBUILT="$(ls -1d "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/"* | head -n 1)"
LLVM="$PREBUILT/bin"
CLANG="$LLVM/aarch64-linux-android${ANDROID_API}-clang"
CLANGXX="$LLVM/aarch64-linux-android${ANDROID_API}-clang++"
AR="$LLVM/llvm-ar"
RANLIB="$LLVM/llvm-ranlib"
STRIP_BIN="$LLVM/llvm-strip"
TOOLCHAIN_CMAKE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake"

[ -x "$CLANG" ] || { echo "ERROR: missing $CLANG" >&2; exit 1; }

if [ "$(uname -s)" = "Darwin" ]; then
  JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
else
  JOBS="$(nproc 2>/dev/null || echo 4)"
fi

echo "INFO: ANDROID_NDK_HOME=$ANDROID_NDK_HOME (API $ANDROID_API)"
echo "INFO: cmake=$CMAKE_BIN jobs=$JOBS"

DEPS="$ANDROID_DIR/deps"
WORK="$ANDROID_DIR/.deps-work"
rm -rf "$WORK"
mkdir -p "$WORK" "$DEPS/include" "$DEPS/lib"

# --- libsodium (vendored in repo) -------------------------------------------
if [ ! -f "$DEPS/lib/libsodium.a" ]; then
  echo "=== Building libsodium (arm64-v8a) ==="
  SODIUM_SRC="$REPO_ROOT/libs/libsodium-sys/libsodium"
  SODIUM_BUILD="$WORK/libsodium-build"
  mkdir -p "$SODIUM_BUILD"
  (
    cd "$SODIUM_BUILD"
    export CC="$CLANG"
    export CXX="$CLANGXX"
    export AR="$AR"
    export RANLIB="$RANLIB"
    export STRIP="$STRIP_BIN"
    export CFLAGS="-O2 -fPIC"
    "$SODIUM_SRC/configure" \
      --host=aarch64-linux-android \
      --enable-static --disable-shared --disable-pie \
      --prefix="$DEPS"
    make -j"$JOBS"
    make install
  )
fi
cp -f "$DEPS/lib/libsodium.a" "$DEPS/lib/liblibsodium.a"

# --- opus (CMake) -----------------------------------------------------------
if [ ! -f "$DEPS/lib/libopus.a" ]; then
  echo "=== Building opus ${OPUS_VERSION} (arm64-v8a) ==="
  OPUS_SRC="$WORK/opus-${OPUS_VERSION}"
  curl -fSL --retry 3 -o "$WORK/opus.tar.gz" \
    "https://github.com/xiph/opus/archive/v${OPUS_VERSION}.tar.gz"
  tar -xzf "$WORK/opus.tar.gz" -C "$WORK"
  rm -f "$WORK/opus.tar.gz"
  OPUS_BUILD="$WORK/opus-build"
  "$CMAKE_BIN" -S "$OPUS_SRC" -B "$OPUS_BUILD" "${GENERATOR_ARGS[@]}" \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_CMAKE" \
    -DANDROID_ABI=arm64-v8a \
    -DANDROID_PLATFORM="android-${ANDROID_API}" \
    -DANDROID_STL=c++_shared \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DOPUS_BUILD_TESTING=OFF \
    -DOPUS_BUILD_PROGRAMS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_INSTALL_PREFIX="$DEPS"
  "$CMAKE_BIN" --build "$OPUS_BUILD" --parallel "$JOBS"
  "$CMAKE_BIN" --install "$OPUS_BUILD"
  rm -rf "$OPUS_SRC" "$OPUS_BUILD"
fi

# --- libyuv (CMake) ---------------------------------------------------------
if [ ! -f "$DEPS/lib/libyuv.a" ]; then
  echo "=== Building libyuv (arm64-v8a) ==="
  YUV_SRC="$WORK/libyuv"
  mkdir -p "$YUV_SRC"
  curl -fSL --retry 3 -o "$WORK/libyuv.tar.gz" \
    "https://github.com/lemenkov/libyuv/archive/refs/heads/main.tar.gz"
  tar -xzf "$WORK/libyuv.tar.gz" -C "$YUV_SRC" --strip-components=1
  rm -f "$WORK/libyuv.tar.gz"
  YUV_BUILD="$WORK/libyuv-build"
  "$CMAKE_BIN" -S "$YUV_SRC" -B "$YUV_BUILD" "${GENERATOR_ARGS[@]}" \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_CMAKE" \
    -DANDROID_ABI=arm64-v8a \
    -DANDROID_PLATFORM="android-${ANDROID_API}" \
    -DANDROID_STL=c++_shared \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DTEST=OFF \
    -DCAN_COMPILE_SME=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_INSTALL_PREFIX="$DEPS"
  "$CMAKE_BIN" --build "$YUV_BUILD" --target yuv --parallel "$JOBS"
  cp -f "$YUV_BUILD/libyuv.a" "$DEPS/lib/libyuv.a"
  cp -rf "$YUV_SRC/include/"* "$DEPS/include/"
  rm -rf "$YUV_SRC" "$YUV_BUILD"
fi

# --- libvpx (autotools) -----------------------------------------------------
if [ ! -f "$DEPS/lib/libvpx.a" ]; then
  echo "=== Building libvpx ${LIBVPX_VERSION} (arm64-v8a) ==="
  VPX_SRC="$WORK/libvpx-${LIBVPX_VERSION}"
  curl -fSL --retry 3 -o "$WORK/libvpx.tar.gz" \
    "https://github.com/webmproject/libvpx/archive/refs/tags/v${LIBVPX_VERSION}.tar.gz"
  tar -xzf "$WORK/libvpx.tar.gz" -C "$WORK"
  rm -f "$WORK/libvpx.tar.gz"
  VPX_BUILD="$WORK/libvpx-build"
  mkdir -p "$VPX_BUILD"
  (
    cd "$VPX_BUILD"
    export CC="$CLANG"
    export CXX="$CLANGXX"
    export AR="$AR"
    export LD="$CLANG"
    export AS="$CLANG"
    export RANLIB="$RANLIB"
    export STRIP="$STRIP_BIN"
    "$VPX_SRC/configure" \
      --target=arm64-linux-gcc \
      --disable-examples --disable-tools --disable-docs --disable-unit-tests \
      --disable-webm-io --disable-libyuv --enable-pic --enable-static --disable-shared \
      --prefix=/usr/local
    make -j"$JOBS"
    make install DESTDIR="$VPX_BUILD/install"
  )
  cp -rf "$VPX_BUILD/install/usr/local/include/"* "$DEPS/include/"
  cp -f "$VPX_BUILD/install/usr/local/lib/"*.a "$DEPS/lib/"
  rm -rf "$VPX_SRC" "$VPX_BUILD"
fi

# Create vcpkg-compatible layout for magnum-opus and other build scripts.
VCPKG_SHIM="$DEPS/vcpkg-shim/installed/arm64-android"
mkdir -p "$VCPKG_SHIM"
ln -sfn "$DEPS/include" "$VCPKG_SHIM/include"
ln -sfn "$DEPS/lib" "$VCPKG_SHIM/lib"

rm -rf "$WORK"
echo "INFO: Android deps ready at $DEPS"
ls -lh "$DEPS/lib"
