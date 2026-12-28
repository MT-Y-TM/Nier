package main

import (
	"context"
	"encoding/json"
	"fmt"
	"runtime"
	"runtime/debug"
	"sort"
	"sync"
	"time"

	"github.com/metacubex/mihomo/adapter/outboundgroup"
	C "github.com/metacubex/mihomo/constant"
	P "github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

const defaultTestURL = "https://www.gstatic.com/generate_204"

type proxyItem struct {
	Name    string `json:"name"`
	Type    string `json:"type"`
	Delay   int    `json:"delay"`
	Alive   bool   `json:"alive"`
	IsGroup bool   `json:"isGroup"`
}

type groupInfo struct {
	Name    string      `json:"name"`
	Type    string      `json:"type"`
	Now     string      `json:"now"`
	Icon    string      `json:"icon"`
	Hidden  bool        `json:"hidden"`
	Order   int         `json:"order"`
	Proxies []proxyItem `json:"proxies"`
}

type trafficInfo struct {
	Up        int64 `json:"up"`
	Down      int64 `json:"down"`
	UpTotal   int64 `json:"upTotal"`
	DownTotal int64 `json:"downTotal"`
}

type providerInfo struct {
	Name        string `json:"name"`
	VehicleType string `json:"vehicleType"`
	Type        string `json:"type"`
	UpdatedAt   int64  `json:"updatedAt"`
}

type ruleInfo struct {
	Type    string `json:"type"`
	Payload string `json:"payload"`
	Adapter string `json:"adapter"`
}

// queryRules 返回当前生效的规则列表，供界面推断默认（最终）分流分组。
func queryRules() []ruleInfo {
	rules := tunnel.Rules()
	result := make([]ruleInfo, 0, len(rules))
	for _, rule := range rules {
		result = append(result, ruleInfo{
			Type:    rule.RuleType().String(),
			Payload: rule.Payload(),
			Adapter: rule.Adapter(),
		})
	}
	return result
}

func runtimeGC() {
	go func() {
		runtime.GC()
		debug.FreeOSMemory()
	}()
}

func resetStatistic() {
	statistic.DefaultManager.ResetStatistic()
}

// ===== 模式 =====

func queryMode() string {
	return tunnel.Mode().String()
}

func setMode(mode string) error {
	switch mode {
	case "direct", "Direct":
		tunnel.SetMode(tunnel.Direct)
	case "rule", "Rule":
		tunnel.SetMode(tunnel.Rule)
	case "global", "Global":
		tunnel.SetMode(tunnel.Global)
	default:
		return fmt.Errorf("invalid mode: %s", mode)
	}
	log.Infoln("[NIER] mode changed: %s", tunnel.Mode().String())
	return nil
}

// ===== 流量 =====

func queryTraffic() trafficInfo {
	up, down := statistic.DefaultManager.Now()
	totalUp, totalDown := statistic.DefaultManager.Total()
	return trafficInfo{Up: up, Down: down, UpTotal: totalUp, DownTotal: totalDown}
}

// ===== 代理组 =====

func buildProxyItem(p C.Proxy) proxyItem {
	// 优先读取统一测速地址 defaultTestURL 的结果；在 mihomo v1.19.34 中，
	// 无历史记录时 LastDelayForTestUrl 会返回 0xffff (65535) 而不是 0。
	// 因此当 delay == 0 或 >= 65535 时，先按排序键确定性回退到 ExtraDelayHistories()
	// 里的有效记录；若仍无有效延迟且节点仍存活（mihomo 未测速默认 alive=true），
	// 返回 0 以便 UI 展示「—」而非误报「超时」。
	testURL := defaultTestURL
	delay := int(p.LastDelayForTestUrl(testURL))
	alive := p.AliveForTestUrl(testURL)
	if delay == 0 || delay >= 65535 {
		histories := p.ExtraDelayHistories()
		if len(histories) > 0 {
			keys := make([]string, 0, len(histories))
			for k := range histories {
				if len(k) > 0 {
					keys = append(keys, k)
				}
			}
			sort.Strings(keys)
			for _, k := range keys {
				if d := int(p.LastDelayForTestUrl(k)); d > 0 && d < 65535 {
					testURL = k
					delay = d
					alive = p.AliveForTestUrl(k)
					break
				}
			}
		}
		if delay >= 65535 && alive {
			delay = 0
		}
	}
	_, isGroup := p.Adapter().(outboundgroup.ProxyGroup)
	return proxyItem{
		Name:    p.Name(),
		Type:    p.Type().String(),
		Delay:   delay,
		Alive:   alive,
		IsGroup: isGroup,
	}
}

func queryProxies() []groupInfo {
	proxies := tunnel.Proxies()
	names := make([]string, 0, len(proxies))
	for name := range proxies {
		names = append(names, name)
	}
	sort.Strings(names)

	groups := make([]groupInfo, 0, 16)
	for _, name := range names {
		p := proxies[name]
		g, ok := p.Adapter().(outboundgroup.ProxyGroup)
		if !ok {
			continue
		}
		if name != "GLOBAL" && g.Hidden() {
			continue
		}
		info := groupInfo{
			Name:   name,
			Type:   g.Type().String(),
			Now:    g.Now(),
			Icon:   g.Icon(),
			Hidden: g.Hidden(),
			Order:  groupOrderIndex(name),
		}
		for _, item := range g.Proxies() {
			info.Proxies = append(info.Proxies, buildProxyItem(item))
		}
		groups = append(groups, info)
	}
	return groups
}

func selectProxy(group, name string) bool {
	p := tunnel.Proxies()[group]
	if p == nil {
		log.Warnln("[NIER] select proxy: group %s not found", group)
		return false
	}
	g, ok := p.Adapter().(outboundgroup.ProxyGroup)
	if !ok {
		return false
	}
	s, ok := g.(outboundgroup.SelectAble)
	if !ok {
		log.Warnln("[NIER] select proxy: group %s is not selectable", group)
		return false
	}
	if err := s.Set(name); err != nil {
		log.Warnln("[NIER] select proxy %s -> %s: %s", group, name, err.Error())
		return false
	}
	log.Infoln("[NIER] select proxy %s -> %s", group, name)
	return true
}

const (
	defaultHealthCheckConcurrency = 20
	healthCheckTimeout            = 4 * time.Second
)

func clampHealthCheckConcurrency(concurrency int) int {
	if concurrency <= 0 {
		// 0 表示不设上限
		return 0
	}
	if concurrency > 64 {
		return 64
	}
	return concurrency
}

func isTestableProxy(name string, p C.Proxy) bool {
	if _, isGroup := p.Adapter().(outboundgroup.ProxyGroup); isGroup {
		return false
	}
	switch name {
	case "", "DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE":
		return false
	}
	return true
}

// testProxies 以固定并发数测试一批节点；并发数由设置页控制（最低可降为 1）。
func testProxies(proxies []C.Proxy, concurrency int) {
	if len(proxies) == 0 {
		return
	}
	var sem chan struct{}
	if concurrency > 0 {
		sem = make(chan struct{}, concurrency)
	}
	var wg sync.WaitGroup
	for _, px := range proxies {
		wg.Add(1)
		go func(proxy C.Proxy) {
			defer wg.Done()
			if sem != nil {
				sem <- struct{}{}
				defer func() { <-sem }()
			}
			ctx, cancel := context.WithTimeout(context.Background(), healthCheckTimeout)
			defer cancel()
			if _, err := proxy.URLTest(ctx, defaultTestURL, nil); err != nil {
				log.Debugln("[Nier] URLTest %s failed: %v", proxy.Name(), err)
			}
		}(px)
	}
	wg.Wait()
}

func collectGroupTargets(g outboundgroup.ProxyGroup, proxies map[string]C.Proxy, providers map[string]P.ProxyProvider) {
	for _, pr := range g.Providers() {
		providers[pr.Name()] = pr
	}
	for _, item := range g.Proxies() {
		if isTestableProxy(item.Name(), item) {
			proxies[item.Name()] = item
		}
	}
}

func healthCheck(name string, concurrency int) {
	p := tunnel.Proxies()[name]
	if p == nil {
		return
	}
	g, ok := p.Adapter().(outboundgroup.ProxyGroup)
	if !ok {
		// 支持单节点测延迟（如代理页点击节点延迟徽章）。
		if isTestableProxy(name, p) {
			testProxies([]C.Proxy{p}, 1)
		}
		return
	}
	concurrency = clampHealthCheckConcurrency(concurrency)

	proxies := map[string]C.Proxy{}
	providers := map[string]P.ProxyProvider{}
	collectGroupTargets(g, proxies, providers)

	// g.Proxies() 已包含 provider 下的全部节点，直接去重后按设定并发测试一次即可，
	// 避免先 provider.HealthCheck() 再 testProxies() 导致同一批节点被重复测速两次。
	list := make([]C.Proxy, 0, len(proxies))
	for _, proxy := range proxies {
		list = append(list, proxy)
	}
	testProxies(list, concurrency)
}

// healthCheckAll 对整个配置中的节点去重后一次性并发测试，
// 避免同一节点被多个分组重复测速。
func healthCheckAll(concurrency int) {
	concurrency = clampHealthCheckConcurrency(concurrency)
	proxies := map[string]C.Proxy{}
	providers := map[string]P.ProxyProvider{}
	for _, name := range queryGroupNames() {
		if name == "GLOBAL" {
			continue
		}
		p := tunnel.Proxies()[name]
		if p == nil {
			continue
		}
		g, ok := p.Adapter().(outboundgroup.ProxyGroup)
		if !ok {
			continue
		}
		collectGroupTargets(g, proxies, providers)
	}

	list := make([]C.Proxy, 0, len(proxies))
	for _, proxy := range proxies {
		list = append(list, proxy)
	}
	testProxies(list, concurrency)
}

func queryGroupNames() []string {
	names := make([]string, 0, 8)
	for name, p := range tunnel.Proxies() {
		if _, ok := p.Adapter().(outboundgroup.ProxyGroup); ok {
			names = append(names, name)
		}
	}
	sort.Strings(names)
	return names
}

// ===== 连接 =====

func queryConnections() ([]byte, error) {
	snapshot := statistic.DefaultManager.Snapshot()
	return json.Marshal(snapshot)
}

func closeConnection(id string) bool {
	c := statistic.DefaultManager.Get(id)
	if c == nil {
		return false
	}
	_ = c.Close()
	return true
}

func closeAllConnections() {
	closeAllConnectionsLocked()
}

func closeAllConnectionsLocked() {
	statistic.DefaultManager.Range(func(c statistic.Tracker) bool {
		_ = c.Close()
		return true
	})
}

// ===== Provider =====

func queryProviders() []providerInfo {
	result := make([]providerInfo, 0, 16)
	appendOne := func(p P.Provider) {
		if p.VehicleType() == P.Compatible {
			return
		}
		var updatedAt int64
		if s, ok := p.(interface{ UpdatedAt() time.Time }); ok {
			updatedAt = s.UpdatedAt().UnixMilli()
		}
		result = append(result, providerInfo{
			Name:        p.Name(),
			VehicleType: p.VehicleType().String(),
			Type:        p.Type().String(),
			UpdatedAt:   updatedAt,
		})
	}
	for _, p := range tunnel.RuleProviders() {
		appendOne(p)
	}
	for _, p := range tunnel.Providers() {
		appendOne(p)
	}
	return result
}

func updateProvider(providerType, name string) error {
	switch providerType {
	case "Rule":
		p := tunnel.RuleProviders()[name]
		if p == nil {
			return fmt.Errorf("%s not found", name)
		}
		return p.Update()
	case "Proxy":
		p := tunnel.Providers()[name]
		if p == nil {
			return fmt.Errorf("%s not found", name)
		}
		return p.Update()
	}
	return fmt.Errorf("invalid provider type: %s", providerType)
}
