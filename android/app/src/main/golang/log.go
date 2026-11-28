package main

import (
	"sync"

	"github.com/metacubex/mihomo/log"
)

var logSubscribeOnce sync.Once

// subscribeLogs 订阅内核日志并通过 JNI 回调推送给 Flutter 界面。
func subscribeLogs() {
	logSubscribeOnce.Do(func() {
		go func() {
			sub := log.Subscribe()
			defer log.UnSubscribe(sub)
			for msg := range sub {
				emitLog(msg.LogLevel.String(), msg.Payload)
			}
		}()
	})
}
