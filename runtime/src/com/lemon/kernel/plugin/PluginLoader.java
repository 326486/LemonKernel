package com.lemon.kernel.plugin;

import com.lemon.kernel.KernelConfig;
import com.lemon.kernel.registry.Registry;
import com.lemon.kernel.registry.Tool;
import com.lemon.kernel.util.ParamInjector;
import com.lemon.kernel.util.Shell;
import java.io.File;
import java.io.FileInputStream;
import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.json.JSONObject;

/**
 * 插件加载器：内核热插拔核心（M2 + M4）。
 *  1) class 插件： plugins/*.jar（内含 classes.dex），DexClassLoader 隔离加载 + ServiceLoader。
 *  2) json 模板： plugins/*.json 与本内核 plugins 目录，兼容旧内核 ToolsDyn 格式。
 *  3) legacy 适配：KernelConfig.LEGACY_TOOL_DIR（旧内核 tools/）自动导入 317 动态工具。
 * 加载失败只记日志，不影响内核启动。
 * P0-1/P0-2/P0-3 (261127 合入 1.3.2)：params 分隔符兼容 | 与 , 且逐项 strip()；
 *   required 字段归一到 schema 真名；cmd 引用但未声明的 $变量 自动补声明。
 */
public final class PluginLoader {

    /** P0-3：cmd 模板里 $var 引用的扫描（含 ${var:-default} 形式） */
    private static final Pattern VAR = Pattern.compile("\\$([a-zA-Z_][a-zA-Z0-9_]*)");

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
        // 1.3.0：dalvik 依赖隔离到 JarPluginLoader，非安卓环境类链接失败只损单文件不崩内核
        return JarPluginLoader.load(jar);
    }

    private static boolean loadJson(File f) throws Exception {
        String txt = readAll(f);
        JSONObject j = new JSONObject(txt);
        String name = j.optString("name", "");
        final String tpl = j.optString("cmd", "");
        if (name.isEmpty() || tpl.isEmpty()) return false;
        JSONObject params = new JSONObject();
        // P0-1：分隔符兼容 | 与 ,，每项强制 strip()，消除 " limit" 这类前导空格参数名
        // P3 (261203)：分隔判据与 C 侧 normalize_params 对齐——分隔符后必须形如 key:
        // （ASCII 字母/数字/下划线/连字符开头跟冒号）才算真分隔；否则是描述里的
        // 普通逗号（如 "行数,默认80"），不再误拆成参数名（修复 block_list 等 5 工具 schema 畸形）
        String ps = j.optString("params", "");
        if (!ps.isEmpty()) {
            for (String seg : splitParams(ps)) {
                String s = seg.trim();
                if (s.isEmpty()) continue;
                String[] kv = s.split(":", 3);
                String key = kv[0].trim();
                if (key.isEmpty()) continue;
                JSONObject d = new JSONObject();
                d.put("type", kv.length >= 2 ? kv[1].trim() : "string");
                d.put("desc", kv.length >= 3 ? kv[2].trim() : "");
                params.put(key, d);
            }
        }
        // P0-2：required 字段归一：声明的参数标 required；未声明的名字自动补声明（string）
        String req = j.optString("required", "");
        if (!req.isEmpty()) {
            for (String rn : req.split("[,|]")) {
                String r = rn.trim();
                if (r.isEmpty()) continue;
                JSONObject d = params.optJSONObject(r);
                if (d == null) {
                    d = new JSONObject();
                    d.put("type", "string");
                    d.put("desc", "required(补)");
                    params.put(r, d);
                }
                d.put("required", true);
            }
        }
        // P0-3：cmd 引用但未声明的 $变量 自动补声明（可选参数，进 schema 可见可传），
        //       消除「永不注入」；必填口径由 required 字段表达（本批 APK 安装/拉取两工具已标）
        Matcher m = VAR.matcher(tpl);
        List<String> seenVars = new ArrayList<>();
        while (m.find()) {
            String v = m.group(1);
            if (seenVars.contains(v)) continue;
            seenVars.add(v);
            if (params.has(v)) continue;
            JSONObject d = new JSONObject();
            boolean hasDefault = tpl.contains("${" + v + ":-");
            d.put("type", "string");
            d.put("desc", hasDefault ? "自动补(有默认)" : "cmd引用自动补");
            params.put(v, d);
        }
        final int timeout = j.optInt("timeoutMs", 60000);
        Tool t = new Tool(j.optString("cat", "Legacy"), name, j.optString("desc", "动态工具"),
                params, timeout, args -> {
                    // 1.3.0：注入逻辑收敛到 ParamInjector（最长名优先+词边界+单趟扫描），治本前缀污染
                    String out = ParamInjector.inject(tpl, args);
                    Shell.Result r = Shell.exec(out, timeout);
                    return "[exit=" + r.code + "]\n" + r.out;
                });
        return Registry.register(t);
    }

    /**
     * 1.3.0：热重载入口，kernel/reload 方法与 kernel_reload 工具共用。
     * 卸载动态类目后重扫插件目录；内置工具与 jar 插件不受影响。
     */
    public static JSONObject reloadAll() {
        int removed = 0;
        removed += Registry.unregisterByCategory("Dyn");
        removed += Registry.unregisterByCategory("Legacy");
        removed += Registry.unregisterByCategory("插件");
        List<String> report = loadAll();
        JSONObject r = new JSONObject();
        r.put("removed", removed);
        r.put("total", Registry.size());
        org.json.JSONArray arr = new org.json.JSONArray();
        for (String s : report) arr.put(s);
        r.put("report", arr);
        return r;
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

    /** P3：与 C 侧 normalize_params 同判据的分段——[,|] 后跟 key: 才算分隔符 */
    private static final Pattern KEYCOLON = Pattern.compile("^[A-Za-z0-9_-]+:");

    private static List<String> splitParams(String ps) {
        List<String> segs = new ArrayList<>();
        StringBuilder cur = new StringBuilder();
        int n = ps.length();
        for (int i = 0; i < n; i++) {
            char c = ps.charAt(i);
            if (c == ',' || c == '|') {
                int k = i + 1;
                while (k < n && ps.charAt(k) == ' ') k++;
                if (k < n && KEYCOLON.matcher(ps.substring(k)).lookingAt()) {
                    segs.add(cur.toString());
                    cur.setLength(0);
                    continue;
                }
            }
            cur.append(c);
        }
        segs.add(cur.toString());
        return segs;
    }
}
