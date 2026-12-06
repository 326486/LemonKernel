package com.lemon.kernel;

/** 内核单一真源配置：版本/协议/端口，避免旧内核三处打架的问题 */
public final class KernelConfig {
    public static final String SERVER_NAME = "小柠檬内核";
    public static final String VERSION = "1.2.0";            // 261101: 1.1.0 -> 1.2.0 小柠檬内核统一
    public static final String PROTOCOL_VERSION = "2025-06-18"; // 不动，避免伤客户端
    public static final int[] PORTS = parsePorts();           // 默认 {8788,8790}，可用 -Dlemon.ports 覆盖
    public static final int DEFAULT_TIMEOUT_MS = 60000;
    public static final String PLUGIN_DIR = "/data/adb/lemon_kernel/plugins";
    public static final String LEGACY_TOOL_DIR = "/data/adb/modules/LemonMCPRoot/lemon/tools";
    public static final String LOG_DIR = "/data/adb/lemon_kernel/logs";

    // ---- M9-C 并发治理 ----
    public static final int POOL_CORE = 4;
    public static final int POOL_MAX = 32;
    public static final int POOL_QUEUE = 256;
    public static final int GLOBAL_CONCURRENCY = 48;   // 全局并发闸门

    /** 端口解析：系统属性 lemon.ports 优先，逗号分隔；缺省 {8788,8790} */
    private static int[] parsePorts() {
        try {
            String p = System.getProperty("lemon.ports", "");
            if (p != null && !p.trim().isEmpty()) {
                String[] seg = p.trim().split("[,\\s]+");
                int[] r = new int[seg.length];
                for (int i = 0; i < seg.length; i++) r[i] = Integer.parseInt(seg[i].trim());
                if (r.length > 0) return r;
            }
        } catch (Throwable ignored) {}
        return new int[]{8788, 8790};
    }

    private KernelConfig() {}
}
