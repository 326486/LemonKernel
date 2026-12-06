package com.lemon.kernel.transport;

import com.lemon.kernel.KernelConfig;
import com.lemon.kernel.protocol.JsonRpc;
import com.lemon.kernel.protocol.McpMethods;
import com.lemon.kernel.obs.Metrics;
import com.lemon.kernel.proxy.Upstream;
import com.lemon.kernel.registry.Registry;
import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

/**
 * 传输层：极简 HTTP/1.1，仅监听回环。
 * 支持 POST(JSON-RPC) / GET /healthz /metrics /version / OPTIONS(CORS)。
 *  v2 修复：支持 Transfer-Encoding: chunked；body 上限 1MB 防 OOM。
 *  M9-A：新增 /metrics 结构化指标 与 /version；/healthz 升级为聚合健康视图。
 */
public final class HttpTransport {

    private static final int MAX_BODY = 3 * 1024 * 1024; // 3MB (20260920 raised by 小柠檬1号分身)

    public static void serve(final int port) {
        new Thread(() -> {
            try {
                ServerSocket ss = new ServerSocket(port, 512,
                        java.net.InetAddress.getByName("127.0.0.1"));
                log("listen 127.0.0.1:" + port);
                while (true) {
                    final Socket s = ss.accept();
                    Thread t = new Thread(() -> handle(s), "lemon-conn");
                    t.setDaemon(true);
                    t.start();
                }
            } catch (Throwable t) {
                log("transport down on " + port + ": " + t);
            }
        }, "lemon-listen-" + port).start();
    }

    private static void handle(Socket s) {
        try {
            s.setSoTimeout(30000);
            BufferedInputStream in = new BufferedInputStream(s.getInputStream());
            String headers = readHeaders(in);
            if (headers == null) { s.close(); return; }
            String[] lines = headers.split("\r\n");
            String requestLine = lines[0];
            int contentLength = -1;
            boolean chunked = false;
            for (String h : lines) {
                int idx = h.indexOf(':');
                if (idx > 0) {
                    String k = h.substring(0, idx).trim();
                    String v = h.substring(idx + 1).trim().toLowerCase();
                    if (k.equalsIgnoreCase("Content-Length")) {
                        try { contentLength = Integer.parseInt(v); } catch (Throwable ignored) {}
                    } else if (k.equalsIgnoreCase("Transfer-Encoding") && v.contains("chunked")) {
                        chunked = true;
                    }
                }
            }
            String[] rl = requestLine.split(" ");
            String method = rl.length > 0 ? rl[0] : "";
            String path = rl.length > 1 ? rl[1] : "/";
            OutputStream out = s.getOutputStream();

            if (method.equals("OPTIONS")) {
                writeResponse(out, 204, "No Content", "", true);
            } else if (method.equals("GET") && path.startsWith("/healthz")) {
                String h = "{\"status\":\"ok\",\"server\":\"" + KernelConfig.SERVER_NAME
                        + "\",\"version\":\"" + KernelConfig.VERSION
                        + "\",\"protocol\":\"" + KernelConfig.PROTOCOL_VERSION
                        + "\",\"tools\":" + Registry.size()
                        + ",\"upstream\":" + Upstream.ENABLED + "}";
                writeResponse(out, 200, "OK", h, false);
            } else if (method.equals("GET") && path.startsWith("/metrics")) {
                writeResponse(out, 200, "OK", Metrics.json().toString(), false);
            } else if (method.equals("GET") && path.startsWith("/version")) {
                writeResponse(out, 200, "OK",
                        "{\"server\":\"" + KernelConfig.SERVER_NAME
                        + "\",\"version\":\"" + KernelConfig.VERSION
                        + "\",\"protocol\":\"" + KernelConfig.PROTOCOL_VERSION + "\"}", false);
            } else if (method.equals("POST")) {
                if (contentLength > MAX_BODY) {
                    writeResponse(out, 413, "Payload Too Large",
                            JsonRpc.error(null, JsonRpc.INVALID_REQUEST, "body too large").toString(), false);
                    out.flush(); s.close(); return;
                }
                byte[] body;
                if (chunked) body = readChunked(in);
                else if (contentLength > 0) body = readN(in, contentLength);
                else body = new byte[0];
                if (body.length > MAX_BODY) {
                    writeResponse(out, 413, "Payload Too Large",
                            JsonRpc.error(null, JsonRpc.INVALID_REQUEST, "body too large").toString(), false);
                    out.flush(); s.close(); return;
                }
                String resp;
                try {
                    JSONObject req = new JSONObject(new String(body, StandardCharsets.UTF_8));
                    JSONObject r = McpMethods.dispatch(req);
                    resp = r == null ? "" : r.toString();
                } catch (Throwable t) {
                    resp = JsonRpc.error(null, JsonRpc.PARSE_ERROR, "parse error: " + t.getMessage()).toString();
                }
                if (resp.isEmpty()) writeResponse(out, 202, "Accepted", "", false);
                else writeResponse(out, 200, "OK", resp, false);
            } else {
                writeResponse(out, 404, "Not Found", "", false);
            }
            out.flush();
            s.close();
        } catch (Throwable t) {
            try { s.close(); } catch (Throwable ignored) {}
        }
    }

