// JNI 桥接层：把 com.nier.client.core.NierCore 的 native 方法转发到 Go 导出函数。
// 该文件与 Go 代码一起被 cgo 编译进 libniercore.so。
#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#include "nier_bridge.h"

static JavaVM* g_vm = NULL;

static jobject g_protector = NULL;
static jmethodID g_protect_method = NULL;

static jobject g_log_listener = NULL;
static jmethodID g_log_method = NULL;

static jobject g_process_resolver = NULL;
static jmethodID g_resolve_process_method = NULL;
static jmethodID g_resolve_uid_method = NULL;

static JNIEnv* nier_get_env(void) {
    JNIEnv* env = NULL;
    if (g_vm == NULL) {
        return NULL;
    }
    jint result = (*g_vm)->GetEnv(g_vm, (void**)&env, JNI_VERSION_1_6);
    if (result == JNI_EDETACHED) {
        if ((*g_vm)->AttachCurrentThread(g_vm, &env, NULL) != JNI_OK) {
            return NULL;
        }
    }
    return env;
}

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void* reserved) {
    (void)reserved;
    g_vm = vm;
    return JNI_VERSION_1_6;
}

// 由 Go 调用：保护内核 socket，避免流量回环。
int nierProtectFd(int fd) {
    JNIEnv* env = nier_get_env();
    if (env == NULL || g_protector == NULL || g_protect_method == NULL) {
        return 0;
    }
    jboolean result = (*env)->CallBooleanMethod(env, g_protector, g_protect_method, (jint)fd);
    if ((*env)->ExceptionCheck(env) == JNI_TRUE) {
        (*env)->ExceptionClear(env);
        return 0;
    }
    return result == JNI_TRUE ? 1 : 0;
}

// 由 Go 调用：推送一条 JSON 日志到 Kotlin，并释放内存。
void nierEmitLog(char* json) {
    if (json == NULL) {
        return;
    }
    JNIEnv* env = nier_get_env();
    if (env != NULL && g_log_listener != NULL && g_log_method != NULL) {
        jstring message = (*env)->NewStringUTF(env, json);
        if (message != NULL) {
            (*env)->CallVoidMethod(env, g_log_listener, g_log_method, message);
            if ((*env)->ExceptionCheck(env) == JNI_TRUE) {
                (*env)->ExceptionClear(env);
            }
            (*env)->DeleteLocalRef(env, message);
        }
    }
    free(json);
}

static char* nier_copy_string(JNIEnv* env, jstring str);

char* nierResolveProcess(int protocol, char* srcIp, int srcPort, char* dstIp, int dstPort) {
    JNIEnv* env = nier_get_env();
    if (env == NULL || g_process_resolver == NULL || g_resolve_process_method == NULL) {
        return NULL;
    }
    jstring jSrc = (*env)->NewStringUTF(env, srcIp != NULL ? srcIp : "");
    jstring jDst = (*env)->NewStringUTF(env, dstIp != NULL ? dstIp : "");
    jstring jRes = (jstring)(*env)->CallObjectMethod(
        env, g_process_resolver, g_resolve_process_method,
        (jint)protocol, jSrc, (jint)srcPort, jDst, (jint)dstPort);
    if ((*env)->ExceptionCheck(env) == JNI_TRUE) {
        (*env)->ExceptionClear(env);
        jRes = NULL;
    }
    if (jSrc != NULL) (*env)->DeleteLocalRef(env, jSrc);
    if (jDst != NULL) (*env)->DeleteLocalRef(env, jDst);
    if (jRes == NULL) {
        return NULL;
    }
    char* out = nier_copy_string(env, jRes);
    (*env)->DeleteLocalRef(env, jRes);
    return out;
}

char* nierResolveUidPackage(int uid) {
    JNIEnv* env = nier_get_env();
    if (env == NULL || g_process_resolver == NULL || g_resolve_uid_method == NULL) {
        return NULL;
    }
    jstring jRes = (jstring)(*env)->CallObjectMethod(
        env, g_process_resolver, g_resolve_uid_method, (jint)uid);
    if ((*env)->ExceptionCheck(env) == JNI_TRUE) {
        (*env)->ExceptionClear(env);
        jRes = NULL;
    }
    if (jRes == NULL) {
        return NULL;
    }
    char* out = nier_copy_string(env, jRes);
    (*env)->DeleteLocalRef(env, jRes);
    return out;
}

