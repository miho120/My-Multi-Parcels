#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// The bridge receives a borrowed UTF-8 string and returns an owned strdup() buffer.
extern char *parcel_request(const char *request);
extern char *parcel_refresh_progress(void);

static jbyteArray fail(JNIEnv *env, const char *type, const char *message) {
    jclass exception = (*env)->FindClass(env, type);
    if (exception != NULL) (*env)->ThrowNew(env, exception, message);
    return NULL;
}

static jbyteArray consume_response(JNIEnv *env, char *response) {
    if (!response) return fail(env, "java/lang/IllegalStateException", "Missing response");
    size_t length = strlen(response);
    if (length > INT32_MAX) {
        free(response);
        return fail(env, "java/lang/IllegalStateException", "Response too large");
    }
    jbyteArray result = (*env)->NewByteArray(env, (jsize)length);
    if (result != NULL) {
        (*env)->SetByteArrayRegion(env, result, 0, (jsize)length, (const jbyte *)response);
    }
    free(response);
    return result;
}

JNIEXPORT jbyteArray JNICALL
Java_pl_homelabs_multiparcels_NativeBridge_refreshProgress(JNIEnv *env, jobject receiver) {
    (void)receiver;
    return consume_response(env, parcel_refresh_progress());
}

// Ordinary UTF-8, including non-BMP characters, differs from JNI's modified UTF-8.
// Copy the byte array before calling Swift. The request can wait for network I/O.
JNIEXPORT jbyteArray JNICALL
Java_pl_homelabs_multiparcels_NativeBridge_request(JNIEnv *env, jobject receiver, jbyteArray data) {
    (void)receiver;
    if (data == NULL) return fail(env, "java/lang/NullPointerException", "Missing request");
    jsize size = (*env)->GetArrayLength(env, data);
    char *request = malloc((size_t)size + 1);
    if (!request) return fail(env, "java/lang/OutOfMemoryError", "Parcel request");
    (*env)->GetByteArrayRegion(env, data, 0, size, (jbyte *)request);
    if ((*env)->ExceptionCheck(env)) {
        free(request);
        return NULL;
    }
    if (memchr(request, '\0', (size_t)size)) {
        free(request);
        return fail(env, "java/lang/IllegalArgumentException", "Invalid request");
    }
    request[size] = '\0';
    char *response = parcel_request(request);
    free(request);
    return consume_response(env, response);
}
