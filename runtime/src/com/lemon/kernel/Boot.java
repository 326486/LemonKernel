package com.lemon.kernel;

/** 启动时刻记录，供 uptime 使用（须在 main 开头 touch 以确保类早期初始化） */
public final class Boot {
    public static final long BOOT_MS = System.currentTimeMillis();
    public static void touch() { /* 触发类初始化 */ }
    private Boot() {}
}
