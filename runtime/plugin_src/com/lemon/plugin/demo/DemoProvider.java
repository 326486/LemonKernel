package com.lemon.plugin.demo;

import com.lemon.kernel.guard.Guard;
import com.lemon.kernel.plugin.ToolProvider;
import com.lemon.kernel.registry.Tool;
import com.lemon.kernel.util.Shell;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;

/** class 插件示例：验证 ServiceLoader 热加载 */
public final class DemoProvider implements ToolProvider {

    @Override public String id() { return "demo-class-plugin"; }

    private static JSONObject p(String type, String desc, boolean req) throws Exception {
        JSONObject o = new JSONObject();
        o.put("type", type); o.put("desc", desc); o.put("required", req);
        return o;
    }

    @Override public List<Tool> tools() {
        List<Tool> list = new ArrayList<>();
        try {
            JSONObject a = new JSONObject();
            list.add(new Tool("插件", "plugin_hello",
                    "class 插件示例：返回问候",
                    a, 10000, args -> "hello from class plugin @ " + System.currentTimeMillis()));

            JSONObject b = new JSONObject();
            b.put("cmd", p("string", "命令", true));
            list.add(new Tool("插件", "plugin_sh",
                    "class 插件示例：执行 shell",
                    b, 30000, args -> {
                        String cmd = Guard.require(args, "cmd");
                        Shell.Result r = Shell.exec(cmd, 25000);
                        return "[exit=" + r.code + "]\n" + r.out;
                    }));
        } catch (Throwable t) {
            throw new RuntimeException("demo plugin init failed", t);
        }
        return list;
    }
}
