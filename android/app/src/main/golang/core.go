package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"github.com/metacubex/mihomo/component/process"
	"github.com/metacubex/mihomo/component/resolver"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/dns"
	"github.com/metacubex/mihomo/hub"
	"github.com/metacubex/mihomo/log"
)

var (
	coreMu            sync.Mutex
	lastErr           string
	coreInited        bool
	configPath        string
	androidSdkVersion int
	logLevelDB        = log.INFO
)

var defaultNameServers = []string{
	"223.5.5.5",
	"119.29.29.29",
	"8.8.4.4",
	"1.0.0.1",
}

var defaultFakeIPFilter = []string{
	"+.stun.*.*",
	"+.stun.*.*.*",
	"+.stun.*.*.*.*",
	"+.stun.*.*.*.*.*",
	"lens.l.google.com",
	"*.n.n.srv.nintendo.net",
	"+.stun.playstation.net",
	"xbox.*.*.microsoft.com",
	"*.*.xboxlive.com",
	"*.msftncsi.com",
	"*.msftconnecttest.com",
	"*.mcdn.bilivideo.cn",
	"WORKGROUP",
}

const defaultFakeIPRange = "28.0.0.0/8"

// mihomoCoreVersion 与 android/app/src/main/golang/go.mod 中锁定的 mihomo 版本保持一致。
const mihomoCoreVersion = "v1.19.34"

func setLastError(err error) string {
	if err == nil {
		lastErr = ""
		return ""
	}
	lastErr = err.Error()
	return lastErr
}

func lastErrorString() string {
	return lastErr
}

func init() {
	// 库加载即设置内核版本，保证连接前查询也能拿到真实版本号。
	C.Version = mihomoCoreVersion
}

func initCore(home, versionName string, sdkVersion int) {
	coreMu.Lock()
	defer coreMu.Unlock()

	if err := os.MkdirAll(home, 0o700); err != nil {
		setLastError(fmt.Errorf("create core home: %w", err))
		log.Errorln("Init core: %s", lastErr)
		return
	}

	C.SetHomeDir(home)
	C.Version = mihomoCoreVersion
	androidSdkVersion = sdkVersion
	process.DefaultPackageNameResolver = resolveAndroidPackageName

	coreInited = true
	log.Infoln("[NIER] core initialized, home: %s, version: %s, sdk: %d", home, versionName, sdkVersion)
}

// patchRawConfig 把用户配置调整为 Android 内嵌运行所需形态：
//   - 关闭内核自带的 TUN 监听与 HTTP 控制器（TUN 由 VpnService 创建、fd 交由内核接管）
//   - 关闭绑定网卡 / 路由标记（Android 不允许非 root 操作）
//   - Android 必须开启 DNS，否则 TUN 下的域名解析不可用
func patchRawConfig(raw *config.RawConfig) {
	raw.ExternalController = ""
	raw.ExternalControllerTLS = ""
	raw.ExternalControllerUnix = ""
	raw.ExternalControllerPipe = ""
	raw.Interface = ""
	raw.RoutingMark = 0

	raw.Tun.Enable = false
	raw.Tun.AutoRoute = false
	raw.Tun.AutoDetectInterface = false
	raw.Tun.AutoRedirect = false
	raw.Tun.FileDescriptor = 0

	raw.Profile.StoreSelected = true
	raw.Profile.StoreFakeIP = true
	raw.FindProcessMode = process.FindProcessAlways

	if !raw.DNS.Enable {
		raw.DNS = config.DefaultRawConfig().DNS
		raw.DNS.Enable = true
		raw.DNS.NameServer = defaultNameServers
		raw.DNS.EnhancedMode = C.DNSFakeIP
		raw.DNS.FakeIPRange = defaultFakeIPRange
		raw.DNS.FakeIPFilter = defaultFakeIPFilter
	}
}

// 记录最近一次配置中的 TUN 相关字段（stack/mtu），供 Kotlin 建立 TUN 时使用。
var (
	tunCfgMu    sync.Mutex
	tunCfgStack string
	tunCfgMTU   uint32
)

// 记录订阅原始 proxy-groups 顺序，供界面“默认排序”使用。
var (
	groupOrderMu sync.Mutex
	groupOrder   = map[string]int{}
)

