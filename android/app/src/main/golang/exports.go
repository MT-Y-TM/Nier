package main

/*
#cgo LDFLAGS: -llog
#include <stdlib.h>
#include "nier_bridge.h"
*/
import "C"

import (
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"strings"
	"syscall"
	"time"
	"unsafe"

	"github.com/metacubex/mihomo/component/dialer"
	"github.com/metacubex/mihomo/component/process"
	constant "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/log"
)

var (
	errProtectFailed = errors.New("protect socket failed")
	errTunLoop       = errors.New("blocked dial to tun internal address")
)

// TUN 内部地址：网关 172.19.0.1/30（含 DNS portal 172.19.0.2）
var (
	tunSubnet4 = netip.MustParsePrefix("172.19.0.0/30")
	tunSubnet6 = netip.MustParsePrefix("fdfe:dcba:9876::/126")
)

// isTunInternalAddress 判断目标是否为我们自己的 TUN 内部地址。
// 对这类地址发起真实拨号只会把数据包再次送入 TUN，形成无限回环。
func isTunInternalAddress(address string) bool {
	host, _, err := net.SplitHostPort(address)
	if err != nil {
		host = address
	}
	addr, err := netip.ParseAddr(host)
	if err != nil {
		return false
	}
	if addr.Unmap().Is4() {
		return tunSubnet4.Contains(addr.Unmap())
	}
	return tunSubnet6.Contains(addr)
}

// resolveAndroidPackageName 为 Mihomo 提供 Android 包名识别能力：
// - API 29+ (Android 10+)：优先调用 Kotlin ConnectivityManager.getConnectionOwnerUid
// - API 24-28 (Android 9 及以下，或兜底)：通过 /proc/net/* 查询 socket UID 再映射为包名
func resolveAndroidPackageName(metadata *constant.Metadata) (string, error) {
	if metadata == nil || !metadata.SrcIP.IsValid() {
		return "", process.ErrNotFound
	}
	netName := strings.ToLower(metadata.NetWork.String())
	if androidSdkVersion >= 29 && metadata.DstIP.IsValid() {
		proto := 0
		if netName == "tcp" {
			proto = 6
		} else if netName == "udp" {
			proto = 17
		}
		if proto != 0 {
			cSrc := C.CString(metadata.SrcIP.Unmap().String())
			cDst := C.CString(metadata.DstIP.Unmap().String())
			res := C.nierResolveProcess(
				C.int(proto),
				cSrc,
				C.int(metadata.SrcPort),
				cDst,
				C.int(metadata.DstPort),
			)
			C.free(unsafe.Pointer(cSrc))
			C.free(unsafe.Pointer(cDst))
			if res != nil {
				pkg := C.GoString(res)
				C.free(unsafe.Pointer(res))
				if pkg != "" {
					return pkg, nil
				}
			}
		}
	}
	uid, _, err := process.FindProcessName(netName, metadata.SrcIP.Unmap(), int(metadata.SrcPort))
	if uid > 0 {
		res := C.nierResolveUidPackage(C.int(uid))
		if res != nil {
			pkg := C.GoString(res)
			C.free(unsafe.Pointer(res))
			if pkg != "" {
				return pkg, nil
			}
		}
	}
	if err != nil {
		log.Debugln("[NIER] resolveAndroidPackageName(%s %s:%d -> %s:%d) uid=%d err=%v",
			netName, metadata.SrcIP, metadata.SrcPort, metadata.DstIP, metadata.DstPort, uid, err)
	}
	return "", process.ErrNotFound
}

func cJSON(v any) *C.char {
	b, err := json.Marshal(v)
	if err != nil {
		return nil
	}
	return C.CString(string(b))
}

// emitLog 把日志通过 JNI 回调推送给 Kotlin（C 侧负责 free）。
func emitLog(level, message string) {
	payload, err := json.Marshal(struct {
		Level   string `json:"level"`
		Message string `json:"message"`
		Time    int64  `json:"time"`
	}{level, message, time.Now().UnixMilli()})
	if err != nil {
		return
	}
	C.nierEmitLog(C.CString(string(payload)))
}

