package main

import (
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"

	C "github.com/metacubex/mihomo/constant"
	LC "github.com/metacubex/mihomo/listener/config"
	"github.com/metacubex/mihomo/listener/sing_tun"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
)

var (
	tunMu     sync.Mutex
	tunCloser io.Closer
)

const tunMTU = 9000

// startTun 用 VpnService 建立的 TUN fd 启动内核流量接管。
// stack: system / gvisor / mixed
// gateway: "172.19.0.1/30" 或 "172.19.0.1/30,fdfe:dcba:9876::1/126"
// dns: DNS 劫持地址，如 "172.19.0.2" 或 "0.0.0.0"
func startTun(fd int, stack, gateway, dns string) error {
	tunMu.Lock()
	defer tunMu.Unlock()

	if tunCloser != nil {
		_ = tunCloser.Close()
		tunCloser = nil
	}

	tunStack, ok := C.StackTypeMapping[strings.ToLower(stack)]
	if !ok {
		tunStack = C.TunSystem
	}

	var prefix4 []netip.Prefix
	var prefix6 []netip.Prefix
	for _, gatewayStr := range strings.Split(gateway, ",") {
		gatewayStr = strings.TrimSpace(gatewayStr)
		if gatewayStr == "" {
			continue
		}
		prefix, err := netip.ParsePrefix(gatewayStr)
		if err != nil {
			return err
		}
		if prefix.Addr().Is4() {
			prefix4 = append(prefix4, prefix)
		} else {
			prefix6 = append(prefix6, prefix)
		}
	}

	var dnsHijack []string
	for _, dnsStr := range strings.Split(dns, ",") {
		dnsStr = strings.TrimSpace(dnsStr)
		if dnsStr == "" {
			continue
		}
		// 同时劫持 53 与 853：
		// Android 的 "opportunistic" 私有 DNS 会向 VPN 配置的 DNS 地址发起 DoT(853)，
		// 若不劫持，该连接会被规则当成普通 TCP 流量再次送入 TUN，形成回环并耗尽 fd。
		dnsHijack = append(dnsHijack, net.JoinHostPort(dnsStr, "53"), net.JoinHostPort(dnsStr, "853"))
	}

	options := LC.Tun{
		Enable:              true,
		Device:              sing_tun.InterfaceName,
		Stack:               tunStack,
		DNSHijack:           dnsHijack,
		AutoRoute:           false, // 路由在 NierVpnService 中配置
		AutoDetectInterface: false, // 由 VpnService.protect 防回环
		Inet4Address:        prefix4,
		Inet6Address:        prefix6,
		MTU:                 tunMTU,
		FileDescriptor:      fd,
	}

	listener, err := sing_tun.New(options, tunnel.Tunnel)
	if err != nil {
		log.Errorln("[NIER] start tun: %s", err.Error())
		return err
	}

	tunCloser = listener
	log.Infoln("[NIER] tun started, fd=%d stack=%s", fd, tunStack)
	return nil
}

func stopTun() {
	tunMu.Lock()
	defer tunMu.Unlock()

	if tunCloser != nil {
		if err := tunCloser.Close(); err != nil {
			log.Warnln("[NIER] close tun: %s", err.Error())
		}
		tunCloser = nil
		log.Infoln("[NIER] tun stopped")
	}
}
