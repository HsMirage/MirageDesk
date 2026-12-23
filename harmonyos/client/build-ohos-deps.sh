#!/bin/bash
# Build libvpx / libyuv / opus / libsodium for OpenHarmony (aarch64),
# producing harmonyos/client/deps/{include,lib} consumed by libs/scrap/build.rs
# via OHOS_DEPS_DIR.
#
# Supports macOS, Linux, and Windows (Git Bash / MSYS2).
#
# Environment:
#   DEVECO_SDK_HOME DevEco Studio install dir or Contents dir
#   OHOS_SDK_ROOT   OpenHarmony SDK dir (.../sdk/default/openharmony)
#   VCPKG_ROOT      vcpkg checkout; defaults to ~/.miragedesk-ohos/vcpkg
set -e -o pipefail

SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
LIBVPX_VERSION=1.16.0
OS_NAME="$(uname -s)"
IS_WIN=0
case "$OS_NAME" in
  MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;;
esac

detect_ohos_sdk() {
  if [ -n "${OHOS_SDK_ROOT:-}" ] && [ -d "$OHOS_SDK_ROOT/native" ]; then
    return 0
  fi
  local candidates=()
  if [ -n "${DEVECO_SDK_HOME:-}" ]; then
    candidates+=(
      "$DEVECO_SDK_HOME/sdk/default/openharmony"
      "$DEVECO_SDK_HOME/default/openharmony"
      "$DEVECO_SDK_HOME/openharmony"
    )
  fi
  if [ "$IS_WIN" -eq 1 ]; then
    candidates+=(
      "$HOME/.miragedesk-ohos/sdk"
      "D:/Huawei/DevEco Studio/sdk/default/openharmony"
      "C:/Huawei/DevEco Studio/sdk/default/openharmony"
    )
  else
    candidates+=(
      "$HOME/.miragedesk-ohos/sdk"
      "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony"
      "$HOME/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony"
      "$HOME/command-line-tools/sdk/default/openharmony"
      "/opt/ohos-sdk/default/openharmony"
    )
  fi
  for d in "${candidates[@]}"; do
    if [ -d "$d/native" ]; then
      OHOS_SDK_ROOT="$d"
      return 0
    fi
  done
  return 1
}

if ! detect_ohos_sdk; then
  echo "ERROR: OpenHarmony SDK (openharmony/native) not found." >&2
  echo "Install DevEco Studio or set OHOS_SDK_ROOT=/path/to/sdk/default/openharmony" >&2
  exit 1
fi

# Create a space-free symlink/junction if the SDK path contains spaces.
case "$OHOS_SDK_ROOT" in
  *" "*)
    mkdir -p "$HOME/.miragedesk-ohos"
    LINK_SDK="$HOME/.miragedesk-ohos/sdk"
    if [ "$IS_WIN" -eq 1 ]; then
      [ -d "$LINK_SDK" ] || cmd //c mklink //J "$(cygpath -w "$LINK_SDK")" "$(cygpath -w "$OHOS_SDK_ROOT")" >/dev/null
    else
      ln -sfn "$OHOS_SDK_ROOT" "$LINK_SDK"
    fi
    OHOS_SDK_ROOT="$LINK_SDK"
    ;;
esac

NDK="$OHOS_SDK_ROOT/native"
LLVM="$NDK/llvm/bin"
SYSROOT="$NDK/sysroot"
echo "INFO: OHOS_SDK_ROOT=$OHOS_SDK_ROOT"

if [ -z "${VCPKG_ROOT:-}" ]; then
  VCPKG_ROOT="$HOME/.miragedesk-ohos/vcpkg"
  if [ ! -d "$VCPKG_ROOT" ]; then
    mkdir -p "$HOME/.miragedesk-ohos"
    git clone --depth 1 https://github.com/microsoft/vcpkg.git "$VCPKG_ROOT" ||
      git clone --depth 1 https://gitee.com/mirrors/vcpkg.git "$VCPKG_ROOT"
  fi
fi

