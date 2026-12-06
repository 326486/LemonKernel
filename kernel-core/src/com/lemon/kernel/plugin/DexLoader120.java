package com.lemon.kernel.plugin;

import com.lemon.kernel.registry.Registry;
import com.lemon.kernel.registry.Tool;
import dalvik.system.DexClassLoader;
import java.io.File;
import java.util.Iterator;
import java.util.ServiceLoader;

/** 261125 云端诊断用：从 PluginLoader 1.2.0 原样拆出的 dex 加载段，独立类隔离，非安卓 JVM 不链接此类即不崩 */
final class DexLoader120 {
    static String loadJar(File jar) throws Exception {
        File optDir = new File(jar.getParentFile(), ".dexopt");
        if (!optDir.exists()) optDir.mkdirs();
        DexClassLoader cl = new DexClassLoader(
                jar.getAbsolutePath(),
                optDir.getAbsolutePath(),
                null,
                PluginLoader.class.getClassLoader());
        ServiceLoader<ToolProvider> sl = ServiceLoader.load(ToolProvider.class, cl);
        int count = 0;
        Iterator<ToolProvider> it = sl.iterator();
        while (it.hasNext()) {
            ToolProvider p = it.next();
            for (Tool t : p.tools()) {
                if (Registry.register(t)) count++;
            }
        }
        return "jar " + jar.getName() + " -> " + count + " tools";
    }
}
