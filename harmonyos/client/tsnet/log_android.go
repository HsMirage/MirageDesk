//go:build android

package main

/*
#cgo LDFLAGS: -llog
#include <stdlib.h>
#include <android/log.h>
static void tsnet_platform_log(const char *msg) {
    __android_log_print(ANDROID_LOG_INFO, "TSNET", "%s", msg);
}
*/
import "C"

import "unsafe"

func tsnetOSVersion() string {
	return "android"
}

func tsnetPlatformLog(msg string) {
	cs := C.CString(msg)
	C.tsnet_platform_log(cs)
	C.free(unsafe.Pointer(cs))
}
