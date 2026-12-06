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

/** MCP 方法路由：initialize / tools/* / ping / kernel/* 。M10.2 修 isError + 计数口径统一 */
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
        JSONArray arr = new JSONArray();
        Set<String> seen = new HashSet<>();
        for (Tool t : Registry.all()) { arr.put(t.toJson()); seen.add(t.name); }
        int remoteAdded = 0;
        if (Upstream.ENABLED) {
            JSONArray remote = Upstream.remoteTools();
            for (int i = 0; remote != null && i < remote.length(); i++) {
                JSONObject rt = remote.optJSONObject(i);
                if (rt == null) continue;
                String n = rt.optString("name", "");
                if (n.isEmpty() || seen.contains(n)) continue;
                arr.put(rt); seen.add(n); remoteAdded++;
            }
        }
        JSONObject r = new JSONObject();
        r.put("tools", arr);
        r.put("local", Registry.size());
        r.put("remote_added", remoteAdded);
        r.put("total", arr.length());
        r.put("upstream_enabled", Upstream.ENABLED);
        return r;
    }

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
        int removed = 0;
        removed += Registry.unregisterByCategory("Dyn");
        removed += Registry.unregisterByCategory("Legacy");
        removed += Registry.unregisterByCategory("插件");
        List<String> report = PluginLoader.loadAll();
        JSONObject r = new JSONObject();
        r.put("removed", removed);
        r.put("total", Registry.size());
        JSONArray arr = new JSONArray();
        for (String s : report) arr.put(s);
        r.put("report", arr);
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
