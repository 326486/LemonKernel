package com.lemon.kernel.registry;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 工具注册中心：全局唯一工具表。
 * M6：支持 unregister / unregisterByCategory，为热重载提供基础。
 */
public final class Registry {

    private static final Map<String, Tool> MAP = new LinkedHashMap<>();
    private static final List<Tool> ALL = new ArrayList<>();

    public static synchronized boolean register(Tool t) {
        if (t == null || t.name == null || t.name.isEmpty()) return false;
        if (MAP.containsKey(t.name)) return false;
        MAP.put(t.name, t);
        ALL.add(t);
        return true;
    }

    public static synchronized boolean unregister(String name) {
        Tool t = MAP.remove(name);
        if (t == null) return false;
        ALL.remove(t);
        return true;
    }

    public static synchronized int unregisterByCategory(String cat) {
        List<Tool> rm = new ArrayList<>();
        for (Tool t : ALL) if (t.category.equals(cat)) rm.add(t);
        for (Tool t : rm) { MAP.remove(t.name); ALL.remove(t); }
        return rm.size();
    }

    public static synchronized Tool get(String name) { return MAP.get(name); }

    public static synchronized List<Tool> all() {
        return Collections.unmodifiableList(new ArrayList<>(ALL));
    }

    public static synchronized Map<String, Integer> categories() {
        Map<String, Integer> m = new LinkedHashMap<>();
        for (Tool t : ALL) {
            Integer n = m.get(t.category);
            m.put(t.category, n == null ? 1 : n + 1);
        }
        return m;
    }

    public static synchronized int size() { return ALL.size(); }

    private Registry() {}
}