if [ ! -x "$VCPKG_ROOT/vcpkg" ] && [ ! -x "$VCPKG_ROOT/vcpkg.exe" ]; then
  if [ "$IS_WIN" -eq 1 ]; then
    (cd "$VCPKG_ROOT" && ./bootstrap-vcpkg.bat -disableMetrics)
  else
    (cd "$VCPKG_ROOT" && ./bootstrap-vcpkg.sh -disableMetrics)
  fi
fi

export OHOS_SDK_ROOT
export OHOS_NDK_HOME="$NDK"
if [ -d "$NDK/build-tools/cmake/bin" ]; then
  export PATH="$NDK/build-tools/cmake/bin:$PATH"
fi

WORK="$SCRIPTDIR/.deps-work"
mkdir -p "$WORK"
DEPS="$SCRIPTDIR/deps"
rm -rf "$DEPS"
mkdir -p "$DEPS/include" "$DEPS/lib"

# --- libyuv (vcpkg, cmake) ---------------------------------------------------
cd "$VCPKG_ROOT"
VCPKG_BIN="./vcpkg"
[ "$IS_WIN" -eq 1 ] && [ -x "./vcpkg.exe" ] && VCPKG_BIN="./vcpkg.exe"
if [ ! -f "installed/arm64-ohos/lib/libyuv.a" ]; then
  "$VCPKG_BIN" install libyuv --triplet arm64-ohos
fi

# --- opus (direct cmake with OHOS toolchain; avoids host pkg-config dep) -----
if [ ! -f "$VCPKG_ROOT/installed/arm64-ohos/lib/libopus.a" ]; then
  OPUS_SRC="$(ls -d "$VCPKG_ROOT/buildtrees/opus/src/"*".clean" 2>/dev/null | head -1 || true)"
  if [ -z "$OPUS_SRC" ] || [ ! -f "$OPUS_SRC/CMakeLists.txt" ]; then
    OPUS_SRC="$WORK/opus-1.6.1"
    if [ ! -d "$OPUS_SRC" ]; then
      curl -fL -o "$WORK/opus.tar.gz" "https://github.com/xiph/opus/archive/v1.6.1.tar.gz"
      tar -xzf "$WORK/opus.tar.gz" -C "$WORK"
    fi
  fi
  OPUS_BUILD="$WORK/opus-build-arm64"
  rm -rf "$OPUS_BUILD"
  cmake -S "$OPUS_SRC" -B "$OPUS_BUILD" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/ohos.toolchain.cmake" \
    -DOHOS_ARCH=arm64-v8a \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DOPUS_BUILD_TESTING=OFF \
    -DOPUS_BUILD_PROGRAMS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_INSTALL_PREFIX="$VCPKG_ROOT/installed/arm64-ohos"
  cmake --build "$OPUS_BUILD"
  cmake --install "$OPUS_BUILD"
fi

# magnum-opus's build script looks for vcpkg's linux layout (arm64-linux).
if [ ! -e "installed/arm64-linux" ]; then
  if [ "$IS_WIN" -eq 1 ]; then
    cmd //c mklink //J \
      "$(cygpath -w "$VCPKG_ROOT/installed/arm64-linux")" \
      "$(cygpath -w "$VCPKG_ROOT/installed/arm64-ohos")" >/dev/null
  else
    ln -sfn "$VCPKG_ROOT/installed/arm64-ohos" "$VCPKG_ROOT/installed/arm64-linux"
  fi
fi

# --- libsodium (direct configure build from repo vendored tarball, no autotools needed)
EXE_EXT=""
MAKE_BIN="make"
JOBS=8
if [ "$IS_WIN" -eq 1 ]; then
  EXE_EXT=".exe"
  MSYS_ROOT="$(ls -d "$VCPKG_ROOT/downloads/tools/msys2/"*/ | head -1)"
  MAKE_BIN="$(cygpath -m "${MSYS_ROOT}")usr/bin/make.exe"
elif [ "$OS_NAME" = "Darwin" ]; then
  JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 8)"
else
  JOBS="$(nproc 2>/dev/null || echo 8)"
fi
"$MAKE_BIN" --version >/dev/null