    private static byte[] readChunked(InputStream in) throws Exception {
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        while (true) {
            String sizeLine = readLine(in);
            if (sizeLine == null) break;
            sizeLine = sizeLine.trim();
            int semi = sizeLine.indexOf(';');
            if (semi >= 0) sizeLine = sizeLine.substring(0, semi);
            if (sizeLine.isEmpty()) continue;
            int size;
            try { size = Integer.parseInt(sizeLine, 16); } catch (Throwable t) { break; }
            if (size == 0) { readLine(in); break; }
            if (bo.size() + size > MAX_BODY) throw new Exception("chunked body too large");
            byte[] chunk = readN(in, size);
            bo.write(chunk);
            readLine(in);
        }
        return bo.toByteArray();
    }

    private static byte[] readN(InputStream in, int n) throws Exception {
        byte[] b = new byte[n];
        int off = 0;
        while (off < n) {
            int r = in.read(b, off, n - off);
            if (r < 0) break;
            off += r;
        }
        if (off < n) {
            byte[] trimmed = new byte[off];
            System.arraycopy(b, 0, trimmed, 0, off);
            return trimmed;
        }
        return b;
    }

    private static String readLine(InputStream in) throws Exception {
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        int c;
        while ((c = in.read()) >= 0) {
            if (c == '\n') break;
            if (c != '\r') bo.write(c);
            if (bo.size() > 4096) break;
        }
        return c < 0 && bo.size() == 0 ? null : new String(bo.toByteArray(), StandardCharsets.UTF_8);
    }

    private static String readHeaders(InputStream in) throws Exception {
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        int prev3 = -1, prev2 = -1, prev1 = -1, c;
        while ((c = in.read()) >= 0) {
            bo.write(c);
            if (prev3 == '\r' && prev2 == '\n' && prev1 == '\r' && c == '\n') break;
            prev3 = prev2; prev2 = prev1; prev1 = c;
            if (bo.size() > 65536) break;
        }
        return bo.size() == 0 ? null : new String(bo.toByteArray(), StandardCharsets.UTF_8);
    }

    private static void writeResponse(OutputStream out, int code, String msg, String body, boolean noContent) throws Exception {
        byte[] b = body.getBytes(StandardCharsets.UTF_8);
        String head = "HTTP/1.1 " + code + " " + msg + "\r\n"
                + "Content-Type: application/json; charset=utf-8\r\n"
                + "Content-Length: " + (noContent ? 0 : b.length) + "\r\n"
                + "Access-Control-Allow-Origin: *\r\n"
                + "Access-Control-Allow-Methods: POST, GET, OPTIONS\r\n"
                + "Access-Control-Allow-Headers: Content-Type\r\n"
                + "Connection: close\r\n\r\n";
        out.write(head.getBytes(StandardCharsets.UTF_8));
        if (!noContent) out.write(b);
    }

    private static void log(String s) {
        System.out.println("[lemon-kernel] " + s);
    }

    private HttpTransport() {}
}
