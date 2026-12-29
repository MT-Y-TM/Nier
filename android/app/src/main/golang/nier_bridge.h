#pragma once

#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

// 该头文件同时被 Go(cgo) 与 JNI 桥接层 jni_bridge.c 使用：
//  - 上半部分是 C 侧提供给 Go 的回调函数（由 jni_bridge.c 实现）
//  - 下半部分是 Go 导出给 C 侧的函数（由 exports.go 的 //export 生成）

// ===== C -> Go 回调实现（jni_bridge.c） =====

// nierProtectFd 让 VpnService.protect(fd) 保护由内核创建的 socket，避免流量回环。
// 返回 1 成功，0 失败。
int nierProtectFd(int fd);

// nierEmitLog 把一条 JSON 日志推送给 Kotlin 侧的 LogListener，并释放 json。
void nierEmitLog(char* json);

// nierResolveProcess 通过 ConnectivityManager.getConnectionOwnerUid 解析包名（API 29+），返回字符串由调用方 free。
char* nierResolveProcess(int protocol, char* srcIp, int srcPort, char* dstIp, int dstPort);

// nierResolveUidPackage 将 Linux UID 映射为 Android 包名，返回字符串由调用方 free。
char* nierResolveUidPackage(int uid);

// ===== Go 导出函数（exports.go） =====

void nierInit(char* home, char* versionName, int sdkVersion);

char* nierLoadConfig(char* path);
char* nierValidateConfig(char* path);
void nierStop();
char* nierCoreVersion();
char* nierLastError();

int nierStartTun(int fd, char* stack, char* gateway, char* dns);
void nierStopTun();

char* nierQueryMode();
int nierSetMode(char* mode);

char* nierQueryTraffic();

char* nierQueryTunConfig();

char* nierQueryRules();

char* nierQueryProxies();
int nierSelectProxy(char* group, char* name);
void nierHealthCheck(char* name, int concurrency);
void nierHealthCheckAll(int concurrency);

char* nierQueryConnections();
int nierCloseConnection(char* id);
void nierCloseAllConnections();

void nierUpdateDns(char* value);
void nierResetNetwork();

char* nierQueryProviders();
int nierUpdateProvider(char* providerType, char* name);

void nierSubscribeLog();
