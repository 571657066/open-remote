// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build android

package main

/*
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>

extern JavaVM *g_openremote_vm;

static JNIEnv *openremote_jni_attach(void) {
	if (g_openremote_vm == NULL) return NULL;
	JNIEnv *env = NULL;
	if ((*g_openremote_vm)->GetEnv(g_openremote_vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK) {
		return env;
	}
	if ((*g_openremote_vm)->AttachCurrentThread(g_openremote_vm, &env, NULL) != 0) {
		return NULL;
	}
	return env;
}

static void openremote_jni_detach(void) {
	if (g_openremote_vm != NULL) {
		(*g_openremote_vm)->DetachCurrentThread(g_openremote_vm);
	}
}

static jobject openremote_jni_new_global_ref(JNIEnv *env, jobject obj) {
	return (*env)->NewGlobalRef(env, obj);
}

static void openremote_jni_delete_global_ref(JNIEnv *env, jobject obj) {
	if (env != NULL && obj != NULL) {
		(*env)->DeleteGlobalRef(env, obj);
	}
}

static jmethodID openremote_jni_find_on_frame(JNIEnv *env, jobject listener) {
	jclass cls = (*env)->GetObjectClass(env, listener);
	if (cls == NULL) return NULL;
	jmethodID mid = (*env)->GetMethodID(env, cls, "onFrame", "(I[B)V");
	(*env)->DeleteLocalRef(env, cls);
	return mid;
}

static void openremote_jni_deliver(JNIEnv *env, jobject listener, jmethodID mid, int32_t kind, const uint8_t *data, int32_t length) {
	if (env == NULL || listener == NULL || mid == NULL) return;
	jbyteArray arr = NULL;
	if (data != NULL && length > 0) {
		arr = (*env)->NewByteArray(env, length);
		if (arr != NULL) {
			(*env)->SetByteArrayRegion(env, arr, 0, length, (const jbyte *)data);
		}
	}
	(*env)->CallVoidMethod(env, listener, mid, (jint)kind, arr);
	if ((*env)->ExceptionCheck(env)) {
		(*env)->ExceptionClear(env);
	}
	if (arr != NULL) {
		(*env)->DeleteLocalRef(env, arr);
	}
}

static const char *openremote_jni_get_utf(JNIEnv *env, jstring s) {
	if (s == NULL) return NULL;
	return (*env)->GetStringUTFChars(env, s, NULL);
}

static void openremote_jni_release_utf(JNIEnv *env, jstring s, const char *chars) {
	if (s != NULL && chars != NULL) {
		(*env)->ReleaseStringUTFChars(env, s, chars);
	}
}

static jsize openremote_jni_array_len(JNIEnv *env, jbyteArray arr) {
	if (arr == NULL) return 0;
	return (*env)->GetArrayLength(env, arr);
}

static jbyte *openremote_jni_get_bytes(JNIEnv *env, jbyteArray arr) {
	if (arr == NULL) return NULL;
	return (*env)->GetByteArrayElements(env, arr, NULL);
}

static void openremote_jni_release_bytes(JNIEnv *env, jbyteArray arr, jbyte *elems) {
	if (arr != NULL && elems != NULL) {
		(*env)->ReleaseByteArrayElements(env, arr, elems, JNI_ABORT);
	}
}
*/
import "C"

import (
	"runtime"
	"sync"
	"unsafe"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pepedd864/open-remote/internal/mobileviewer"
	sigclient "github.com/pepedd864/open-remote/internal/signal/client"
)

type jniFrame struct {
	kind byte
	data []byte
}

//export Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativePrepareInitial
func Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativePrepareInitial(
	env *C.JNIEnv, cls C.jclass, origin C.jstring, network C.jlong,
) {
	if origin == 0 || network == 0 {
		return
	}
	raw := C.openremote_jni_get_utf(env, origin)
	if raw == nil {
		return
	}
	server := C.GoString(raw)
	C.openremote_jni_release_utf(env, origin, raw)
	sigclient.PrepareInitial(server, uint64(network))
}

