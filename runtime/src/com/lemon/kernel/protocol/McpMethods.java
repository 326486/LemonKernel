package com.lemon.kernel.protocol;

import com.lemon.kernel.KernelConfig;
import com.lemon.kernel.plugin.PluginLoader;
import com.lemon.kernel.proxy.Upstream;
import com.lemon.kernel.registry.Registry;
import com.lemon.kernel.registry.Tool;
import com.lemon.kernel.executor.Executor;
import com.lemon.kernel.obs.Metrics;
import com.lemon.kernel.session.SessionManager;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONObject;

/** MCP 方法路由：initialize / tools/* / ping / kernel/* 。M10.2 修 isError + 计数口径统一
 *  P0-4 (261127 合入 1.3.2)：共享工具透传上游的 inputSchema，中间层只合并不重建。 */
public final class McpMethods {

    public static JSONObject dispatch(JSONObject req) {
        boolean hasId = req.has("id");
        Object id = req.opt("id");
        String method = req.optString("method", "");
        JSONObject params = req.optJSONObject("params");
        if (params == null) params = new JSONObject();
        try {
            switch (method) {
                case "initialize":       return JsonRpc.result(id, initialize(params));
                case "notifications/initialized": return null;
                case "ping":             return hasId ? JsonRpc.result(id, new JSONObject()) : null;
                case "tools/list":       return JsonRpc.result(id, toolsList());
                case "tools/call":       return JsonRpc.result(id, toolsCall(params));
                case "kernel/reload":    return JsonRpc.result(id, reload());
                case "kernel/upstream":  return JsonRpc.result(id, upstreamInfo());
                case "kernel/health":    return JsonRpc.result(id, Metrics.json());
                case "resources/list":   return JsonRpc.result(id, resourcesList());
                default:
                    return hasId ? JsonRpc.error(id, JsonRpc.METHOD_NOT_FOUND, "method not found: " + method) : null;
            }
        } catch (IllegalArgumentException iae) {
            return JsonRpc.error(id, JsonRpc.INVALID_PARAMS, iae.getMessage());
        } catch (Throwable t) {
            return JsonRpc.error(id, JsonRpc.INTERNAL_ERROR, t.getClass().getSimpleName() + ": " + t.getMessage());
        }
    }

    private static JSONObject initialize(JSONObject params) throws Exception {
        String sessionId = SessionManager.create();
        String clientProto = params.optString("protocolVersion", "");
        JSONObject caps = new JSONObject();
        caps.put("tools", new JSONObject());
        JSONObject info = new JSONObject();
        info.put("name", KernelConfig.SERVER_NAME);
        info.put("version", KernelConfig.VERSION);
        JSONObject r = new JSONObject();
        r.put("protocolVersion", KernelConfig.PROTOCOL_VERSION);
        r.put("capabilities", caps);
        r.put("serverInfo", info);
        r.put("tools", totalCount());
        r.put("local_tools", Registry.size());
        r.put("sessionId", sessionId);
        r.put("clientProtocol", clientProto.isEmpty() ? "unspecified" : clientProto);
        r.put("protocolMatched", clientProto.isEmpty() || clientProto.equals(KernelConfig.PROTOCOL_VERSION));
        return r;
    }

    private static int totalCount() {
        int n = Registry.size();
        if (Upstream.ENABLED) {
            try {
                JSONArray remote = Upstream.remoteTools();
                Set<String> seen = new HashSet<>();
                for (Tool t : Registry.all()) seen.add(t.name);
                for (int i = 0; remote != null && i < remote.length(); i++) {
                    JSONObject rt = remote.optJSONObject(i);
                    if (rt == null) continue;
                    String nm = rt.optString("name", "");
                    if (!nm.isEmpty() && !seen.contains(nm)) { seen.add(nm); n++; }
                }
            } catch (Throwable ignored) {}
        }
        return n;
    }