static char* nier_copy_string(JNIEnv* env, jstring str) {
    if (str == NULL) {
        return NULL;
    }
    const char* utf = (*env)->GetStringUTFChars(env, str, NULL);
    if (utf == NULL) {
        return NULL;
    }
    size_t length = strlen(utf);
    char* copy = (char*)malloc(length + 1);
    if (copy != NULL) {
        memcpy(copy, utf, length + 1);
    }
    (*env)->ReleaseStringUTFChars(env, str, utf);
    return copy;
}

static jstring nier_to_jstring(JNIEnv* env, char* str) {
    if (str == NULL) {
        return NULL;
    }
    jstring result = (*env)->NewStringUTF(env, str);
    free(str);
    return result;
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeInit(JNIEnv* env, jobject thiz, jstring home, jstring versionName, jint sdkVersion) {
    (void)thiz;
    char* c_home = nier_copy_string(env, home);
    char* c_version = nier_copy_string(env, versionName);
    nierInit(c_home, c_version, (int)sdkVersion);
    free(c_home);
    free(c_version);
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeLoadConfig(JNIEnv* env, jobject thiz, jstring path) {
    (void)thiz;
    char* c_path = nier_copy_string(env, path);
    char* error = nierLoadConfig(c_path);
    free(c_path);
    return nier_to_jstring(env, error);
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeValidateConfig(JNIEnv* env, jobject thiz, jstring path) {
    (void)thiz;
    char* c_path = nier_copy_string(env, path);
    char* error = nierValidateConfig(c_path);
    free(c_path);
    return nier_to_jstring(env, error);
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeStop(JNIEnv* env, jobject thiz) {
    (void)env;
    (void)thiz;
    nierStop();
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeCoreVersion(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierCoreVersion());
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeLastError(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierLastError());
}

JNIEXPORT jint JNICALL
Java_com_nier_client_core_NierCore_nativeStartTun(JNIEnv* env, jobject thiz, jint fd, jstring stack, jstring gateway, jstring dns) {
    (void)thiz;
    char* c_stack = nier_copy_string(env, stack);
    char* c_gateway = nier_copy_string(env, gateway);
    char* c_dns = nier_copy_string(env, dns);
    jint result = (jint)nierStartTun((int)fd, c_stack, c_gateway, c_dns);
    free(c_stack);
    free(c_gateway);
    free(c_dns);
    return result;
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeStopTun(JNIEnv* env, jobject thiz) {
    (void)env;
    (void)thiz;
    nierStopTun();
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeQueryMode(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierQueryMode());
}

JNIEXPORT jboolean JNICALL
Java_com_nier_client_core_NierCore_nativeSetMode(JNIEnv* env, jobject thiz, jstring mode) {
    (void)thiz;
    char* c_mode = nier_copy_string(env, mode);
    jint result = nierSetMode(c_mode);
    free(c_mode);
    return result == 0 ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeQueryTraffic(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierQueryTraffic());
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeQueryTunConfig(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierQueryTunConfig());
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeQueryRules(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierQueryRules());
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeQueryProxies(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierQueryProxies());
}

JNIEXPORT jboolean JNICALL
Java_com_nier_client_core_NierCore_nativeSelectProxy(JNIEnv* env, jobject thiz, jstring group, jstring name) {
    (void)thiz;
    char* c_group = nier_copy_string(env, group);
    char* c_name = nier_copy_string(env, name);
    jint result = nierSelectProxy(c_group, c_name);
    free(c_group);
    free(c_name);
    return result == 1 ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeHealthCheck(JNIEnv* env, jobject thiz, jstring name, jint concurrency) {
    (void)thiz;
    char* c_name = nier_copy_string(env, name);
    nierHealthCheck(c_name, (int)concurrency);
    free(c_name);
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeHealthCheckAll(JNIEnv* env, jobject thiz, jint concurrency) {
    (void)env;
    (void)thiz;
    nierHealthCheckAll((int)concurrency);
}

JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeQueryConnections(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierQueryConnections());
}

JNIEXPORT jboolean JNICALL
Java_com_nier_client_core_NierCore_nativeCloseConnection(JNIEnv* env, jobject thiz, jstring id) {
    (void)thiz;
    char* c_id = nier_copy_string(env, id);
    jint result = nierCloseConnection(c_id);
    free(c_id);
    return result == 1 ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeCloseAllConnections(JNIEnv* env, jobject thiz) {
    (void)env;
    (void)thiz;
    nierCloseAllConnections();
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeUpdateDns(JNIEnv* env, jobject thiz, jstring value) {
    (void)thiz;
    char* c_value = nier_copy_string(env, value);
    nierUpdateDns(c_value);
    free(c_value);
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeResetNetwork(JNIEnv* env, jobject thiz) {
    (void)env;
    (void)thiz;
    nierResetNetwork();
}
JNIEXPORT jstring JNICALL
Java_com_nier_client_core_NierCore_nativeQueryProviders(JNIEnv* env, jobject thiz) {
    (void)thiz;
    return nier_to_jstring(env, nierQueryProviders());
}

JNIEXPORT jboolean JNICALL
Java_com_nier_client_core_NierCore_nativeUpdateProvider(JNIEnv* env, jobject thiz, jstring providerType, jstring name) {
    (void)thiz;
    char* c_type = nier_copy_string(env, providerType);
    char* c_name = nier_copy_string(env, name);
    jint result = nierUpdateProvider(c_type, c_name);
    free(c_type);
    free(c_name);
    return result == 0 ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeSubscribeLog(JNIEnv* env, jobject thiz) {
    (void)env;
    (void)thiz;
    nierSubscribeLog();
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeSetSocketProtector(JNIEnv* env, jobject thiz, jobject protector) {
    (void)thiz;
    if (g_protector != NULL) {
        (*env)->DeleteGlobalRef(env, g_protector);
        g_protector = NULL;
        g_protect_method = NULL;
    }
    if (protector == NULL) {
        return;
    }
    jclass clazz = (*env)->GetObjectClass(env, protector);
    jmethodID method = (*env)->GetMethodID(env, clazz, "protect", "(I)Z");
    if (method == NULL) {
        (*env)->ExceptionClear(env);
        (*env)->DeleteLocalRef(env, clazz);
        return;
    }
    g_protect_method = method;
    g_protector = (*env)->NewGlobalRef(env, protector);
    (*env)->DeleteLocalRef(env, clazz);
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeSetLogListener(JNIEnv* env, jobject thiz, jobject listener) {
    (void)thiz;
    if (g_log_listener != NULL) {
        (*env)->DeleteGlobalRef(env, g_log_listener);
        g_log_listener = NULL;
        g_log_method = NULL;
    }
    if (listener == NULL) {
        return;
    }
    jclass clazz = (*env)->GetObjectClass(env, listener);
    jmethodID method = (*env)->GetMethodID(env, clazz, "onLog", "(Ljava/lang/String;)V");
    if (method == NULL) {
        (*env)->ExceptionClear(env);
        (*env)->DeleteLocalRef(env, clazz);
        return;
    }
    g_log_method = method;
    g_log_listener = (*env)->NewGlobalRef(env, listener);
    (*env)->DeleteLocalRef(env, clazz);
}

JNIEXPORT void JNICALL
Java_com_nier_client_core_NierCore_nativeSetProcessResolver(JNIEnv* env, jobject thiz, jobject resolver) {
    (void)thiz;
    if (g_process_resolver != NULL) {
        (*env)->DeleteGlobalRef(env, g_process_resolver);
        g_process_resolver = NULL;
        g_resolve_process_method = NULL;
        g_resolve_uid_method = NULL;
    }
    if (resolver == NULL) {
        return;
    }
    jclass clazz = (*env)->GetObjectClass(env, resolver);
    jmethodID procMethod = (*env)->GetMethodID(
        env, clazz, "resolveProcess",
        "(ILjava/lang/String;ILjava/lang/String;I)Ljava/lang/String;");
    if (procMethod == NULL || (*env)->ExceptionCheck(env) == JNI_TRUE) {
        (*env)->ExceptionClear(env);
        (*env)->DeleteLocalRef(env, clazz);
        return;
    }
    jmethodID uidMethod = (*env)->GetMethodID(
        env, clazz, "resolveUidPackage", "(I)Ljava/lang/String;");
    if (uidMethod == NULL || (*env)->ExceptionCheck(env) == JNI_TRUE) {
        (*env)->ExceptionClear(env);
        (*env)->DeleteLocalRef(env, clazz);
        return;
    }
    g_resolve_process_method = procMethod;
    g_resolve_uid_method = uidMethod;
    g_process_resolver = (*env)->NewGlobalRef(env, resolver);
    (*env)->DeleteLocalRef(env, clazz);
}