//export Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativeStart
func Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativeStart(
	env *C.JNIEnv, cls C.jclass, origin C.jstring, codecs C.jstring, listener C.jobject,
) C.jlong {
	_ = cls
	if origin == 0 || listener == 0 {
		return 0
	}
	cOrigin := C.openremote_jni_get_utf(env, origin)
	if cOrigin == nil {
		return 0
	}
	originStr := C.GoString(cOrigin)
	C.openremote_jni_release_utf(env, origin, cOrigin)

	codecsStr := "h264"
	if codecs != 0 {
		if cCodecs := C.openremote_jni_get_utf(env, codecs); cCodecs != nil {
			codecsStr = C.GoString(cCodecs)
			C.openremote_jni_release_utf(env, codecs, cCodecs)
		}
	}

	globalListener := C.openremote_jni_new_global_ref(env, listener)
	if globalListener == 0 {
		return 0
	}
	onFrameMID := C.openremote_jni_find_on_frame(env, globalListener)
	if onFrameMID == nil {
		C.openremote_jni_delete_global_ref(env, globalListener)
		return 0
	}

	frames := make(chan jniFrame, 64)
	var framesMu sync.Mutex
	framesClosed := false
	id := startSession(originStr, codecsStr, func(kind byte, data []byte) {
		framesMu.Lock()
		defer framesMu.Unlock()
		if framesClosed {
			return
		}
		if kind == mobileviewer.KindEnded {
			framesClosed = true
			frames <- jniFrame{kind: mobileviewer.KindEnded}
			close(frames)
			return
		}
		frame := jniFrame{kind: kind, data: append([]byte(nil), data...)}
		if kind != hostio.Video && kind != hostio.VideoTimed && kind != hostio.Audio {
			frames <- frame
			return
		}
		select {
		case frames <- frame:
		default:
			// Drop overflow media frames, keeping commands reliable.
		}
	})
	if id == 0 {
		C.openremote_jni_delete_global_ref(env, globalListener)
		return 0
	}
	go func() {
		runtime.LockOSThread()
		defer runtime.UnlockOSThread()
		threadEnv := C.openremote_jni_attach()
		defer func() {
			C.openremote_jni_delete_global_ref(threadEnv, globalListener)
			C.openremote_jni_detach()
		}()
		for f := range frames {
			if len(f.data) == 0 {
				C.openremote_jni_deliver(threadEnv, globalListener, onFrameMID, C.int32_t(f.kind), nil, 0)
			} else {
				ptr := C.CBytes(f.data)
				C.openremote_jni_deliver(threadEnv, globalListener, onFrameMID, C.int32_t(f.kind), (*C.uint8_t)(ptr), C.int32_t(len(f.data)))
				C.free(ptr)
			}
			if f.kind == mobileviewer.KindEnded {
				return
			}
		}
	}()
	return C.jlong(id)
}

//export Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativeSend
func Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativeSend(
	env *C.JNIEnv, cls C.jclass, handle C.jlong, data C.jbyteArray,
) C.jboolean {
	_ = cls
	length := C.openremote_jni_array_len(env, data)
	if length <= 0 {
		return 0
	}
	elems := C.openremote_jni_get_bytes(env, data)
	if elems == nil {
		return 0
	}
	raw := C.GoBytes(unsafe.Pointer(elems), C.int(length))
	C.openremote_jni_release_bytes(env, data, elems)
	if sendSession(int64(handle), raw) {
		return 1
	}
	return 0
}

//export Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativeStop
func Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativeStop(
	env *C.JNIEnv, cls C.jclass, handle C.jlong,
) {
	_, _ = env, cls
	stopSession(int64(handle))
}

//export Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativeLogStart
func Java_org_openremote_native_1plugin_OpenRemoteViewerCore_nativeLogStart(env *C.JNIEnv, cls C.jclass, dir C.jstring) {
	raw := C.openremote_jni_get_utf(env, dir)
	if raw != nil {
		openremote_log_start(raw)
		C.openremote_jni_release_utf(env, dir, raw)
	}
}
