package com.lemon.kernel.registry;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 工具定义：名称/分类/描述/类型化参数schema/处理函数。
 * M6 增强：params 支持 type/required/enum/min/max，提供 validate() 强校验。
 * P0-2 (261127 合入 1.3.2)：入口加参数别名归一表，required/调用名与 schema 名冲突时映射到 schema 真名。
 */
public final class Tool {

    public interface Handler {
        String handle(JSONObject args) throws Exception;
    }

    public final String category;
    public final String name;
    public final String description;
    /** name -> {type, desc, required, enum?, min?, max?} */
    public final JSONObject params;
    public final int timeoutMs;
    public final Handler handler;

    public volatile long calls = 0;
    public volatile long failures = 0;
    public volatile long lastMs = 0;

    // ---- 1.3.2 超时熔断器状态（只由 Executor 维护）----
    public volatile int consecTimeouts = 0;   // 连续超时计数，成功即清零
    public volatile long openUntil = 0;       // 熔断开启截止时间戳(ms)，0=未开启

    /** P0-2 别名归一表：{短名, 长名} 成对出现，后续加一行即可扩展 */
    private static final String[][] ALIAS = {
        {"kw", "keyword"}, {"comp", "pkg"}, {"val", "value"}, {"ms", "dur"}
    };

    public Tool(String category, String name, String description,
                JSONObject params, int timeoutMs, Handler handler) {
        this.category = category == null ? "?" : category;
        this.name = name;
        this.description = description == null ? "" : description;
        this.params = params == null ? new JSONObject() : params;
        this.timeoutMs = timeoutMs <= 0 ? 60000 : timeoutMs;
        this.handler = handler;
    }

    /**
     * P0-2 别名归一：schema 只声明了别名其中一边时，把调用方传的另一边映射到 schema 真名。
     * 双向：schema 用短名则收长名，schema 用长名则收短名；两边都声明或都没声明时不动。
     */
    static void normalizeArgs(JSONObject args, JSONObject schema) {
        if (args == null || schema == null) return;
        for (String[] p : ALIAS) {
            try {
                String a = p[0], b = p[1];
                if (schema.has(a) && !schema.has(b)) {
                    if (args.has(b) && !args.has(a)) { args.put(a, args.get(b)); args.remove(b); }
                } else if (schema.has(b) && !schema.has(a)) {
                    if (args.has(a) && !args.has(b)) { args.put(b, args.get(a)); args.remove(a); }
                }
            } catch (Throwable ignored) {}
        }
    }

    /**
     * 参数强校验：必填存在性 + 类型 + 枚举 + 范围。
     * 校验失败抛 IllegalArgumentException（由执行层转 -32602）。
     */
    public void validate(JSONObject args) {
        if (args == null) args = new JSONObject();
        normalizeArgs(args, params);
        java.util.Iterator<String> it = params.keys();
        while (it.hasNext()) {
            String k = it.next();
            JSONObject def = params.optJSONObject(k);
            if (def == null) continue;
            boolean required = def.optBoolean("required", false);
            String type = def.optString("type", "string");
            boolean has = args.has(k) && !args.isNull(k);
            if (required && !has) {
                throw new IllegalArgumentException("missing required param: " + k);
            }
            if (!has) continue;
            Object v = args.opt(k);
            double d = 0;
            switch (type) {
                case "integer":
                    if (!(v instanceof Number)) {
                        throw new IllegalArgumentException("param '" + k + "' must be integer");
                    }
                    d = ((Number) v).doubleValue();
                    if (Double.isNaN(d) || Double.isInfinite(d) || d != Math.rint(d)) {
                        throw new IllegalArgumentException("param '" + k + "' must be integer");
                    }
                    break;
                case "number":
                    if (!(v instanceof Number)) {
                        throw new IllegalArgumentException("param '" + k + "' must be number");
                    }
                    d = ((Number) v).doubleValue();
                    break;
                case "boolean":
                    if (!(v instanceof Boolean)) {
                        throw new IllegalArgumentException("param '" + k + "' must be boolean");
                    }
                    break;
                case "string":
                default:
                    if (!(v instanceof String)) {
                        throw new IllegalArgumentException("param '" + k + "' must be string");
                    }
                    JSONArray en = def.optJSONArray("enum");
                    if (en != null) {
                        boolean ok = false;
                        for (int i = 0; i < en.length(); i++) {
                            if (String.valueOf(en.opt(i)).equals(v)) { ok = true; break; }
                        }
                        if (!ok) throw new IllegalArgumentException("param '" + k + "' not in enum");
                    }
                    break;
            }
            if (type.equals("integer") || type.equals("number")) {
                if (def.has("min") && d < def.optDouble("min")) {
                    throw new IllegalArgumentException("param '" + k + "' below min " + def.optDouble("min"));
                }
                if (def.has("max") && d > def.optDouble("max")) {
                    throw new IllegalArgumentException("param '" + k + "' above max " + def.optDouble("max"));
                }
            }
        }
    }

    public JSONObject inputSchema() throws Exception {
        JSONObject schema = new JSONObject();
        schema.put("type", "object");
        JSONObject props = new JSONObject();
        JSONArray required = new JSONArray();
        java.util.Iterator<String> it = params.keys();
        while (it.hasNext()) {
            String k = it.next();
            JSONObject def = params.optJSONObject(k);
            JSONObject p = new JSONObject();
            if (def != null) {
                p.put("type", def.optString("type", "string"));
                p.put("description", def.optString("desc", ""));
                if (def.has("enum")) p.put("enum", def.optJSONArray("enum"));
                if (def.has("min")) p.put("minimum", def.optDouble("min"));
                if (def.has("max")) p.put("maximum", def.optDouble("max"));
                if (def.optBoolean("required", false)) required.put(k);
            } else {
                p.put("type", "string");
            }
            props.put(k, p);
        }
        schema.put("properties", props);
        if (required.length() > 0) schema.put("required", required);
        return schema;
    }

    public JSONObject toJson() throws Exception {
        JSONObject o = new JSONObject();
        o.put("name", name);
        o.put("description", "[" + category + "] " + description);
        o.put("inputSchema", inputSchema());
        return o;
    }
}
