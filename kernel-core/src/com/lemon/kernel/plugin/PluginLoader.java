package com.lemon.kernel.plugin;

import com.lemon.kernel.KernelConfig;
import com.lemon.kernel.registry.Registry;
import com.lemon.kernel.registry.Tool;
import com.lemon.kernel.util.Shell;
import java.io.File;
import java.io.FileInputStream;
import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.ServiceLoader;
import org.json.JSONObject;

/**
 * 插件加载器：内核热插拔核心（M2 + M4）。
 *  1) class 插件： plugins/*.jar（内含 classes.dex），DexClassLoader 隔离加载 + ServiceLoader。
 *  2) json 模板： plugins/*.json 与本内核 plugins 目录，兼容旧内核 ToolsDyn 格式。
 *  3) legacy 适配：KernelConfig.LEGACY_TOOL_DIR（旧内核 tools/）自动导入 317 动态工具。
 * 加载失败只记日志，不影响内核启动。
 */
public final class PluginLoader {

    public static List<String> loadAll() {
        List<String> report = new ArrayList<>();
        loadDir(new File(KernelConfig.PLUGIN_DIR), report, false);
        loadDir(new File(KernelConfig.LEGACY_TOOL_DIR), report, true);
        return report;
    }

    private static void loadDir(File dir, List<String> report, boolean quiet) {
        if (!dir.isDirectory()) return;
        File[] fs = dir.listFiles();
        if (fs == null) return;
        int ok = 0;
        for (File f : fs) {
            String n = f.getName();
            try {
                if (n.endsWith(".jar")) {
                    report.add(loadJar(f));
                } else if (n.endsWith(".json")) {
                    if (loadJson(f)) ok++;
                }
            } catch (Throwable t) {
                if (!quiet) report.add("plugin " + n + " FAILED: " + t);
            }
        }
        if (quiet) report.add("legacy dir " + dir.getName() + " -> " + ok + " tools");
    }

    private static String loadJar(File jar) throws Exception {
        // 261125 云端诊断：dex 加载段原样移入 DexLoader120（安卓专用），非安卓 JVM 不链接不崩
        return DexLoader120.loadJar(jar);
    }

    private static boolean loadJson(File f) throws Exception {
        String txt = readAll(f);
        JSONObject j = new JSONObject(txt);
        String name = j.optString("name", "");
        final String tpl = j.optString("cmd", "");
        if (name.isEmpty() || tpl.isEmpty()) return false;
        JSONObject params = new JSONObject();
        String ps = j.optString("params", "");
        if (!ps.isEmpty()) {
            for (String seg : ps.split("\\|")) {
                String[] kv = seg.split(":", 3);
                if (kv.length >= 1) {
                    JSONObject d = new JSONObject();
                    d.put("type", kv.length >= 2 ? kv[1] : "string");
                    d.put("desc", kv.length >= 3 ? kv[2] : "");
                    params.put(kv[0], d);
                }
            }
        }
        final int timeout = j.optInt("timeoutMs", 60000);
        Tool t = new Tool(j.optString("cat", "Legacy"), name, j.optString("desc", "动态工具"),
                params, timeout, args -> {
                    String out = tpl;
                    Iterator<String> kit = args.keys();
                    while (kit.hasNext()) {
                        String k = kit.next();
                        out = out.replace("$" + k, Shell.q(args.optString(k, "")));
                    }
                    Shell.Result r = Shell.exec(out, timeout);
                    return "[exit=" + r.code + "]\n" + r.out;
                });
        return Registry.register(t);
    }

    private static String readAll(File f) throws Exception {
        FileInputStream in = new FileInputStream(f);
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int n;
        while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
        in.close();
        return new String(bo.toByteArray(), "UTF-8");
    }

    private PluginLoader() {}
}
