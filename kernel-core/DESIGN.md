# LemonKernel v1.0 · 自研 MCP 内核设计蓝图

> 立项：2026-09-19 ｜ 设计：小柠檬 ｜ 授权：作者
> 定位：替换/并行现有 lemon-mcp（app_process64 单文件版）的下一代 MCP 服务内核

## 一、为什么要自研（现网痛点，实测证据）

1. **版本三处打架**：线上 8788 实测 initialize 返回 protocolVersion=2024-11-05 / serverInfo.version=4.2.0 / tools=738，
   而配置源码快照写的是 1.4 / 2025-06-18。部署 dex 与源码快照不同源，没有单一真源。
2. **注册表是静态硬编码**：Reg 静态块里写死 21 个 ToolsXxx.reg()，List/MAP 是 static final，
   新工具类必须重编译整个 dex，无法热加载类。
3. **热插拔是假的**：ToolsDyn 只支持 JSON 模板 + `$k` 字符串替换拼 shell，无类型校验、无沙箱、无依赖。
4. **协议层薄**：自写 ServerSocket，协议版本/能力声明写死，无会话协商、无结构化错误、无 batch。
5. **可观测性弱**：只有内存 LOG 环形队列，无指标、无健康检查、无结构化审计。
6. **执行模型不明**：每工具超时是有的，但线程/并发策略未成体系。

## 二、内核分层架构

```
┌─────────────────────────────────────────────┐
│  Transport 传输层   HTTP/1.1(loopback) + stdio │
│    · keep-alive · chunked · CORS · 回环加固      │
├─────────────────────────────────────────────┤
│  Protocol 协议层     JSON-RPC 2.0 / MCP 方法路由 │
│    · initialize · tools/* · resources/* · ping  │
│    · 版本协商 · 能力声明 · 结构化错误码           │
├─────────────────────────────────────────────┤
│  Session 会话层      每连接会话 / 协议版本 / 状态  │
├─────────────────────────────────────────────┤
│  Registry 注册中心   工具表 · 分类 · 别名 · 去重   │
├─────────────────────────────────────────────┤
│  Executor 执行层     线程池 · 超时 · 并发闸 · 封装 │
├─────────────────────────────────────────────┤
│  Plugin 插件层       ToolProvider SPI 热加载       │
│    · class 插件(隔离类加载器) · json 模板 · 脚本   │
├─────────────────────────────────────────────┤
│  Guard 安全层        路径白名单 · 参数校验 · 转义  │
├─────────────────────────────────────────────┤
│  Observability       结构化日志 · 指标 · /healthz  │
└─────────────────────────────────────────────┘
```

## 三、核心接口（SPI）

```java
public interface ToolProvider {
    String id();                       // 插件唯一标识
    List<ToolSpec> tools();            // 声明本插件提供的工具
}

public interface ToolSpec {
    String name();                     // 全局唯一工具名
    String category();                 // 分类
    String description();
    JsonSchema inputSchema();          // 类型化参数(非只 string)
    ToolResult invoke(Map<String,Object> args, ExecContext ctx) throws Exception;
}
```

## 四、相对旧内核的关键改进

| 维度 | 旧内核 | 新内核 v1.0 |
|---|---|---|
| 协议版本 | 写死/打架 | 单一真源配置，协商返回 |
| 工具注册 | 静态块硬编码 | SPI 动态发现 + 热加载 |
| 热插拔 | 仅 JSON 模板 | class 插件隔离加载 + JSON + 脚本 |
| 参数 | 全 string | 类型化 schema + 校验 |
| 执行 | 分散 | 统一线程池 + 超时 + 闸门 |
| 安全 | 手动转义 | Guard 统一校验/转义 |
| 观测 | 环形日志 | 结构化日志 + 指标 + /healthz |

## 五、端口与灰度策略

- 现有 8784/8785/8787/8788 不动，新内核先跑 **8790** 独立验证。
- 验证通过后，把 8788 主链路切到新内核，旧内核保留回滚入口。
- 工具兼容层：新内核提供 legacy 适配器，可直接吞旧 JSON 动态工具目录。

## 六、里程碑

- M1 骨架：Transport + Protocol + Registry 最小闭环（initialize/tools/list/tools/call/ping）
- M2 插件：ToolProvider SPI + class/json 双加载器
- M3 安全：Guard 校验 + 端口加固
- M4 迁移：legacy 适配器 + 738 工具导入 + 灰度切流
- M5 观测：指标 + 健康检查 + 审计日志
