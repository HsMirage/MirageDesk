#!/bin/bash
# Cross-compile the embedded Tailscale userspace tunnel (libmirage_tsnet.so)
# for OpenHarmony aarch64 using Go c-shared + OHOS NDK clang.
set -e -o pipefail

SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPTDIR/../../.." && pwd)"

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

if [ -z "${OHOS_NDK_HOME:-}" ]; then
  for d in \
    "$HOME/.miragedesk-ohos/ndk" \
    "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native" \
    "$HOME/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native" \
    "$HOME/command-line-tools/sdk/default/openharmony/native"; do
    if [ -d "$d/llvm" ]; then
      OHOS_NDK_HOME="$d"
      break
    fi
  done
fi
[ -d "${OHOS_NDK_HOME:-}/llvm" ] || { echo "ERROR: OHOS_NDK_HOME not found" >&2; exit 1; }

CLANG="$OHOS_NDK_HOME/llvm/bin/clang"
SYSROOT="$OHOS_NDK_HOME/sysroot"
WRAP_CC="$HOME/.miragedesk-ohos/bin/ohos-aarch64-clang"
mkdir -p "$(dirname "$WRAP_CC")"
cat > "$WRAP_CC" <<EOF
#!/bin/sh
exec "$CLANG" --target=aarch64-linux-ohos --sysroot="$SYSROOT" -D__MUSL__ "\$@"
EOF
chmod +x "$WRAP_CC"

OUT_DIR="$REPO_ROOT/harmonyos/client/out/aarch64-ohos"
HAP_LIBS_DIR="$REPO_ROOT/harmonyos/entry/libs/arm64-v8a"
mkdir -p "$OUT_DIR" "$HAP_LIBS_DIR"

# OpenHarmony musl dlopen rejects shared objects with R_AARCH64_TLS_TPREL64
# (Initial-Exec static TLS). Use a Go -overlay to route runtime.load_g/save_g
# through pthread_getspecific/pthread_setspecific so libmirage_tsnet.so has no
# PT_TLS segment and no static TLS relocations.
GOROOT="$("$GO_BIN" env GOROOT)"
OVERLAY_DIR="$HOME/.miragedesk-ohos/tsnet-overlay"
rm -rf "$OVERLAY_DIR"
mkdir -p "$OVERLAY_DIR"

cat > "$OVERLAY_DIR/tls_arm64.s" <<'EOF'
#include "go_asm.h"
#include "go_tls.h"
#include "funcdata.h"
#include "textflag.h"
#include "tls_arm64.h"

TEXT runtime·load_g(SB),NOSPLIT|NOFRAME,$0
	MOVB	runtime·iscgo(SB), R27
	CBZ	R27, nocgo
	MOVD	_cgo_ohos_load_g(SB), R27
	CBZ	R27, clear_g
	SUB	$176, RSP
	MOVD	R0, 0(RSP)
	MOVD	R1, 8(RSP)
	MOVD	R2, 16(RSP)
	MOVD	R3, 24(RSP)
	MOVD	R4, 32(RSP)
	MOVD	R5, 40(RSP)
	MOVD	R6, 48(RSP)
	MOVD	R7, 56(RSP)
	MOVD	R8, 64(RSP)
	MOVD	R9, 72(RSP)
	MOVD	R10, 80(RSP)
	MOVD	R11, 88(RSP)
	MOVD	R12, 96(RSP)
	MOVD	R13, 104(RSP)
	MOVD	R14, 112(RSP)
	MOVD	R15, 120(RSP)
	MOVD	R16, 128(RSP)
	MOVD	R17, 136(RSP)
	MOVD	R18_PLATFORM, 144(RSP)
	MOVD	R29, 152(RSP)
	MOVD	R30, 160(RSP)
	MOVD	NZCV, R9
	MOVD	R9, 168(RSP)
	BL	(R27)
	MOVD	R0, g
	MOVD	168(RSP), R9
	MOVD	R9, NZCV
	MOVD	160(RSP), R30
	MOVD	152(RSP), R29
	MOVD	144(RSP), R18_PLATFORM
	MOVD	136(RSP), R17
	MOVD	128(RSP), R16
	MOVD	120(RSP), R15
	MOVD	112(RSP), R14
	MOVD	104(RSP), R13
	MOVD	96(RSP), R12
	MOVD	88(RSP), R11
	MOVD	80(RSP), R10
	MOVD	72(RSP), R9
	MOVD	64(RSP), R8
	MOVD	56(RSP), R7
	MOVD	48(RSP), R6
	MOVD	40(RSP), R5
	MOVD	32(RSP), R4
	MOVD	24(RSP), R3
	MOVD	16(RSP), R2
	MOVD	8(RSP), R1
	MOVD	0(RSP), R0
	ADD	$176, RSP
