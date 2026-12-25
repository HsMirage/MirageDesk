//go:build !android

package main

/*
#cgo LDFLAGS: -lhilog_ndk.z
#include <stdlib.h>
#include <hilog/log.h>
static void tsnet_platform_log(const char *msg) {
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x5253, "TSNET", "%{public}s", msg);
}
*/
import "C"

import "unsafe"

func tsnetOSVersion() string {
	return "2.0-ohos"
}

func tsnetPlatformLog(msg string) {
	cs := C.CString(msg)
	C.tsnet_platform_log(cs)
	C.free(unsafe.Pointer(cs))
}
