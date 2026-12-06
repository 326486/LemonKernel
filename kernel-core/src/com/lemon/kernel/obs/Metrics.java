package com.lemon.kernel.obs;

import com.lemon.kernel.Boot;
import com.lemon.kernel.KernelConfig;
import com.lemon.kernel.executor.Executor;
import com.lemon.kernel.registry.Registry;
import com.lemon.kernel.registry.Tool;
import com.lemon.kernel.session.SessionManager;
import java.util.concurrent.atomic.AtomicLong;
import org.json.JSONObject;

/** 运行指标：请求数、失败数、平均耗时、忙拒数、并发水位、工具统计。M9 增强 JSON 快照 */
public final class Metrics {

    public static final AtomicLong REQUESTS = new AtomicLong();
    public static final AtomicLong FAILURES = new AtomicLong();
    public static final AtomicLong TOTAL_MS = new AtomicLong();
    public static final AtomicLong BUSY = new AtomicLong();   // M9-C 忙拒计数

    /** 供 /metrics 端点使用的结构化 JSON */
    public static JSONObject json() {
        JSONObject o = new JSONObject();
        try {
            long req = REQUESTS.get();
            o.put("server", KernelConfig.SERVER_NAME);
            o.put("version", KernelConfig.VERSION);
            o.put("protocol", KernelConfig.PROTOCOL_VERSION);
            o.put("uptime_ms", System.currentTimeMillis() - Boot.BOOT_MS);
            o.put("requests", req);
            o.put("failures", FAILURES.get());
            o.put("busy", BUSY.get());
            o.put("avg_ms", req == 0 ? 0 : TOTAL_MS.get() / req);
            o.put("tools", Registry.size());
            o.put("sessions", SessionManager.size());
            o.put("pool_active", Executor.activeCount());
            o.put("pool_queue", Executor.queueSize());
            o.put("gate_available", Executor.gateAvailable());
        } catch (Throwable ignored) {}
        return o;
    }

    public static String snapshot() {
        StringBuilder sb = new StringBuilder();
        long req = REQUESTS.get();
        sb.append("requests=").append(req).append('\n');
        sb.append("failures=").append(FAILURES.get()).append('\n');
        sb.append("busy=").append(BUSY.get()).append('\n');
        sb.append("avg_ms=").append(req == 0 ? 0 : TOTAL_MS.get() / req).append('\n');
        sb.append("tools=").append(Registry.size()).append('\n');
        sb.append("sessions=").append(SessionManager.size()).append('\n');
        sb.append("pool_active=").append(Executor.activeCount())
          .append(" pool_queue=").append(Executor.queueSize())
          .append(" gate_avail=").append(Executor.gateAvailable()).append('\n');
        sb.append("--- tool calls ---\n");
        for (Tool t : Registry.all()) {
            sb.append(t.name).append(": calls=").append(t.calls)
              .append(" fail=").append(t.failures)
              .append(" last_ms=").append(t.lastMs).append('\n');
        }
        return sb.toString();
    }

    private Metrics() {}
}