CC="$LLVM/clang${EXE_EXT} --target=aarch64-linux-ohos --sysroot=$SYSROOT -D__MUSL__"
CXX="$LLVM/clang++${EXE_EXT} --target=aarch64-linux-ohos --sysroot=$SYSROOT -D__MUSL__ -stdlib=libc++"
AR="$LLVM/llvm-ar${EXE_EXT}"
RANLIB="$LLVM/llvm-ranlib${EXE_EXT}"
LD="$LLVM/clang${EXE_EXT} --target=aarch64-linux-ohos --sysroot=$SYSROOT"
STRIP_BIN="$LLVM/llvm-strip${EXE_EXT}"

if [ ! -f "$VCPKG_ROOT/installed/arm64-ohos/lib/libsodium.a" ]; then
  SODIUM_SRC="$SCRIPTDIR/../../libs/libsodium-sys/libsodium"
  SODIUM_BUILD="$WORK/libsodium-build-arm64"
  rm -rf "$SODIUM_BUILD"
  mkdir -p "$SODIUM_BUILD"
  (
    set -e
    cd "$SODIUM_BUILD"
    export CC="$CC"
    export AR="$AR"
    export RANLIB="$RANLIB"
    export STRIP="$STRIP_BIN"
    export CFLAGS="-O2 -fPIC"
    "$SODIUM_SRC/configure" \
      --host=aarch64-unknown-linux-musl \
      --enable-static --disable-shared --disable-pie \
      --prefix="$VCPKG_ROOT/installed/arm64-ohos"
    "$MAKE_BIN" -j"$JOBS"
    "$MAKE_BIN" install
  )
fi

cp -r "$VCPKG_ROOT/installed/arm64-ohos/include"/* "$DEPS/include/"
cp "$VCPKG_ROOT/installed/arm64-ohos/lib/"*.a "$DEPS/lib/"
cp "$VCPKG_ROOT/installed/arm64-ohos/lib/libsodium.a" \
   "$VCPKG_ROOT/installed/arm64-ohos/lib/liblibsodium.a" 2>/dev/null || true

# --- libvpx (direct autotools build) ----------------------------------------
VPX_SRC="$WORK/libvpx-$LIBVPX_VERSION"
if [ ! -d "$VPX_SRC" ]; then
  VPX_VCPKG_SRC="$(ls -d "$VCPKG_ROOT/buildtrees/libvpx/src/"*".clean" 2>/dev/null | head -1 || true)"
  if [ -n "$VPX_VCPKG_SRC" ] && [ -f "$VPX_VCPKG_SRC/configure" ]; then
    cp -r "$VPX_VCPKG_SRC" "$VPX_SRC"
  else
    curl -L -o "$WORK/libvpx.tar.gz" \
      "https://github.com/webmproject/libvpx/archive/refs/tags/v$LIBVPX_VERSION.tar.gz"
    tar -xzf "$WORK/libvpx.tar.gz" -C "$WORK"
  fi
fi

BUILD="$WORK/libvpx-build-arm64"
rm -rf "$BUILD"
mkdir -p "$BUILD"

(
  set -e
  cd "$BUILD"
  if [ "$IS_WIN" -eq 1 ]; then
    export TMPDIR="$(cygpath -m "$WORK")"
    export TMP="$TMPDIR"
  fi
  export CC="$CC"
  export CXX="$CXX"
  export AR="$AR"
  export LD="$LD"
  export STRIP="$STRIP_BIN"
  "$VPX_SRC/configure" \
    --target=arm64-linux-gcc \
    --disable-examples --disable-tools --disable-docs --disable-unit-tests \
    --disable-webm-io --disable-libyuv --enable-pic --enable-static --disable-shared \
    --prefix=/usr/local
  "$MAKE_BIN" -j"$JOBS"
  "$MAKE_BIN" install DESTDIR="$BUILD/install"
)

cp -r "$BUILD/install/usr/local/include"/* "$DEPS/include/"
cp "$BUILD/install/usr/local/lib/"*.a "$DEPS/lib/"

echo "INFO: deps ready at $DEPS"
ls -la "$DEPS/lib"
