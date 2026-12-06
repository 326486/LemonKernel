package com.lemon.kernel.session;

import java.util.Iterator;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;

/**
 * M9-B 会话层：MCP 连接会话管理。
 * M9.1 修复：sessions 只增不减导致内存泄漏 —— 加 TTL 过期 + 上限淘汰。
 *  - 空闲超过 TTL_MS 的会话自动回收
 *  - 会话数超过 MAX_SESSIONS 时淘汰最旧
 *  - 每次 create() 时机会式清理，无需后台线程
 */
public final class SessionManager {

    private static final long TTL_MS = 30 * 60 * 1000L; // 空闲 30 分钟过期
    private static final int MAX_SESSIONS = 512;          // 硬上限

    private static final AtomicLong SEQ = new AtomicLong(1);
    /** id -> lastActiveMs */
    private static final Map<String, Long> SESSIONS = new ConcurrentHashMap<>();

    /** 新建会话，返回唯一 id；同时清理过期与超限 */
    public static String create() {
        long now = System.currentTimeMillis();
        prune(now);
        String id = "lemon-" + Long.toHexString(now) + "-" + SEQ.getAndIncrement();
        SESSIONS.put(id, now);
        return id;
    }

    /** 刷新某会话活跃时间（若存在） */
    public static void touch(String id) {
        if (id != null && SESSIONS.containsKey(id)) {
            SESSIONS.put(id, System.currentTimeMillis());
        }
    }

    public static boolean exists(String id) {
        return id != null && SESSIONS.containsKey(id);
    }

    public static int size() { return SESSIONS.size(); }

    public static void remove(String id) {
        if (id != null) SESSIONS.remove(id);
    }

    /** 清理过期；若仍超上限，淘汰最旧若干个 */
    private static void prune(long now) {
        // 1) TTL 过期
        Iterator<Map.Entry<String, Long>> it = SESSIONS.entrySet().iterator();
        while (it.hasNext()) {
            Map.Entry<String, Long> e = it.next();
            Long ts = e.getValue();
            if (ts == null || now - ts > TTL_MS) it.remove();
        }
        // 2) 超上限淘汰最旧
        if (SESSIONS.size() >= MAX_SESSIONS) {
            int need = SESSIONS.size() - MAX_SESSIONS + 1;
            for (int i = 0; i < need; i++) {
                String oldest = null; long oldestTs = Long.MAX_VALUE;
                for (Map.Entry<String, Long> e : SESSIONS.entrySet()) {
                    long ts = e.getValue() == null ? 0 : e.getValue();
                    if (ts < oldestTs) { oldestTs = ts; oldest = e.getKey(); }
                }
                if (oldest != null) SESSIONS.remove(oldest); else break;
            }
        }
    }

    private SessionManager() {}
}
