// Brücke von Kotlin (Core.call) zur C-Schnittstelle des Rust-Kerns in core/src/lib.rs.
#include <jni.h>
#include <stdint.h>
#include <string.h>

uint8_t *quiz_call(const uint8_t *ptr, size_t len);
void quiz_free(uint8_t *ptr, size_t size);

JNIEXPORT jbyteArray JNICALL Java_ch_getclav_quiz_Core_call(JNIEnv *env, jobject self, jbyteArray request) {
    jbyte *input = (*env)->GetByteArrayElements(env, request, NULL);
    if (!input) return NULL;
    uint8_t *reply = quiz_call((const uint8_t *)input, (size_t)(*env)->GetArrayLength(env, request));
    (*env)->ReleaseByteArrayElements(env, request, input, JNI_ABORT);
    // 4 Byte Länge (little endian wie das Gerät), dann UTF-8.
    uint32_t length;
    memcpy(&length, reply, 4);
    jbyteArray output = (*env)->NewByteArray(env, (jsize)length);
    if (output) (*env)->SetByteArrayRegion(env, output, 0, (jsize)length, (const jbyte *)(reply + 4));
    quiz_free(reply, (size_t)length + 4);
    return output;
}
