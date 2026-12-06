package com.lemon.kernel.obs;

import com.lemon.kernel.KernelConfig;
import java.io.File;
import java.io.FileWriter;
import java.text.SimpleDateFormat;
import java.util.Date;

/** 结构化审计日志：每笔 tools/call 落一行，用于回溯与统计 */
public final class Audit {

    private static final Object LOCK = new Object();
    private static final SimpleDateFormat FMT = new SimpleDateFormat("yyyy-MM-dd HH:mm:ss");
    private static volatile File FILE;

    public static void log(String event, String tool, long ms, boolean ok, String detail) {
        try {
            File f = file();
            String line = FMT.format(new Date()) + " | " + event + " | " + tool
                    + " | " + ms + "ms | " + (ok ? "OK" : "FAIL")
                    + (detail == null || detail.isEmpty() ? "" : " | " + detail) + "\n";
            synchronized (LOCK) {
                FileWriter w = new FileWriter(f, true);
                w.write(line);
                w.close();
            }
        } catch (Throwable ignored) {}
    }

    private static File file() {
        File f = FILE;
        if (f == null) {
            File dir = new File(KernelConfig.LOG_DIR);
            if (!dir.exists()) dir.mkdirs();
            f = new File(dir, "audit.log");
            FILE = f;
        }
        return f;
    }

    private Audit() {}
}
