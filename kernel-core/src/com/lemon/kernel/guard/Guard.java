package com.lemon.kernel.guard;

import org.json.JSONObject;

/**
 * 安全层：参数存在性/类型/取值白名单校验。
 * 旧内核参数全靠手写 Reg.s()/scrub()，散乱；这里统一入口。
 */
public final class Guard {

    /** 取必填字符串，缺失抛异常 */
    public static String require(JSONObject args, String key) {
        String v = args == null ? null : args.optString(key, null);
        if (v == null || v.trim().isEmpty()) {
            throw new IllegalArgumentException("missing required param: " + key);
        }
        return v.trim();
    }

    public static String opt(JSONObject args, String key, String def) {
        if (args == null) return def;
        String v = args.optString(key, def);
        return v == null ? def : v;
    }

    public static int optInt(JSONObject args, String key, int def) {
        if (args == null) return def;
        try { return args.optInt(key, def); } catch (Throwable t) { return def; }
    }

    /** 路径安全：仅允许 [A-Za-z0-9._/-]，且不含 .. 跳出 */
    public static String path(JSONObject args, String key, String def) {
        String v = opt(args, key, def);
        if (v == null) return def;
        if (!v.matches("[A-Za-z0-9._/\\-]+")) {
            throw new IllegalArgumentException("unsafe path: " + v);
        }
        if (v.contains("..")) throw new IllegalArgumentException("path traversal not allowed");
        return v;
    }

    /** 数值范围 */
    public static int range(JSONObject args, String key, int def, int min, int max) {
        int v = optInt(args, key, def);
        if (v < min) v = min;
        if (v > max) v = max;
        return v;
    }

    private Guard() {}
}
