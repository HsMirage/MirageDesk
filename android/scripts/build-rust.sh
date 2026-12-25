#!/bin/bash
# Cross-compile the MirageDesk core library (libmiragedesk.so) for Android
# arm64-v8a (API 24) with feature `mirage_android`.
#
# Usage:  bash android/scripts/build-rust.sh [--check] [--debug]
# Output: android/app/src/main/jniLibs/arm64-v8a/libmiragedesk.so
#         android/app/src/main/jniLibs/arm64-v8a/libc++_shared.so
set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
ANDROID_DIR="$(cd "$SCRIPTDIR/.." && pwd)"
REPO_ROOT="$(cd "$ANDROID_DIR/.." && pwd)"

ANDROID_API="${ANDROID_API:-24}"
MODE_CHECK=0
MODE_DEBUG=0
for arg in "$@"; do
  case "$arg" in
    --check) MODE_CHECK=1 ;;
    --debug) MODE_DEBUG=1 ;;
    *) echo "unknown arg: $arg" >&2; exit 1 ;;
  esac
done

detect_ndk() {
  if [ -n "${ANDROID_NDK_HOME:-}" ] && [ -d "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt" ]; then
    return 0
  fi
  for sdk in \
    "${ANDROID_HOME:-}" \
    "$HOME/.miragedesk-android/sdk" \
    "$HOME/Library/Android/sdk" \
    "$HOME/Android/Sdk"; do
    if [ -n "$sdk" ] && [ -d "$sdk/ndk" ]; then
      local latest
      latest="$(ls -1d "$sdk/ndk/"* 2>/dev/null | sort -V | tail -n 1 || true)"
      if [ -n "$latest" ] && [ -d "$latest/toolchains/llvm/prebuilt" ]; then
        ANDROID_NDK_HOME="$latest"
        return 0
      fi
    fi
  done
  return 1
}

detect_ndk || { echo "ERROR: ANDROID_NDK_HOME not found." >&2; exit 1; }

PREBUILT="$(ls -1d "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/"* | head -n 1)"
LLVM="$PREBUILT/bin"
SYSROOT="$PREBUILT/sysroot"
CLANG="$LLVM/aarch64-linux-android${ANDROID_API}-clang"
CLANGXX="$LLVM/aarch64-linux-android${ANDROID_API}-clang++"
AR="$LLVM/llvm-ar"
RANLIB="$LLVM/llvm-ranlib"

[ -x "$CLANG" ] || { echo "ERROR: missing $CLANG" >&2; exit 1; }

ANDROID_DEPS_DIR="${ANDROID_DEPS_DIR:-$ANDROID_DIR/deps}"
[ -d "$ANDROID_DEPS_DIR/include" ] || {
  echo "ERROR: $ANDROID_DEPS_DIR/include not found - run bash android/scripts/build-android-deps.sh first" >&2
  exit 1
}

# Provide libclang for bindgen (scrap, kcp-sys).
if [ -z "${LIBCLANG_PATH:-}" ]; then
  for cand in \
    "/Library/Developer/CommandLineTools/usr/lib" \
    "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib" \
    "$PREBUILT/lib64" \
    "$PREBUILT/lib" \
    /usr/lib/llvm-*/lib; do
    if [ -f "$cand/libclang.dylib" ] || compgen -G "$cand/libclang.so*" >/dev/null 2>&1; then
      export LIBCLANG_PATH="$cand"
      break
    fi
  done
fi

# Tool shims for vendored OpenSSL (openssl-src looks for NDK clang/ar/ranlib).
SHIM_BIN="$HOME/.miragedesk-android/bin"
mkdir -p "$SHIM_BIN"
ln -sfn "$AR" "$SHIM_BIN/ar"
ln -sfn "$RANLIB" "$SHIM_BIN/ranlib"
ln -sfn "$CLANG" "$SHIM_BIN/aarch64-linux-android-clang"
ln -sfn "$CLANGXX" "$SHIM_BIN/aarch64-linux-android-clang++"
export PATH="$SHIM_BIN:$LLVM:$PATH"

export ANDROID_NDK_HOME
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
export ANDROID_DEPS_DIR
export VCPKG_ROOT="$ANDROID_DEPS_DIR/vcpkg-shim"
export SODIUM_LIB_DIR_aarch64_linux_android="$ANDROID_DEPS_DIR/lib"

TARGET="aarch64-linux-android"
TARGET_ENV="aarch64_linux_android"

export CC_${TARGET_ENV}="$CLANG"
export CXX_${TARGET_ENV}="$CLANGXX"
export AR_${TARGET_ENV}="$AR"
export RANLIB_${TARGET_ENV}="$RANLIB"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CLANG"
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android="--target=aarch64-linux-android${ANDROID_API} --sysroot=$SYSROOT"
export OPENSSL_STATIC=1

cd "$REPO_ROOT"

if [ "$MODE_CHECK" -eq 1 ]; then
  cargo check --target "$TARGET" --lib --no-default-features --features "use_dasp,mirage_android"
  exit 0
fi

PROFILE="release"
PROFILE_FLAG="--release"
if [ "$MODE_DEBUG" -eq 1 ]; then
  PROFILE="debug"
  PROFILE_FLAG="--profile dev"
fi

cargo build --target "$TARGET" --lib --no-default-features --features "use_dasp,mirage_android" $PROFILE_FLAG

JNILIBS_DIR="$ANDROID_DIR/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$JNILIBS_DIR"
cp -f "target/$TARGET/$PROFILE/liblibrustdesk.so" "$JNILIBS_DIR/libmiragedesk.so"
cp -f "$SYSROOT/usr/lib/aarch64-linux-android/libc++_shared.so" "$JNILIBS_DIR/libc++_shared.so"

echo "INFO: built $JNILIBS_DIR/libmiragedesk.so"
ls -lh "$JNILIBS_DIR/libmiragedesk.so" "$JNILIBS_DIR/libc++_shared.so"
