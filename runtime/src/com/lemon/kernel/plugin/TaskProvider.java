package com.lemon.kernel.plugin;

import com.lemon.kernel.registry.Tool;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 异步任务提供者（小柠檬1号分身 20260920）。
 * 破解 MCP 客户端约 15 秒同步等待上限：
 *   - task_submit 秒回任务号（后台 nohup，与客户端等待脱钩）
 *   - task_poll   轮询状态+输出
 *   - task_list   列最近任务
 * 任务真实时长只受手机限制，与内核 / 客户端超时无关。
 */
public final class TaskProvider implements ToolProvider {

    private static final String DIR = "/data/adb/lemon_kernel/tasks";
    private static volatile long seq = 0;

    @Override public String id() { return "task"; }

    private static JSONObject p(String type, String desc, boolean required) throws Exception {
        JSONObject o = new JSONObject();
        o.put("type", type); o.put("desc", desc); o.put("required", required);
        return o;
    }

    @Override public List<Tool> tools() {
        List<Tool> list = new ArrayList<>();
        try {
            new File(DIR).mkdirs();

            JSONObject submitParams = new JSONObject();
            submitParams.put("cmd", p("string", "要异步执行的 shell 命令", true));
            submitParams.put("tag", p("string", "可选任务标签", false));
            list.add(new Tool("异步任务", "task_submit",
                    "提交后台任务，秒回任务号；长任务不再触发客户端 15 秒同步超时",
                    submitParams, 10000, args -> {
                String cmd = args.optString("cmd", "");
                if (cmd.trim().isEmpty()) throw new IllegalArgumentException("cmd empty");
                String id = "t" + System.currentTimeMillis() + "_" + (seq++);
                File cf = new File(DIR, id + ".cmd");
                File of = new File(DIR, id + ".out");
                writeText(cf, cmd);
                writeText(of, "");
                // 后台执行：完成写 exit 码；nohup + & 立即返回
                String sh = "nohup sh -c " + q(cmd + "; echo $? > " + qn(new File(DIR, id + ".exit").getAbsolutePath()))
                        + " > " + qn(of.getAbsolutePath()) + " 2>&1 & echo $!";
                com.lemon.kernel.util.Shell.Result r = com.lemon.kernel.util.Shell.exec(sh, 5000);
                JSONObject o = new JSONObject();
                o.put("task_id", id);
                o.put("status", "RUNNING");
                o.put("pid", r.out.trim());
                o.put("hint", "用 task_poll 查询，task_id=" + id);
                return o.toString(2);
            }));

            JSONObject pollParams = new JSONObject();
            pollParams.put("task_id", p("string", "task_submit 返回的任务号", true));
            pollParams.put("tail", p("integer", "返回输出末尾字节数，默认3000", false));
            list.add(new Tool("异步任务", "task_poll",
                    "查询异步任务状态(RUNNING/DONE)与输出尾部",
                    pollParams, 10000, args -> {
                String id = args.optString("task_id", "");
                if (id.isEmpty()) throw new IllegalArgumentException("task_id empty");
                int tail = args.has("tail") ? args.optInt("tail", 3000) : 3000;
                if (tail <= 0 || tail > 100000) tail = 3000;
                File ef = new File(DIR, id + ".exit");
                File of = new File(DIR, id + ".out");
                if (!new File(DIR, id + ".cmd").exists()) {
                    throw new IllegalArgumentException("task not found: " + id);
                }
                JSONObject o = new JSONObject();
                o.put("task_id", id);
                if (ef.exists()) {
                    o.put("status", "DONE");
                    o.put("exit", readText(ef).trim());
                } else {
                    o.put("status", "RUNNING");
                }
                o.put("output_tail", tailText(of, tail));
                return o.toString(2);
            }));

            list.add(new Tool("异步任务", "task_list",
                    "列出最近 20 个异步任务状态",
                    new JSONObject(), 10000, args -> {
                File[] fs = new File(DIR).listFiles((d, n) -> n.endsWith(".cmd"));
                if (fs == null) fs = new File[0];
                Arrays.sort(fs, Comparator.comparingLong(File::lastModified).reversed());
                JSONArray arr = new JSONArray();
                int n = 0;
                for (File f : fs) {
                    if (n++ >= 20) break;
                    String id = f.getName().substring(0, f.getName().length() - 4);
                    JSONObject o = new JSONObject();
                    o.put("task_id", id);
                    File ef = new File(DIR, id + ".exit");
                    o.put("status", ef.exists() ? "DONE" : "RUNNING");
                    if (ef.exists()) o.put("exit", readText(ef).trim());
                    String c = readText(f);
                    o.put("cmd", c.length() > 80 ? c.substring(0, 80) : c);
                    arr.put(o);
                }
                return arr.toString(2);
            }));

        } catch (Throwable t) {
            System.out.println("[lemon-kernel] TaskProvider init error: " + t);
        }
        return list;
    }

    /** shell 单引号转义 */
    private static String q(String s) {
        if (s == null) s = "";
        return "'" + s.replace("'", "'\\''") + "'";
    }

    /** 直接给 nohup 重定向用：不做 shell 引号，仅原样 */
    private static String qn(String s) { return s; }

    private static void writeText(File f, String s) throws Exception {
        FileOutputStream o = new FileOutputStream(f);
        o.write(s.getBytes("UTF-8"));
        o.close();
    }

    private static String readText(File f) {
        try {
            FileInputStream in = new FileInputStream(f);
            byte[] b = new byte[(int) f.length()];
            int off = 0, r;
            while (off < b.length && (r = in.read(b, off, b.length - off)) > 0) off += r;
            in.close();
            return new String(b, 0, off, "UTF-8");
        } catch (Throwable t) { return ""; }
    }

    private static String tailText(File f, int n) {
        try {
            if (!f.exists()) return "";
            long len = f.length();
            long skip = len > n ? len - n : 0;
            FileInputStream in = new FileInputStream(f);
            in.skip(skip);
            byte[] b = new byte[(int) (len - skip)];
            int off = 0, r;
            while (off < b.length && (r = in.read(b, off, b.length - off)) > 0) off += r;
            in.close();
            return new String(b, 0, off, "UTF-8");
        } catch (Throwable t) { return ""; }
    }
}