func captureGroupOrder(raw *config.RawConfig) {
	order := make(map[string]int, len(raw.ProxyGroup))
	for index, group := range raw.ProxyGroup {
		if name, ok := group["name"].(string); ok && name != "" {
			order[name] = index
		}
	}

	groupOrderMu.Lock()
	groupOrder = order
	groupOrderMu.Unlock()
}

func groupOrderIndex(name string) int {
	groupOrderMu.Lock()
	defer groupOrderMu.Unlock()
	if index, ok := groupOrder[name]; ok {
		return index
	}
	return -1
}

func captureTunOptions(raw *config.RawConfig) {
	tunCfgMu.Lock()
	defer tunCfgMu.Unlock()

	tunCfgMTU = raw.Tun.MTU
	tunCfgStack = ""
	stack := strings.ToLower(raw.Tun.Stack.String())
	switch stack {
	case "system", "gvisor", "mixed":
		tunCfgStack = stack
	}
}

func queryTunOptions() map[string]any {
	tunCfgMu.Lock()
	defer tunCfgMu.Unlock()

	return map[string]any{
		"stack": tunCfgStack,
		"mtu":   tunCfgMTU,
	}
}

func unmarshalConfig(path string) (*config.RawConfig, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read config: %w", err)
	}
	return unmarshalConfigBytes(data)
}

func unmarshalConfigBytes(data []byte) (*config.RawConfig, error) {
	raw, err := config.UnmarshalRawConfig(data)
	if err != nil {
		return nil, fmt.Errorf("parse yaml: %w", err)
	}
	patchRawConfig(raw)
	captureTunOptions(raw)
	captureGroupOrder(raw)
	return raw, nil
}

// updateDns 接收 Android 底层网络当前的 DNS 列表，更新 mihomo 的 system resolver
// 并清空旧缓存；否则网络切换后仍可能复用旧网络的解析结果。
func updateDns(value string) {
	var addresses []string
	if strings.TrimSpace(value) != "" {
		for _, item := range strings.Split(value, ",") {
			item = strings.TrimSpace(item)
			if item != "" {
				addresses = append(addresses, item)
			}
		}
	}
	dns.UpdateSystemDNS(addresses)
	dns.FlushCacheWithDefaultResolver()
}

// resetNetwork 在底层网络切换后关闭 DoH/解析连接池与旧连接，
// 避免旧网络上的 HTTP/2/QUIC 连接一直等待超时。
func resetNetwork() {
	resolver.ResetConnection()
	resolver.ClearCache()
	closeAllConnections()
}

// loadConfig 加载并应用配置（可重复调用，实现配置热更新）。
func loadConfig(path string) error {
	coreMu.Lock()
	defer coreMu.Unlock()

	if !coreInited {
		return errors.New("core not initialized")
	}

	abs, err := filepath.Abs(path)
	if err != nil {
		abs = path
	}
	raw, err := unmarshalConfig(abs)
	if err != nil {
		return err
	}

	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		return fmt.Errorf("build config: %w", err)
	}

	log.Infoln("[NIER] applying config: %s", abs)
	hub.ApplyConfig(cfg)
	configPath = abs
	setLastError(nil)

	go forceGC()
	return nil
}

// validateConfig 仅解析与构建配置，不应用，用于界面保存前的校验。
func validateConfig(path string) error {
	raw, err := unmarshalConfig(path)
	if err != nil {
		return err
	}
	if _, err := config.ParseRawConfig(raw); err != nil {
		return fmt.Errorf("build config: %w", err)
	}
	return nil
}

// validateConfigBytes 供 Dart 侧保存前直接校验 YAML 文本。
func validateConfigBytes(data []byte) error {
	raw, err := unmarshalConfigBytes(data)
	if err != nil {
		return err
	}
	if _, err := config.ParseRawConfig(raw); err != nil {
		return fmt.Errorf("build config: %w", err)
	}
	return nil
}

// stopCore 清空内核状态（关闭全部连接、停止统计、恢复默认空配置）。
func stopCore() {
	coreMu.Lock()
	defer coreMu.Unlock()

	cfg, err := config.Parse([]byte{})
	if err != nil {
		setLastError(fmt.Errorf("reset config: %w", err))
	} else {
		hub.ApplyConfig(cfg)
		configPath = ""
	}

	closeAllConnectionsLocked()
	resetStatistic()
	go forceGC()
	log.Infoln("[NIER] core stopped")
}

func forceGC() {
	// 让 Android 系统尽快回收内核占用的内存
	runtimeGC()
}

func coreVersion() string {
	return C.Version
}
