package com.lemon.kernel.proxy;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 上游代理：本地没有的工具转发旧内核执行；并把上游 tools/list 合并进本地列表。
 *  M9-D：加健康探针（带缓存）+ 连续失败熔断，避免上游挂掉时反复长超时。
 */
public final class Upstream {

    public static volatile String HOST = "127.0.0.1";
    public static volatile int PORT = 8786;
    public static volatile boolean ENABLED = "true".equalsIgnoreCase(System.getProperty("lemon.upstream", "false"));

    private static final int BREAKER_THRESHOLD = 3;   // 连续失败 N 次熔断
    private static final long BREAKER_COOLDOWN = 15000; // 熔断冷却 15s

    private static volatile JSONArray cachedTools = null;
    private static volatile long cacheTs = 0;
    private static final long CACHE_TTL = 60000;

    private static volatile long lastHealthyTs = 0;
    private static volatile boolean lastHealthy = false;
    private static final AtomicInteger failStreak = new AtomicInteger(0);
    private static volatile long breakerOpenTs = 0;

    /** 熔断是否打开 */
    public static boolean breakerOpen() {
        if (breakerOpenTs == 0) return false;
        if (System.currentTimeMillis() - breakerOpenTs > BREAKER_COOLDOWN) {
            breakerOpenTs = 0; failStreak.set(0); return false; // 冷却结束，半开
        }
        return true;
    }

    /** 健康探针：轻量 ping，带 5s 缓存 */
    public static boolean healthy() {
        long now = System.currentTimeMillis();
        if (now - lastHealthyTs < 5000) return lastHealthy;
        boolean ok = false;
        try {
            JSONObject req = new JSONObject();
            req.put("jsonrpc", "2.0"); req.put("id", 1); req.put("method", "ping");
            post(req.toString().getBytes(StandardCharsets.UTF_8), 3000);
            ok = true;
        } catch (Throwable t) { ok = false; }
        lastHealthy = ok; lastHealthyTs = now;
        return ok;
    }

    public static String call(String toolName, JSONObject args, long timeoutMs) throws Exception {
        if (breakerOpen()) throw new Exception("upstream breaker open: " + HOST + ":" + PORT);
        JSONObject req = new JSONObject();
        req.put("jsonrpc", "2.0");
        req.put("id", 1);
        req.put("method", "tools/call");
        JSONObject p = new JSONObject();
        p.put("name", toolName);
        p.put("arguments", args == null ? new JSONObject() : args);
        req.put("params", p);
        String resp;
        try {
            resp = post(req.toString().getBytes(StandardCharsets.UTF_8), timeoutMs);
            failStreak.set(0);
        } catch (Throwable t) {
            if (failStreak.incrementAndGet() >= BREAKER_THRESHOLD) breakerOpenTs = System.currentTimeMillis();
            throw new Exception("upstream call failed: " + t.getMessage(), t);
        }
        JSONObject r = new JSONObject(resp);
        if (r.has("error")) {
            JSONObject e = r.optJSONObject("error");
            throw new Exception("upstream error: " + (e == null ? "?" : e.optString("message")));
        }
        JSONObject result = r.optJSONObject("result");
        if (result == null) return "";
        if (result.has("content")) {
            JSONArray arr = result.optJSONArray("content");
            StringBuilder sb = new StringBuilder();
            for (int i = 0; arr != null && i < arr.length(); i++) {
                JSONObject c = arr.optJSONObject(i);
                if (c != null && "text".equals(c.optString("type"))) sb.append(c.optString("text"));
            }
            return sb.toString();
        }
        return result.toString();
    }

    public static JSONArray remoteTools() {
        long now = System.currentTimeMillis();
        JSONArray c = cachedTools;
        if (c != null && now - cacheTs < CACHE_TTL) return c;
        synchronized (Upstream.class) {
            if (cachedTools != null && System.currentTimeMillis() - cacheTs < CACHE_TTL) return cachedTools;
            try {
                JSONObject req = new JSONObject();
                req.put("jsonrpc", "2.0");
                req.put("id", 1);
                req.put("method", "tools/list");
                String resp = post(req.toString().getBytes(StandardCharsets.UTF_8), 10000);
                JSONObject r = new JSONObject(resp);
                JSONObject result = r.optJSONObject("result");
                JSONArray arr = result == null ? null : result.optJSONArray("tools");
                if (arr != null) { cachedTools = arr; cacheTs = System.currentTimeMillis(); }
                return arr;
            } catch (Throwable t) {
                return c;
            }
        }
    }

    public static void invalidate() { cachedTools = null; cacheTs = 0; }

    private static String post(byte[] body, long timeoutMs) throws Exception {
        Socket s = new Socket();
        try {
            s.connect(new InetSocketAddress(HOST, PORT), (int) Math.min(timeoutMs, 10000));
            s.setSoTimeout((int) Math.min(timeoutMs, 30000));
            OutputStream out = s.getOutputStream();
            String head = "POST / HTTP/1.1\r\nHost: " + HOST + ":" + PORT
                    + "\r\nContent-Type: application/json\r\nContent-Length: " + body.length
                    + "\r\nConnection: close\r\n\r\n";
            out.write(head.getBytes(StandardCharsets.UTF_8));
            out.write(body);
            out.flush();
            InputStream in = s.getInputStream();
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
            String raw = new String(bo.toByteArray(), StandardCharsets.UTF_8);
            int idx = raw.indexOf("\r\n\r\n");
            if (idx < 0) idx = raw.indexOf("\n\n");
            return idx < 0 ? raw : raw.substring(idx + (raw.charAt(idx + 1) == '\n' ? 2 : 4));
        } finally {
            try { s.close(); } catch (Throwable ignored) {}
        }
    }

    private Upstream() {}
}
