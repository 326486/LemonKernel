package com.lemon.plugin.xb;

import com.lemon.kernel.guard.Guard;
import com.lemon.kernel.plugin.ToolProvider;
import com.lemon.kernel.registry.Tool;
import com.lemon.kernel.util.Shell;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/**
 * 小柠檬 · X浏览器 CDP 控制插件  建档 20260926
 *
 * 原理：X浏览器 WebView 自带 CDP 调试通道 (@webview_devtools_remote_<pid>)，
 *      由 xbmcp_bridge.sh 用 socat 转发到 127.0.0.1:9222，
 *      本插件经 /data/local/tmp/xbcdp.sh 下发 CDP 指令。
 */
public final class XBrowserProvider implements ToolProvider {

    private static final String CDP  = "/data/local/tmp/xbcdp.sh";
    private static final String BASH = "/data/data/com.termux/files/usr/bin/bash";

    @Override public String id() { return "xbmcp-browser-plugin"; }

    private static JSONObject p(String type, String desc, boolean req) throws Exception {
        JSONObject o = new JSONObject();
        o.put("type", type); o.put("desc", desc); o.put("required", req);
        return o;
    }

    private static String run(String sub, int timeoutMs) {
        Shell.Result r = Shell.exec(BASH + " " + CDP + " " + sub, timeoutMs);
        String out = (r.out == null ? "" : r.out).trim();
        return out.isEmpty() ? ("[exit=" + r.code + "]") : out;
    }

    @Override public List<Tool> tools() {
        List<Tool> list = new ArrayList<Tool>();
        try {
            list.add(new Tool("X浏览器", "xb_status",
                    "X浏览器 CDP 状态：当前 URL / 标题",
                    new JSONObject(), 30000,
                    args -> "url  : " + run("url", 20000) + "\ntitle: " + run("title", 20000)));

            JSONObject a2 = new JSONObject();
            a2.put("url", p("string", "目标网址", true));
            list.add(new Tool("X浏览器", "xb_nav",
                    "让 X浏览器导航到指定网址",
                    a2, 40000,
                    args -> run("nav " + q(Guard.require(args, "url")), 30000)));

            JSONObject a3 = new JSONObject();
            a3.put("js", p("string", "JavaScript 表达式", true));
            list.add(new Tool("X浏览器", "xb_eval",
                    "在 X浏览器当前页面执行 JavaScript（返回原始 CDP JSON）",
                    a3, 40000,
                    args -> run("eval " + q(Guard.require(args, "js")), 30000)));

            JSONObject a4 = new JSONObject();
            a4.put("selector", p("string", "CSS 选择器（可空=body）", false));
            list.add(new Tool("X浏览器", "xb_text",
                    "取 X浏览器页面（或指定元素）的文本内容",
                    a4, 40000,
                    args -> {
                        String sel = args.optString("selector", "");
                        return run(sel.isEmpty() ? "text" : "text " + q(sel), 30000);
                    }));

            JSONObject a5 = new JSONObject();
            a5.put("selector", p("string", "CSS 选择器（可空=html）", false));
            list.add(new Tool("X浏览器", "xb_html",
                    "取 X浏览器页面（或指定元素）的 HTML",
                    a5, 40000,
                    args -> {
                        String sel = args.optString("selector", "");
                        return run(sel.isEmpty() ? "html" : "html " + q(sel), 30000);
                    }));

            JSONObject a6 = new JSONObject();
            a6.put("selector", p("string", "CSS 选择器", true));
            list.add(new Tool("X浏览器", "xb_click",
                    "点击 X浏览器页面中的元素",
                    a6, 40000,
                    args -> run("click " + q(Guard.require(args, "selector")), 30000)));

            JSONObject a7 = new JSONObject();
            a7.put("selector", p("string", "输入框 CSS 选择器", true));
            a7.put("text", p("string", "要输入的文本", true));
            list.add(new Tool("X浏览器", "xb_type",
                    "向 X浏览器页面的输入框填写文本",
                    a7, 40000,
                    args -> run("type " + q(Guard.require(args, "selector")) + " " + q(Guard.require(args, "text")), 30000)));

            JSONObject a8 = new JSONObject();
            a8.put("path", p("string", "保存路径（可空）", false));
            list.add(new Tool("X浏览器", "xb_shot",
                    "对 X浏览器当前页面截图（JPEG，默认 /data/local/tmp/xbshot.jpg）",
                    a8, 60000,
                    args -> {
                        String pth = args.optString("path", "");
                        return run(pth.isEmpty() ? "shot" : "shot " + q(pth), 50000);
                    }));

            JSONObject a9 = new JSONObject();
            a9.put("cmd", p("string", "xbcdp 子命令：url/title/links/imgs/forms/count/attr/wait/scroll/clickxy/back/forward/reload/raw", true));
            list.add(new Tool("X浏览器", "xb_cmd",
                    "通用 X浏览器 CDP 命令入口",
                    a9, 50000,
                    args -> run(Guard.require(args, "cmd"), 40000)));

        } catch (Throwable t) {
            throw new RuntimeException("XBrowserProvider init failed", t);
        }
        return list;
    }

    /** 双引号包裹 + 转义，避免单引号地狱 */
    private static String q(String s) {
        if (s == null) return "\"\"";
        StringBuilder sb = new StringBuilder("\"");
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '"' || c == 0x5c || c == '$' || c == 0x60) sb.append((char) 0x5c);
            sb.append(c);
        }
        sb.append("\"");
        return sb.toString();
    }
}