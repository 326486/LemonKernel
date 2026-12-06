package com.lemon.kernel.util;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

/**
 * 内核内 shell 执行器。
 * 内核由 Magisk service.sh 以 root 拉起(app_process64)，故直接 ProcessBuilder 即可。
 */
public final class Shell {

    public static class Result {
        public final int code;
        public final String out;
        public Result(int code, String out) { this.code = code; this.out = out; }
    }

    /** 单引号包裹做 shell 转义，防止参数注入 */
    public static String q(String s) {
        if (s == null) s = "";
        return "'" + s.replace("'", "'\\''") + "'";
    }

    public static Result exec(String cmd, long timeoutMs) {
        Process p = null;
        try {
            p = new ProcessBuilder("sh", "-c", cmd).redirectErrorStream(true).start();
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            final InputStream in = p.getInputStream();
            final Process fp = p;
            Thread drain = new Thread(() -> {
                try {
                    byte[] buf = new byte[4096];
                    int n;
                    while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
                } catch (Throwable ignored) {}
            });
            drain.start();
            boolean done = p.waitFor(timeoutMs, java.util.concurrent.TimeUnit.MILLISECONDS);
            if (!done) { p.destroyForcibly(); drain.join(1000); }
            else drain.join(2000);
            int code = done ? p.exitValue() : 124;
            return new Result(code, new String(bo.toByteArray(), "UTF-8"));
        } catch (Throwable t) {
            return new Result(-1, "exec error: " + t);
        } finally {
            if (p != null) try { p.destroy(); } catch (Throwable ignored) {}
        }
    }

    private Shell() {}
}
