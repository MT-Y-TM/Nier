# Nier 的 JNI 入口类：方法名必须与 libniercore.so 中的 Java_com_nier_client_core_NierCore_* 符号一致，
# 因此禁止 R8 重命名/裁剪这些类与 native 方法。
-keep class com.nier.client.core.NierCore { *; }
-keep interface com.nier.client.core.SocketProtector { *; }
-keep interface com.nier.client.core.LogListener { *; }
-keep interface com.nier.client.core.ProcessResolver { *; }
-keepclasseswithmembernames class * {
    native <methods>;
}

# Kotlin 协程/反射相关（fluter 插件默认规则通常已覆盖，这里兜底）
-keepattributes *Annotation*, InnerClasses, Signature, EnclosingMethod
