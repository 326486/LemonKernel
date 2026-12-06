package com.lemon.kernel.plugin;

import com.lemon.kernel.Boot;
import com.lemon.kernel.KernelConfig;
import com.lemon.kernel.guard.Guard;
import com.lemon.kernel.obs.Metrics;
import com.lemon.kernel.registry.Registry;
import com.lemon.kernel.registry.Tool;
import com.lemon.kernel.util.Shell;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;

/** 内置工具提供者（M1-M3） */
public final class BuiltinProvider implements ToolProvider {

    @Override public String id() { return "builtin"; }

    private static JSONObject p(String type, String desc, boolean required) throws Exception {
        JSONObject o = new JSONObject();
        o.put("type", type); o.put("desc", desc); o.put("required", required);
        return o;
    }

    @Override public List<Tool> tools() {
        List<Tool> list = new ArrayList<>();
        try {
            JSONObject noArg = new JSONObject();

            list.add(new Tool("元信息", "kernel_info",
                    "返回内核版本/协议/端口/工具总数/启动时长",
                    noArg, 10000, args -> {
                        JSONObject o = new JSONObject();
                        o.put("server", KernelConfig.SERVER_NAME);
                        o.put("version", KernelConfig.VERSION);
                        o.put("protocol", KernelConfig.PROTOCOL_VERSION);
                        o.put("tools", Registry.size());
                        o.put("uptime_ms", System.currentTimeMillis() - Boot.BOOT_MS);
                        o.put("java", System.getProperty("java.vm.version", "?"));
                        return o.toString(2);
                    }));

            list.add(new Tool("元信息", "kernel_categories",
                    "列出全部分类及每类工具数",
                    noArg, 10000, args -> {
                        JSONObject o = new JSONObject();
                        for (java.util.Map.Entry<String,Integer> e : Registry.categories().entrySet()) {
                            o.put(e.getKey(), e.getValue());
                        }
                        return o.toString(2);
                    }));

            list.add(new Tool("元信息", "kernel_metrics",
                    "运行指标：请求数/失败数/平均耗时/各工具调用统计",
                    noArg, 10000, args -> Metrics.snapshot()));

            JSONObject shParams = new JSONObject();
            shParams.put("cmd", p("string", "要执行的 shell 命令", true));
            shParams.put("timeoutMs", p("integer", "超时毫秒,默认60000", false));
            list.add(new Tool("Shell", "sh",
                    "以 root 执行任意 shell 命令，返回 stdout+stderr",
                    shParams, 65000, args -> {
                        String cmd = Guard.require(args, "cmd");
                        int t = Guard.range(args, "timeoutMs", 60000, 1000, 300000);
                        Shell.Result r = Shell.exec(cmd, t);
                        return "[exit=" + r.code + "]\n" + r.out;
                    }));

        } catch (Throwable t) {
            throw new RuntimeException("builtin provider init failed: " + t, t);
        }
        return list;
    }
}
