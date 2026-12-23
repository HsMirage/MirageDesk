#!/bin/bash
# Cross-compile the MirageDesk core library for OpenHarmony (aarch64).
# Supports macOS, Linux, and Windows (Git Bash / MSYS2).
#
# Usage:  bash harmonyos/client/build-rust.sh [--check] [--debug]
# Output: harmonyos/client/out/aarch64-ohos/libmiragedesk.so
#         harmonyos/entry/libs/arm64-v8a/libmiragedesk.so
#
# Environment (auto-detected when unset):
#   DEVECO_SDK_HOME  DevEco Studio install dir
#   OHOS_NDK_HOME    OpenHarmony NDK dir (.../openharmony/native)
#   OHOS_DEPS_DIR    prebuilt libvpx/libyuv/opus/libsodium dir (built by build-ohos-deps.sh)
set -e -o pipefail

SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPTDIR/../.." && pwd)"
OS_NAME="$(uname -s)"
IS_WIN=0
case "$OS_NAME" in
  MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;;
esac

MODE_CHECK=0
MODE_DEBUG=0
for arg in "$@"; do
  case "$arg" in
    --check) MODE_CHECK=1 ;;
    --debug) MODE_DEBUG=1 ;;
    *) echo "unknown arg: $arg" >&2; exit 1 ;;
  esac
done

# --- toolchain detection ----------------------------------------------------
detect_ndk() {
  if [ -n "${OHOS_NDK_HOME:-}" ] && [ -d "$OHOS_NDK_HOME/llvm" ]; then
    return 0
  fi
  local candidates=()
  if [ -n "${DEVECO_SDK_HOME:-}" ]; then
    candidates+=(
      "$DEVECO_SDK_HOME/sdk/default/openharmony/native"
      "$DEVECO_SDK_HOME/default/openharmony/native"
      "$DEVECO_SDK_HOME/openharmony/native"
    )
  fi
  if [ "$IS_WIN" -eq 1 ]; then
    candidates+=(
      "$HOME/.miragedesk-ohos/ndk"
      "D:/Huawei/DevEco Studio/sdk/default/openharmony/native"
      "C:/Huawei/DevEco Studio/sdk/default/openharmony/native"
    )
  else
    candidates+=(
      "$HOME/.miragedesk-ohos/ndk"
      "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native"
      "$HOME/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native"
      "$HOME/command-line-tools/sdk/default/openharmony/native"
      "/opt/ohos-sdk/default/openharmony/native"
    )
  fi
  for d in "${candidates[@]}"; do
    if [ -d "$d/llvm" ]; then
      OHOS_NDK_HOME="$d"
      return 0
    fi
  done
  return 1
}

if ! detect_ndk; then
  echo "ERROR: OHOS_NDK_HOME not found. Install DevEco Studio or set OHOS_NDK_HOME." >&2
  exit 1
fi

# RUSTFLAGS/CFLAGS are whitespace-split by cargo and the cc crate, so the NDK
# path must not contain spaces.
case "$OHOS_NDK_HOME" in
  *" "*)
    mkdir -p "$HOME/.miragedesk-ohos"
    LINK_NDK="$HOME/.miragedesk-ohos/ndk"
    if [ "$IS_WIN" -eq 1 ]; then
      [ -d "$LINK_NDK" ] || cmd //c mklink //J "$(cygpath -w "$LINK_NDK")" "$(cygpath -w "$OHOS_NDK_HOME")" >/dev/null
    else
      ln -sfn "$OHOS_NDK_HOME" "$LINK_NDK"
    fi
    OHOS_NDK_HOME="$LINK_NDK"
    ;;
esac

if [ "$IS_WIN" -eq 1 ]; then
  OHOS_NDK_HOME="$(cygpath -m "$OHOS_NDK_HOME")"
fi
echo "INFO: OHOS_NDK_HOME=$OHOS_NDK_HOME"

EXE_EXT=""
[ "$IS_WIN" -eq 1 ] && EXE_EXT=".exe"

LLVM="$OHOS_NDK_HOME/llvm/bin"
SYSROOT="$OHOS_NDK_HOME/sysroot"
CLANG="$LLVM/clang${EXE_EXT}"

# Bindgen (used by libs/scrap) needs libclang.
if [ "$IS_WIN" -eq 1 ]; then
  export LIBCLANG_PATH="$LLVM"
elif [ -d "$OHOS_NDK_HOME/llvm/lib" ]; then
  export LIBCLANG_PATH="$OHOS_NDK_HOME/llvm/lib"
fi

if [ -z "${OHOS_DEPS_DIR:-}" ]; then
  OHOS_DEPS_DIR="$SCRIPTDIR/deps"
fi
[ -d "$OHOS_DEPS_DIR/include" ] || {
  echo "ERROR: $OHOS_DEPS_DIR/include not found - run bash harmonyos/client/build-ohos-deps.sh first" >&2
  exit 1
}
export OHOS_DEPS_DIR