//export nierInit
func nierInit(home, versionName *C.char, sdkVersion C.int) {
	initCore(C.GoString(home), C.GoString(versionName), int(sdkVersion))

	// 所有由内核发起的 socket 都需要通过 VpnService.protect 处理，
	// 否则流量会被自己的 TUN 再次捕获形成回环。
	dialer.DefaultSocketHook = func(network, address string, conn syscall.RawConn) error {
		if isTunInternalAddress(address) {
			log.Debugln("[NIER] block loop dial to tun internal address: %s", address)
			return errTunLoop
		}
		var protectErr error
		if err := conn.Control(func(fd uintptr) {
			if C.nierProtectFd(C.int(fd)) != 1 {
				protectErr = errProtectFailed
			}
		}); err != nil {
			return err
		}
		return protectErr
	}

	subscribeLogs()
}

//export nierUpdateDns
func nierUpdateDns(value *C.char) {
	updateDns(C.GoString(value))
}

//export nierResetNetwork
func nierResetNetwork() {
	resetNetwork()
}

//export nierLoadConfig
func nierLoadConfig(path *C.char) *C.char {
	if err := loadConfig(C.GoString(path)); err != nil {
		setLastError(err)
		return C.CString(err.Error())
	}
	return nil
}

//export nierValidateConfig
func nierValidateConfig(path *C.char) *C.char {
	if err := validateConfig(C.GoString(path)); err != nil {
		return C.CString(err.Error())
	}
	return nil
}

//export nierStop
func nierStop() {
	stopTun()
	stopCore()
}

//export nierCoreVersion
func nierCoreVersion() *C.char {
	return C.CString(coreVersion())
}

//export nierLastError
func nierLastError() *C.char {
	msg := lastErrorString()
	if msg == "" {
		return nil
	}
	return C.CString(msg)
}

//export nierStartTun
func nierStartTun(fd C.int, stack, gateway, dns *C.char) C.int {
	if err := startTun(int(fd), C.GoString(stack), C.GoString(gateway), C.GoString(dns)); err != nil {
		setLastError(err)
		return 1
	}
	return 0
}

//export nierStopTun
func nierStopTun() {
	stopTun()
}

//export nierQueryMode
func nierQueryMode() *C.char {
	return C.CString(queryMode())
}

//export nierSetMode
func nierSetMode(mode *C.char) C.int {
	if err := setMode(C.GoString(mode)); err != nil {
		setLastError(err)
		return 1
	}
	return 0
}

//export nierQueryTraffic
func nierQueryTraffic() *C.char {
	return cJSON(queryTraffic())
}

//export nierQueryTunConfig
func nierQueryTunConfig() *C.char {
	return cJSON(queryTunOptions())
}

//export nierQueryRules
func nierQueryRules() *C.char {
	return cJSON(queryRules())
}

//export nierQueryProxies
func nierQueryProxies() *C.char {
	return cJSON(queryProxies())
}

//export nierSelectProxy
func nierSelectProxy(group, name *C.char) C.int {
	if selectProxy(C.GoString(group), C.GoString(name)) {
		return 1
	}
	return 0
}

//export nierHealthCheck
func nierHealthCheck(name *C.char, concurrency C.int) {
	healthCheck(C.GoString(name), int(concurrency))
}

//export nierHealthCheckAll
func nierHealthCheckAll(concurrency C.int) {
	healthCheckAll(int(concurrency))
}

//export nierQueryConnections
func nierQueryConnections() *C.char {
	data, err := queryConnections()
	if err != nil {
		return nil
	}
	return C.CString(string(data))
}

//export nierCloseConnection
func nierCloseConnection(id *C.char) C.int {
	if closeConnection(C.GoString(id)) {
		return 1
	}
	return 0
}

//export nierCloseAllConnections
func nierCloseAllConnections() {
	closeAllConnections()
}

//export nierQueryProviders
func nierQueryProviders() *C.char {
	return cJSON(queryProviders())
}

//export nierUpdateProvider
func nierUpdateProvider(providerType, name *C.char) C.int {
	if err := updateProvider(C.GoString(providerType), C.GoString(name)); err != nil {
		setLastError(err)
		return 1
	}
	return 0
}

//export nierSubscribeLog
func nierSubscribeLog() {
	subscribeLogs()
}