nocgo:
	RET
clear_g:
	MOVD	ZR, g
	RET

TEXT runtime·save_g(SB),NOSPLIT|NOFRAME,$0
	MOVB	runtime·iscgo(SB), R27
	CBZ	R27, nocgo
	MOVD	_cgo_ohos_save_g(SB), R27
	CBZ	R27, nocgo
	SUB	$176, RSP
	MOVD	R0, 0(RSP)
	MOVD	R1, 8(RSP)
	MOVD	R2, 16(RSP)
	MOVD	R3, 24(RSP)
	MOVD	R4, 32(RSP)
	MOVD	R5, 40(RSP)
	MOVD	R6, 48(RSP)
	MOVD	R7, 56(RSP)
	MOVD	R8, 64(RSP)
	MOVD	R9, 72(RSP)
	MOVD	R10, 80(RSP)
	MOVD	R11, 88(RSP)
	MOVD	R12, 96(RSP)
	MOVD	R13, 104(RSP)
	MOVD	R14, 112(RSP)
	MOVD	R15, 120(RSP)
	MOVD	R16, 128(RSP)
	MOVD	R17, 136(RSP)
	MOVD	R18_PLATFORM, 144(RSP)
	MOVD	R29, 152(RSP)
	MOVD	R30, 160(RSP)
	MOVD	NZCV, R9
	MOVD	R9, 168(RSP)
	MOVD	g, R0
	BL	(R27)
	MOVD	168(RSP), R9
	MOVD	R9, NZCV
	MOVD	160(RSP), R30
	MOVD	152(RSP), R29
	MOVD	144(RSP), R18_PLATFORM
	MOVD	136(RSP), R17
	MOVD	128(RSP), R16
	MOVD	120(RSP), R15
	MOVD	112(RSP), R14
	MOVD	104(RSP), R13
	MOVD	96(RSP), R12
	MOVD	88(RSP), R11
	MOVD	80(RSP), R10
	MOVD	72(RSP), R9
	MOVD	64(RSP), R8
	MOVD	56(RSP), R7
	MOVD	48(RSP), R6
	MOVD	40(RSP), R5
	MOVD	32(RSP), R4
	MOVD	24(RSP), R3
	MOVD	16(RSP), R2
	MOVD	8(RSP), R1
	MOVD	0(RSP), R0
	ADD	$176, RSP
nocgo:
	RET

GLOBL runtime·tls_g+0(SB), NOPTR, $8
EOF

cp "$GOROOT/src/runtime/cgo/gcc_linux_arm64.c" "$OVERLAY_DIR/gcc_linux_arm64.c"
cat >> "$OVERLAY_DIR/gcc_linux_arm64.c" <<'EOF'

static pthread_key_t ohos_g_key;
static int ohos_g_key_ready = 0;
static pthread_once_t ohos_g_once = PTHREAD_ONCE_INIT;

static void ohos_g_key_init(void) {
	if (pthread_key_create(&ohos_g_key, NULL) != 0) {
		fatalf("ohos pthread_key_create failed");
	}
	__atomic_store_n(&ohos_g_key_ready, 1, __ATOMIC_RELEASE);
}

void *x_cgo_ohos_load_g(void) {
	if (!__atomic_load_n(&ohos_g_key_ready, __ATOMIC_ACQUIRE)) {
		return NULL;
	}
	return pthread_getspecific(ohos_g_key);
}

void x_cgo_ohos_save_g(void *g) {
	if (!__atomic_load_n(&ohos_g_key_ready, __ATOMIC_ACQUIRE)) {
		pthread_once(&ohos_g_once, ohos_g_key_init);
	}
	pthread_setspecific(ohos_g_key, g);
}
EOF

cp "$GOROOT/src/runtime/cgo/callbacks.go" "$OVERLAY_DIR/callbacks.go"
cat >> "$OVERLAY_DIR/callbacks.go" <<'EOF'

//go:cgo_import_static x_cgo_ohos_load_g
//go:linkname x_cgo_ohos_load_g x_cgo_ohos_load_g
//go:linkname _cgo_ohos_load_g _cgo_ohos_load_g
var x_cgo_ohos_load_g byte
var _cgo_ohos_load_g = &x_cgo_ohos_load_g

//go:cgo_import_static x_cgo_ohos_save_g
//go:linkname x_cgo_ohos_save_g x_cgo_ohos_save_g
//go:linkname _cgo_ohos_save_g _cgo_ohos_save_g
var x_cgo_ohos_save_g byte
var _cgo_ohos_save_g = &x_cgo_ohos_save_g
EOF

cp "$GOROOT/src/runtime/cgo.go" "$OVERLAY_DIR/cgo.go"
cat >> "$OVERLAY_DIR/cgo.go" <<'EOF'

