package com.lemon.kernel.executor;

import com.lemon.kernel.KernelConfig;
import com.lemon.kernel.obs.Audit;
import com.lemon.kernel.obs.Metrics;
import com.lemon.kernel.registry.Tool;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.Future;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.Semaphore;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.JSONObject;

/**
 * 执行层：有界线程池 + 全局并发闸门 + 单工具超时 + 调用统计 + 审计/指标。
 *  M9-C：由无界 cachedThreadPool 升级为有界队列线程池，防线程膨胀。
 */
public final class Executor {

    private static final ThreadPoolExecutor POOL = new ThreadPoolExecutor(
            KernelConfig.POOL_CORE,
            KernelConfig.POOL_MAX,
            60L, TimeUnit.SECONDS,
            new ArrayBlockingQueue<>(KernelConfig.POOL_QUEUE),
            new java.util.concurrent.ThreadFactory() {
                private final AtomicInteger n = new AtomicInteger(1);
                @Override public Thread newThread(Runnable r) {
                    Thread t = new Thread(r, "lemon-tool-" + n.getAndIncrement());
                    t.setDaemon(true);
                    return t;
                }
            });

    /** 全局并发闸门：超过上限直接快速失败，不堆线程 */
    private static final Semaphore GATE =
            new Semaphore(KernelConfig.GLOBAL_CONCURRENCY, true);

    public static String run(final Tool tool, final JSONObject args) throws Exception {
        long start = System.currentTimeMillis();
        tool.calls++;
        Metrics.REQUESTS.incrementAndGet();

        if (!GATE.tryAcquire()) {
            tool.failures++;
            Metrics.FAILURES.incrementAndGet();
            Metrics.BUSY.incrementAndGet();
            Audit.log("call", tool.name, 0, false, "busy: gate full");
            throw new Exception("server busy: concurrency gate full");
        }

        try {
            Future<String> f = POOL.submit(() -> tool.handler.handle(args));
            try {
                String out = f.get(tool.timeoutMs, TimeUnit.MILLISECONDS);
                long ms = System.currentTimeMillis() - start;
                tool.lastMs = ms;
                Metrics.TOTAL_MS.addAndGet(ms);
                Audit.log("call", tool.name, ms, true, null);
                return out;
            } catch (TimeoutException te) {
                f.cancel(true);
                tool.failures++;
                Metrics.FAILURES.incrementAndGet();
                Audit.log("call", tool.name, tool.timeoutMs, false, "timeout");
                throw new TimeoutException("tool '" + tool.name + "' timeout after " + tool.timeoutMs + "ms");
            } catch (Exception e) {
                tool.failures++;
                Metrics.FAILURES.incrementAndGet();
                Throwable c = e.getCause() != null ? e.getCause() : e;
                Audit.log("call", tool.name, System.currentTimeMillis() - start, false, String.valueOf(c.getMessage()));
                throw new Exception("tool '" + tool.name + "' failed: " + c.getMessage(), c);
            }
        } catch (RejectedExecutionException re) {
            tool.failures++;
            Metrics.FAILURES.incrementAndGet();
            Metrics.BUSY.incrementAndGet();
            Audit.log("call", tool.name, 0, false, "rejected: queue full");
            throw new Exception("server busy: executor queue full");
        } finally {
            GATE.release();
        }
    }

    public static int activeCount() { return POOL.getActiveCount(); }
    public static int queueSize() { return POOL.getQueue().size(); }
    public static int gateAvailable() { return GATE.availablePermits(); }

    public static void shutdown() { POOL.shutdownNow(); }

    private Executor() {}
}
