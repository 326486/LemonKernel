# LemonKernel · 自研 MCP 内核（开源版）

一个跑在 Android 设备上的轻量 MCP（Model Context Protocol）服务内核，纯 Java 实现，编译为 dex 后由 ART 直接加载运行，无需跨语言运行时。

> 作者：LemonKernel 作者｜ 设计蓝图见 [DESIGN.md](DESIGN.md)

## 特性

- **协议完整**：JSON-RPC 2.0 / MCP 方法路由，支持 initialize 版本协商、tools/*、resources/*、ping，结构化错误码
- **动态注册表**：工具经 SPI 动态发现注册，支持分类、别名、去重，新增工具无需重编译内核
- **真热插拔**：class 插件（隔离类加载器）+ JSON 模板 + 脚本三种插件形态
- **类型化参数**：工具入参走 JsonSchema 校验，不再全靠字符串拼接
- **统一执行层**：线程池 + 单工具超时 + 并发闸门
- **安全层 Guard**：路径白名单、参数校验、命令转义统一收口
- **可观测**：结构化日志、指标、/healthz 健康检查、审计记录
- **传输层**：HTTP/1.1（仅回环监听，keep-alive / chunked / CORS）+ stdio 双通道

## 目录结构

```
LemonKernel/
├── README.md          本文件
├── DESIGN.md          设计蓝图（分层架构、SPI 接口、里程碑）
└── src/com/lemon/kernel/
    ├── Boot.java              启动入口
    ├── KernelMain.java        主流程
    ├── KernelConfig.java      配置（单一真源）
    ├── transport/             HTTP 传输层
    ├── protocol/              JSON-RPC / MCP 协议层
    ├── session/               会话管理
    ├── registry/              工具注册中心
    ├── executor/              执行层（线程池/超时/闸门）
    ├── plugin/                插件层（class/json/脚本加载器）
    ├── guard/                 安全层
    ├── obs/                   日志 / 指标 / 审计
    ├── proxy/                 上游代理（Upstream，Bearer 鉴权走 -D/env 注入，不落盘）
    └── util/                  工具类
```

## 快速开始

### 编译

依赖：JDK 17、android.jar（API 28）、org.json、r8（D8）。

```cmd
build.cmd
```

产物为 `build_dex/classes.dex`。

### 部署（Android 设备，需 root）

```bash
adb push classes.dex /data/local/tmp/lemon_kernel/
# 设备上以 app_process 方式拉起，监听回环端口
```

### 验证

```bash
curl -X POST http://127.0.0.1:<端口>/ \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1.0"}}}'
```

返回 serverInfo 即内核在线。



## 交流群

- **官方交流群（QQ）：1039417369**
- 用途：使用问题、bug 反馈、功能建议。群由作者本人维护，欢迎来聊。

## 许可

本项目基于 [MIT License](../LICENSE) 开源发布。