    private static JSONObject toolsList() throws Exception {
        // 1.3.1 优化：tools/list 结果缓存 —— 键 = 注册表写版本 + 上游缓存时间戳，
        // 两者任一变化即重建；客户端初始化高频拉全量清单时不再重复合并 1300+ 工具
        long regVer = Registry.version();
        long upTs = Upstream.cacheTs();
        if (listCache != null && listCacheRegVer == regVer && listCacheUpTs == upTs) {
            return new JSONObject(listCache);
        }
        JSONArray arr = new JSONArray();
        Set<String> seen = new HashSet<>();
        for (Tool t : Registry.all()) { arr.put(t.toJson()); seen.add(t.name); }
        int remoteAdded = 0;
        int schemaPassed = 0;
        if (Upstream.ENABLED) {
            JSONArray remote = Upstream.remoteTools();
            for (int i = 0; remote != null && i < remote.length(); i++) {
                JSONObject rt = remote.optJSONObject(i);
                if (rt == null) continue;
                String n = rt.optString("name", "");
                if (n.isEmpty()) continue;
                if (seen.contains(n)) {
                    // P0-4：共享工具透传上游 inputSchema，中间层不重建；
                    // 上游 schema 没有 properties 时（上游自身残缺）保留本地版
                    JSONObject rs = rt.optJSONObject("inputSchema");
                    JSONObject rp = rs == null ? null : rs.optJSONObject("properties");
                    if (rp != null && rp.length() > 0) {
                        for (int k = 0; k < arr.length(); k++) {
                            JSONObject lt = arr.optJSONObject(k);
                            if (lt != null && n.equals(lt.optString("name"))) {
                                lt.put("inputSchema", rs);
                                schemaPassed++;
                                break;
                            }
                        }
                    }
                    continue;
                }
                arr.put(rt); seen.add(n); remoteAdded++;
            }
        }
        JSONObject r = new JSONObject();
        r.put("tools", arr);
        r.put("local", Registry.size());
        r.put("remote_added", remoteAdded);
        r.put("schema_passthrough", schemaPassed);
        r.put("total", arr.length());
        r.put("upstream_enabled", Upstream.ENABLED);
        listCache = r.toString();
        listCacheRegVer = regVer;
        listCacheUpTs = upTs;
        return new JSONObject(listCache);
    }

    private static volatile String listCache = null;
    private static volatile long listCacheRegVer = -1;
    private static volatile long listCacheUpTs = -1;

    private static JSONObject toolsCall(JSONObject params) {
        String name = params.optString("name", "");
        JSONObject args = params.optJSONObject("arguments");
        if (args == null) args = new JSONObject();
        try {
            Tool tool = Registry.get(name);
            String out;
            if (tool != null) {
                tool.validate(args);
                out = Executor.run(tool, args);
            } else if (Upstream.ENABLED) {
                out = Upstream.call(name, args, 60000);
            } else {
                return errResult("unknown tool: " + name + " (本地 " + Registry.size() + " 个工具)");
            }
            return okResult(out == null ? "" : out);
        } catch (Throwable t) {
            String m = t.getMessage();
            if (m == null || m.isEmpty()) m = t.getClass().getSimpleName();
            return errResult(m);
        }
    }

    private static JSONObject okResult(String text) {
        try {
            JSONObject r = new JSONObject();
            JSONArray content = new JSONArray();
            JSONObject tx = new JSONObject();
            tx.put("type", "text");
            tx.put("text", text);
            content.put(tx);
            r.put("content", content);
            r.put("isError", false);
            return r;
        } catch (Throwable t) { return new JSONObject(); }
    }

    private static JSONObject errResult(String text) {
        try {
            JSONObject r = new JSONObject();
            JSONArray content = new JSONArray();
            JSONObject tx = new JSONObject();
            tx.put("type", "text");
            tx.put("text", text == null ? "error" : text);
            content.put(tx);
            r.put("content", content);
            r.put("isError", true);
            return r;
        } catch (Throwable t) { return new JSONObject(); }
    }

    private static JSONObject reload() throws Exception {
        // 1.3.0：逻辑收敛到 PluginLoader.reloadAll()，与 kernel_reload 工具共用同一实现
        return PluginLoader.reloadAll();
    }

    /** 1.3.0：内核本体不暴露资源，返回规范空清单（此前空 params 直接 METHOD_NOT_FOUND） */
    private static JSONObject resourcesList() {
        JSONObject r = new JSONObject();
        r.put("resources", new JSONArray());
        return r;
    }

    private static JSONObject upstreamInfo() throws Exception {
        JSONObject r = new JSONObject();
        r.put("enabled", Upstream.ENABLED);
        r.put("host", Upstream.HOST);
        r.put("port", Upstream.PORT);
        r.put("healthy", Upstream.healthy());
        r.put("local_tools", Registry.size());
        return r;
    }

    private McpMethods() {}
}
