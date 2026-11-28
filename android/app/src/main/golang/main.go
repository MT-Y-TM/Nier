package main

// Nier 的 Go 内核入口。所有与 JNI 交互的导出函数集中在 exports.go，
// 业务逻辑拆分在 core.go / tun.go / tunnel.go / log.go 中。

func main() {
	// c-shared 库要求存在 main 函数，但不会被执行。
}