//go:linkname _cgo_ohos_load_g _cgo_ohos_load_g
//go:linkname _cgo_ohos_save_g _cgo_ohos_save_g
var (
	_cgo_ohos_load_g unsafe.Pointer
	_cgo_ohos_save_g unsafe.Pointer
)
EOF

cat > "$OVERLAY_DIR/rt0_linux_arm64.s" <<'EOF'
#include "textflag.h"

TEXT _rt0_arm64_linux(SB),NOSPLIT,$0
	JMP	_rt0_arm64(SB)

// OpenHarmony musl dlopen does not pass glibc-style (argc, argv, envp) to
// DT_INIT_ARRAY constructors; pass a safe zeroed [argv=NULL, envp=NULL, auxv=AT_NULL]
// vector so runtime.sysargs and runtime.goenvs_unix never dereference garbage.
TEXT _rt0_arm64_linux_lib(SB),NOSPLIT,$0
	MOVD	$0, R0
	MOVD	$ohos_empty_argv<>(SB), R1
	JMP	_rt0_arm64_lib(SB)

GLOBL ohos_empty_argv<>(SB),NOPTR,$40
EOF

python3 - "$GOROOT/src/net/net.go" "$OVERLAY_DIR/net.go" <<'PY'
import sys
src_path, dst_path = sys.argv[1], sys.argv[2]
with open(src_path, "r", encoding="utf-8") as f:
    data = f.read()
needle = '\tif e.Op == "accept" && isConnError(e.Err) {\n\t\treturn true\n\t}\n'
patch = needle + (
    '\t// HarmonyOS NEXT aborts even unconnected UDP sockets with ECONNABORTED on\n'
    '\t// background freeze or network handoff before magicsock rebinds them.\n'
    '\tif e.Op == "read" && (e.Net == "udp" || e.Net == "udp4" || e.Net == "udp6") {\n'
    '\t\tif isConnError(e.Err) {\n'
    '\t\t\treturn true\n'
    '\t\t}\n'
    '\t\tif ne, ok := e.Err.(*os.SyscallError); ok && isConnError(ne.Err) {\n'
    '\t\t\treturn true\n'
    '\t\t}\n'
    '\t}\n'
)
if needle not in data:
    raise SystemExit("ERROR: OpError.Temporary anchor not found in net/net.go")
with open(dst_path, "w", encoding="utf-8") as f:
    f.write(data.replace(needle, patch, 1))
PY

cat > "$OVERLAY_DIR/overlay.json" <<EOF
{
  "Replace": {
    "$GOROOT/src/runtime/tls_arm64.s": "$OVERLAY_DIR/tls_arm64.s",
    "$GOROOT/src/runtime/rt0_linux_arm64.s": "$OVERLAY_DIR/rt0_linux_arm64.s",
    "$GOROOT/src/runtime/cgo/gcc_linux_arm64.c": "$OVERLAY_DIR/gcc_linux_arm64.c",
    "$GOROOT/src/runtime/cgo/callbacks.go": "$OVERLAY_DIR/callbacks.go",
    "$GOROOT/src/runtime/cgo.go": "$OVERLAY_DIR/cgo.go",
    "$GOROOT/src/net/net.go": "$OVERLAY_DIR/net.go"
  }
}
EOF

cd "$SCRIPTDIR"
export GOPROXY="${GOPROXY:-https://goproxy.cn,direct}"
"$GO_BIN" mod tidy

GOOS=linux GOARCH=arm64 CGO_ENABLED=1 \
  CC="$WRAP_CC" \
  CGO_CFLAGS="-O2" \
  CGO_LDFLAGS="-Wl,-soname,libmirage_tsnet.so" \
  "$GO_BIN" build -overlay="$OVERLAY_DIR/overlay.json" \
  -buildmode=c-shared -trimpath -ldflags="-s -w" \
  -o "$OUT_DIR/libmirage_tsnet.so" .

READELF="$OHOS_NDK_HOME/llvm/bin/llvm-readelf"
if "$READELF" -r "$OUT_DIR/libmirage_tsnet.so" | grep 'R_AARCH64_TLS_TPREL64' >/dev/null; then
  echo "ERROR: libmirage_tsnet.so still contains R_AARCH64_TLS_TPREL64!" >&2
  exit 1
fi

cp "$OUT_DIR/libmirage_tsnet.so" "$HAP_LIBS_DIR/libmirage_tsnet.so"
chmod 755 "$HAP_LIBS_DIR/libmirage_tsnet.so"
echo "INFO: built $OUT_DIR/libmirage_tsnet.so ($(du -h "$OUT_DIR/libmirage_tsnet.so" | cut -f1), no static TLS relocs)"
echo "INFO: copied to $HAP_LIBS_DIR/libmirage_tsnet.so"
