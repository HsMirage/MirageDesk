#!/bin/bash
# Cross-compile the embedded Tailscale userspace tunnel (libmirage_tsnet.so)
# for Android arm64-v8a (API 24) using Go c-shared + Android NDK clang.
# Reuses harmonyos/client/tsnet/ (with log_android.go selected by GOOS=android).
set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
ANDROID_DIR="$(cd "$SCRIPTDIR/.." && pwd)"
REPO_ROOT="$(cd "$ANDROID_DIR/.." && pwd)"

ANDROID_API="${ANDROID_API:-24}"

if [ -z "${GO_BIN:-}" ]; then
  for cand in \
    "$(command -v go 2>/dev/null || true)" \
    "$HOME/.local/go/bin/go" \
    "/usr/local/go/bin/go" \
    "/opt/homebrew/bin/go"; do
    [ -n "$cand" ] && [ -x "$cand" ] && GO_BIN="$cand" && break
  done
fi
[ -x "${GO_BIN:-}" ] || { echo "ERROR: go toolchain not found (set GO_BIN=/path/to/go)" >&2; exit 1; }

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
CLANG="$LLVM/aarch64-linux-android${ANDROID_API}-clang"
[ -x "$CLANG" ] || { echo "ERROR: missing $CLANG" >&2; exit 1; }

OUT_DIR="$ANDROID_DIR/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$OUT_DIR"
OUT_SO="$OUT_DIR/libmirage_tsnet.so"

TSNET_SRC="$REPO_ROOT/harmonyos/client/tsnet"
echo "INFO: building libmirage_tsnet.so using $GO_BIN and $CLANG"
(
  cd "$TSNET_SRC"
  GOOS=android \
  GOARCH=arm64 \
  CGO_ENABLED=1 \
  CC="$CLANG" \
  "$GO_BIN" build -buildmode=c-shared -ldflags="-s -w" -o "$OUT_SO" .
)
rm -f "$OUT_DIR/libmirage_tsnet.h"

echo "INFO: verifying exported tsnet symbols"
NM_BIN="$LLVM/llvm-nm"
SYMS="$("$NM_BIN" -D --defined-only "$OUT_SO")"
for sym in tsnet_start tsnet_status tsnet_stop tsnet_logout tsnet_free; do
  if ! printf '%s\n' "$SYMS" | grep -q " T ${sym}$"; then
    echo "ERROR: missing exported symbol ${sym} in $OUT_SO" >&2
    exit 1
  fi
done
ls -lh "$OUT_SO"
