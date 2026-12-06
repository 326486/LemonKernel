package com.lemon.kernel.registry;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 工具定义：名称/分类/描述/类型化参数schema/处理函数。
 * M6 增强：params 支持 type/required/enum/min/max，提供 validate() 强校验。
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
     * 参数强校验：必填存在性 + 类型 + 枚举 + 范围。
     * 校验失败抛 IllegalArgumentException（由执行层转 -32602）。
     */
    public void validate(JSONObject args) {
        if (args == null) args = new JSONObject();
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
            switch (type) {
                case "integer":
                case "number":
                    if (!(v instanceof Number)) {
                        throw new IllegalArgumentException("param '" + k + "' must be " + type);
                    }
                    double d = ((Number) v).doubleValue();
                    if (def.has("min") && d < def.optDouble("min")) {
                        throw new IllegalArgumentException("param '" + k + "' below min " + def.optDouble("min"));
                    }
                    if (def.has("max") && d > def.optDouble("max")) {
                        throw new IllegalArgumentException("param '" + k + "' above max " + def.optDouble("max"));
                    }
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
