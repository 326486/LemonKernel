package com.lemon.kernel.protocol;

import org.json.JSONObject;

/** JSON-RPC 2.0 错误码与响应封装 */
public final class JsonRpc {
    public static final int PARSE_ERROR = -32700;
    public static final int INVALID_REQUEST = -32600;
    public static final int METHOD_NOT_FOUND = -32601;
    public static final int INVALID_PARAMS = -32602;
    public static final int INTERNAL_ERROR = -32603;

    public static JSONObject result(Object id, Object result) {
        JSONObject o = new JSONObject();
        try {
            o.put("jsonrpc", "2.0");
            o.put("id", id == null ? JSONObject.NULL : id);
            o.put("result", result == null ? JSONObject.NULL : result);
        } catch (Throwable t) {
            throw new RuntimeException("jsonrpc result build failed: " + t, t);
        }
        return o;
    }

    public static JSONObject error(Object id, int code, String message) {
        JSONObject o = new JSONObject();
        try {
            o.put("jsonrpc", "2.0");
            o.put("id", id == null ? JSONObject.NULL : id);
            JSONObject e = new JSONObject();
            e.put("code", code);
            e.put("message", message == null ? "" : message);
            o.put("error", e);
        } catch (Throwable t) {
            throw new RuntimeException("jsonrpc error build failed: " + t, t);
        }
        return o;
    }

    private JsonRpc() {}
}
