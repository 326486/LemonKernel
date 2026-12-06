package com.lemon.kernel;

import com.lemon.kernel.plugin.BuiltinProvider;
import com.lemon.kernel.plugin.PluginLoader;
import com.lemon.kernel.plugin.ToolProvider;
import com.lemon.kernel.plugin.TaskProvider;
import com.lemon.kernel.registry.Registry;
import com.lemon.kernel.registry.Tool;
import com.lemon.kernel.transport.HttpTransport;
import java.util.List;

/** 内核主入口：app_process64 拉起 */
public class KernelMain {

    public static void main(String[] args) {
        Boot.touch();
        System.out.println("[lemon-kernel] KernelMain v" + KernelConfig.VERSION + " booting");

        // 1) 内置工具
        ToolProvider builtin = new BuiltinProvider();
        for (Tool t : builtin.tools()) Registry.register(t);
        System.out.println("[lemon-kernel] builtin provider -> " + Registry.size() + " tools");
        // 1.5) 异步任务工具（破解客户端 15 秒同步等待上限）
        ToolProvider task = new TaskProvider();
        int taskN = 0;
        for (Tool t : task.tools()) { if (Registry.register(t)) taskN++; }
        System.out.println("[lemon-kernel] task provider -> " + taskN + " tools");

        // 2) 插件热加载
        List<String> report = PluginLoader.loadAll();
        for (String r : report) System.out.println("[lemon-kernel] plugin: " + r);

        System.out.println("[lemon-kernel] total tools = " + Registry.size());

        // 3) 传输层
        for (int p : KernelConfig.PORTS) HttpTransport.serve(p);

        // 4) 主线程挂起
        Thread.currentThread().setName("lemon-kernel-main");
        Object lock = new Object();
        while (true) {
            synchronized (lock) {
                try { lock.wait(); }
                catch (InterruptedException e) { Thread.currentThread().interrupt(); }
            }
        }
    }
}