export VCPKG_ROOT="${VCPKG_ROOT:-$HOME/.miragedesk-ohos/vcpkg}"
if [ "$IS_WIN" -eq 1 ]; then
  export SODIUM_LIB_DIR_aarch64_unknown_linux_ohos="$(cygpath -m "$VCPKG_ROOT/installed/arm64-ohos/lib")"
else
  export SODIUM_LIB_DIR_aarch64_unknown_linux_ohos="$VCPKG_ROOT/installed/arm64-ohos/lib"
fi

# --- cargo cross env --------------------------------------------------------
TARGET="aarch64-unknown-linux-ohos"
TARGET_ENV="aarch64_unknown_linux_ohos"
TFLAGS="--target=aarch64-linux-ohos --sysroot=$SYSROOT -D__MUSL__"

export CC_${TARGET_ENV}="$CLANG"
export CXX_${TARGET_ENV}="$LLVM/clang++${EXE_EXT}"
export AR_${TARGET_ENV}="$LLVM/llvm-ar${EXE_EXT}"
export RANLIB_${TARGET_ENV}="$LLVM/llvm-ranlib${EXE_EXT}"
export CFLAGS_${TARGET_ENV}="$TFLAGS"
export CXXFLAGS_${TARGET_ENV}="$TFLAGS -stdlib=libc++"
export OPENSSL_CFLAGS="$TFLAGS"

if [ "$IS_WIN" -eq 1 ]; then
  MSYS_MAKE="$(ls "$VCPKG_ROOT/downloads/tools/msys2/"*/usr/bin/make.exe 2>/dev/null | head -1 || true)"
  [ -n "$MSYS_MAKE" ] && export OPENSSL_MAKE="$(cygpath -m "$MSYS_MAKE")"
  MSYS_BIN="$(dirname "$MSYS_MAKE" 2>/dev/null || true)"
  SHIM_BIN="$HOME/.miragedesk-ohos/bin"
  mkdir -p "$SHIM_BIN"
  for t in ranlib ar; do
    [ -e "$SHIM_BIN/$t.exe" ] || cp "$LLVM/llvm-$t.exe" "$SHIM_BIN/$t.exe" 2>/dev/null || true
  done
  export PATH="$(cygpath -u "$SHIM_BIN"):$PATH"
  [ -n "$MSYS_BIN" ] && export PATH="$(cygpath -u "$MSYS_BIN"):$PATH"
  if [ -d "$HOME/.miragedesk-ohos/perl5lib" ]; then
    export PERL5LIB="${PERL5LIB:+$PERL5LIB:}$(cygpath -u "$HOME/.miragedesk-ohos/perl5lib")"
  fi
else
  # Shim ranlib/ar from the OHOS LLVM toolchain for vendored OpenSSL builds.
  SHIM_BIN="$HOME/.miragedesk-ohos/bin"
  mkdir -p "$SHIM_BIN"
  ln -sfn "$LLVM/llvm-ranlib" "$SHIM_BIN/ranlib"
  ln -sfn "$LLVM/llvm-ar" "$SHIM_BIN/ar"
  export PATH="$SHIM_BIN:$OHOS_NDK_HOME/build-tools/cmake/bin:$PATH"
fi

export BINDGEN_EXTRA_CLANG_ARGS_aarch64_unknown_linux_ohos="--target=aarch64-linux-ohos --sysroot=$SYSROOT"
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER="$CLANG"
export RUSTFLAGS="-C link-arg=--target=aarch64-linux-ohos -C link-arg=--sysroot=$SYSROOT -C link-arg=-D__MUSL__"

cd "$REPO_ROOT"

PROFILE=release
[ "$MODE_DEBUG" -eq 1 ] && PROFILE=debug
PROFILE_FLAG=--release
[ "$MODE_DEBUG" -eq 1 ] && PROFILE_FLAG="--profile dev"

OUT_DIR="$SCRIPTDIR/out/aarch64-ohos"
HAP_LIBS_DIR="$REPO_ROOT/harmonyos/entry/libs/arm64-v8a"
mkdir -p "$OUT_DIR" "$HAP_LIBS_DIR"

if [ "$MODE_CHECK" -eq 1 ]; then
  cargo check --target "$TARGET" --lib --no-default-features --features use_dasp
  exit 0
fi

cargo build --target "$TARGET" --lib --no-default-features --features use_dasp $PROFILE_FLAG

# Rename the compiled cdylib to libmiragedesk.so (loaded via dlopen by libentry.so).
cp "target/$TARGET/$PROFILE/liblibrustdesk.so" "$OUT_DIR/libmiragedesk.so"
cp "$OUT_DIR/libmiragedesk.so" "$HAP_LIBS_DIR/libmiragedesk.so"
echo "INFO: built $OUT_DIR/libmiragedesk.so"
echo "INFO: copied to $HAP_LIBS_DIR/libmiragedesk.so"
