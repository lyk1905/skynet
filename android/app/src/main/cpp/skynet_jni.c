#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include "libskyengine.h"

JNIEXPORT jlong JNICALL
Java_app_skynet_vpn_EngineNative_open(JNIEnv *env, jobject thiz, jstring payload) {
    if (payload == NULL) return 0;
    const char *utf = (*env)->GetStringUTFChars(env, payload, NULL);
    if (utf == NULL) return 0;
    long long handle = SkyOpen((char *)utf);
    (*env)->ReleaseStringUTFChars(env, payload, utf);
    return (jlong)handle;
}

JNIEXPORT jint JNICALL
Java_app_skynet_vpn_EngineNative_healthy(JNIEnv *env, jobject thiz, jlong handle) {
    return SkyHealthy((long long)handle);
}

JNIEXPORT void JNICALL
Java_app_skynet_vpn_EngineNative_push(JNIEnv *env, jobject thiz, jlong handle, jbyteArray packet) {
    if (packet == NULL) return;
    jsize n = (*env)->GetArrayLength(env, packet);
    if (n <= 0) return;
    jbyte *bytes = (*env)->GetByteArrayElements(env, packet, NULL);
    if (bytes == NULL) return;
    SkyPush((long long)handle, bytes, (int)n);
    (*env)->ReleaseByteArrayElements(env, packet, bytes, JNI_ABORT);
}

JNIEXPORT jbyteArray JNICALL
Java_app_skynet_vpn_EngineNative_pull(JNIEnv *env, jobject thiz, jlong handle) {
    unsigned char buf[65535];
    int n = SkyPull((long long)handle, buf, (int)sizeof(buf));
    if (n <= 0) return NULL;
    jbyteArray out = (*env)->NewByteArray(env, n);
    if (out == NULL) return NULL;
    (*env)->SetByteArrayRegion(env, out, 0, n, (const jbyte *)buf);
    return out;
}

JNIEXPORT jstring JNICALL
Java_app_skynet_vpn_EngineNative_snapshot(JNIEnv *env, jobject thiz, jlong handle) {
    char *raw = SkyData((long long)handle);
    if (raw == NULL) return NULL;
    jstring out = (*env)->NewStringUTF(env, raw);
    free(raw);
    return out;
}

JNIEXPORT void JNICALL
Java_app_skynet_vpn_EngineNative_close(JNIEnv *env, jobject thiz, jlong handle) {
    SkyClose((long long)handle);
}
