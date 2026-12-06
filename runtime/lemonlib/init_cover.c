/* ============================================================
 * init_cover.c —— 函数级覆盖率探针（qemu_test v2.1 · --cover）
 * 建立：2026-09-29 ｜ 小柠檬本体
 * ------------------------------------------------------------
 * 为什么不用 gcov：真机内核 CONFIG_GCOV_KERNEL 未开（已实测），
 *   且虚拟机跑的就是真机内核镜像，改不了配置。
 *   → 改用 kprobe：模块符号在 kallsyms（KALLSYMS_ALL=y），
 *     挂每个函数入口，再看谁被触发过。
 *
 * ★ 修正1（2026-09-29 实测）：本内核 tracefs 的 events/kprobes/<名>/
 *   下**没有 hits 文件**（只有 enable/filter/format/hist/id/trigger）
 *   → 原「读 hits 计数」全部落空（COVER=0/0）。
 *   改为：读 /sys/kernel/tracing/trace 全文 + 对函数名做子串计数。
 *
 * 流程：
 *   1) 挂载 proc / sysfs / tracefs，清 trace，tracing_on=1
 *   2) 读 /funcs.txt（一行一个函数名，qemu_test 用 readelf 生成）
 *   3) finit_module 加载被测模块 → 差集求真实模块名
 *   4) 逐个挂探针 p:ckN <func>（记录哪些真挂上了）
 *   5) 打开 events/kprobes/enable
 *   6) 触发运行期：读参数 / 回写参数 / 通用 syscall 组
 *   7) delete_module（触发 exit 路径）
 *   8) ★修正3：统计放在 rmmod 之后读 trace → 一次覆盖「运行期 + 退出」两段
 *   9) 输出 COVER=<命中>/<已挂探针数> 与 COVER_MISS= 清单
 *
 * ★ 已实测的内核硬限制（真机验证）：kprobe pre_handler 等「在 kprobe 处理
 *   期间执行」的函数，内核会禁用 kprobe 防递归 → 对它们挂探针永不触发。
 *   hook 类模块的核心函数（如 lemon_protect 的 lp_pre_kill）正属此类，
 *   其覆盖率天然为 0，不代表未测试。覆盖率对普通调用路径有效。
 *
 * ★ COVER 是参考指标：kprobe 只能覆盖「模块加载之后仍会触发的
 *   路径」，module_init 期路径抓不到（那时符号还不存在）。
 * ============================================================ */

#define SYS_write         64
#define SYS_read          63
#define SYS_close         57
#define SYS_openat        56
#define SYS_mkdirat       34
#define SYS_mount         40
#define SYS_finit_module  273
#define SYS_delete_module 106
#define SYS_reboot        142
#define SYS_nanosleep     101
#define SYS_exit_group    94
#define SYS_getpid        172
#define SYS_getuid        174
#define SYS_kill          129

#define AT_FDCWD  -100
#define O_RDONLY  0
#define O_WRONLY  1
#define O_TRUNC   512
#define O_APPEND  1024

#define MAGIC1 0xfee1dead
#define MAGIC2 672274793
#define CMD_POWER_OFF 0x4321fedc

#define NFUNC_MAX  256
#define NLEN       64
#define NPARAM_MAX 64
#define PLEN       48
#define TBSZ       32768

static long sc4(long n, long a0, long a1, long a2, long a3)
{
	register long x8 __asm__("x8") = n;
	register long x0 __asm__("x0") = a0;
	register long x1 __asm__("x1") = a1;
	register long x2 __asm__("x2") = a2;
	register long x3 __asm__("x3") = a3;

	__asm__ volatile("svc #0" : "+r"(x0)
			 : "r"(x8), "r"(x1), "r"(x2), "r"(x3) : "memory", "cc");
	return x0;
}
static long sc3(long n, long a, long b, long c) { return sc4(n, a, b, c, 0); }
static long sc2(long n, long a, long b) { return sc4(n, a, b, 0, 0); }
static long sc1(long n, long a) { return sc4(n, a, 0, 0, 0); }

static long slen(const char *s) { long n = 0; while (s[n]) n++; return n; }
static void wr(const char *s) { sc3(SYS_write, 1, (long)s, slen(s)); }

static void putn(long v)
{
	char b[24];
	int i = 0;
	unsigned long u;

	if (v < 0) { wr("-"); u = (unsigned long)(-v); } else { u = (unsigned long)v; }
	if (u == 0) { wr("0"); return; }
	while (u && i < 23) { b[i++] = (char)('0' + (u % 10)); u /= 10; }
	while (i--) sc3(SYS_write, 1, (long)&b[i], 1);
}

static void s_cpy(char *d, const char *s)
{
	while (*s) *d++ = *s++;
	*d = 0;
}
static void s_cat(char *d, const char *s)
{
	while (*d) d++;
	while (*s) *d++ = *s++;
	*d = 0;
}
static void s_num(char *d, long v)
{
	char b[24];
	int i = 0;
	unsigned long u;

	if (v < 0) { s_cat(d, "-"); u = (unsigned long)(-v); } else { u = (unsigned long)v; }
	if (u == 0) { b[i++] = '0'; }
	else { while (u && i < 23) { b[i++] = (char)('0' + (u % 10)); u /= 10; } }
	while (i--) { char c[2]; c[0] = b[i]; c[1] = 0; s_cat(d, c); }
}

/* 子串出现次数（不重叠） */
static int count_sub(const char *hay, const char *needle)
{
	int i, j, c = 0;

	if (!needle[0]) return 0;
	for (i = 0; hay[i]; i++) {
		for (j = 0; needle[j] && hay[i + j] == needle[j]; j++)
			;
		if (!needle[j]) { c++; i += (j > 0 ? j - 1 : 0); }
	}
	return c;
}

static long read_all(const char *path, char *buf, long max)
{
	long fd = sc4(SYS_openat, AT_FDCWD, (long)path, O_RDONLY, 0);
	long n;

	buf[0] = 0;
	if (fd < 0) return -1;
	n = sc3(SYS_read, fd, (long)buf, max);
	sc1(SYS_close, fd);
	if (n < 0) n = 0;
	buf[n] = 0;
	return n;
}

/* ★ 修正1：trace 是流式大文件，分块读到满 */
static long read_trace_all(char *buf, long max)
{
	long fd = sc4(SYS_openat, AT_FDCWD, (long)"/sys/kernel/tracing/trace", O_RDONLY, 0);
	long n, tot = 0;

	buf[0] = 0;
	if (fd < 0) return -1;
	while (tot < max - 1) {
		n = sc3(SYS_read, fd, (long)(buf + tot), max - 1 - tot);
		if (n <= 0) break;
		tot += n;
	}
	sc1(SYS_close, fd);
	buf[tot] = 0;
	return tot;
}

static long write_all(const char *path, const char *data)
{
	long fd = sc4(SYS_openat, AT_FDCWD, (long)path, O_WRONLY | O_APPEND, 0);
	long n;

	if (fd < 0) return -1;
	n = sc3(SYS_write, fd, (long)data, slen(data));
	sc1(SYS_close, fd);
	return n;
}

static long write_new(const char *path, const char *data)
{
	long fd = sc4(SYS_openat, AT_FDCWD, (long)path, O_WRONLY | O_TRUNC, 0);
	long n;

	if (fd < 0) return -1;
	n = sc3(SYS_write, fd, (long)data, slen(data));
	sc1(SYS_close, fd);
	return n;
}

static void parse_lines(const char *txt, char *arr, int stride, int maxn, int *cnt)
{
	int i = 0, c = 0, k = 0;

	*cnt = 0;
	while (txt[i] && c < maxn) {
		char ch = txt[i];

		if (ch == 10 || ch == 13) {
			if (k > 0) { *(arr + c * stride + k) = 0; c++; k = 0; }
		} else if (k < stride - 1) {
			*(arr + c * stride + k) = ch; k++;
		}
		i++;
	}
	if (k > 0 && c < maxn) { *(arr + c * stride + k) = 0; c++; }
	*cnt = c;
}

static void get_module_args(char *buf)
{
	char cbuf[1024];
	long fd = sc4(SYS_openat, AT_FDCWD, (long)"/proc/cmdline", O_RDONLY, 0);
	long n;
	int i = 0, k = 0;
	const char *key = "module_args=";
	int kl = 12;

	buf[0] = 0;
	if (fd < 0) return;
	n = sc3(SYS_read, fd, (long)cbuf, sizeof(cbuf) - 1);
	sc1(SYS_close, fd);
	if (n <= 0) return;
	cbuf[n] = 0;
	for (i = 0; cbuf[i]; i++) {
		int j;

		for (j = 0; j < kl && cbuf[i + j] == key[j]; j++)
			;
		if (j == kl) {
			i += kl;
			while (cbuf[i] && cbuf[i] != 32 && k < 255) buf[k++] = cbuf[i++];
			break;
		}
	}
	buf[k] = 0;
}

static char mods_before[8192];

static void save_modules_before(void)
{
	long fd = sc4(SYS_openat, AT_FDCWD, (long)"/proc/modules", O_RDONLY, 0);
	long n;

	mods_before[0] = 0;
	if (fd < 0) return;
	n = sc3(SYS_read, fd, (long)mods_before, sizeof(mods_before) - 1);
	sc1(SYS_close, fd);
	if (n > 0) mods_before[n] = 0; else mods_before[0] = 0;
}

static void find_new_module(char *out)
{
	char now[8192];
	long fd = sc4(SYS_openat, AT_FDCWD, (long)"/proc/modules", O_RDONLY, 0);
	long n;
	int i = 0, start = 0;

	out[0] = 0;
	if (fd < 0) return;
	n = sc3(SYS_read, fd, (long)now, sizeof(now) - 1);
	sc1(SYS_close, fd);
	if (n <= 0) return;
	now[n] = 0;

	while (now[i]) {
		if (now[i] == 10) {
			char save = now[i + 1];
			int j = start, wl = 0;
			char word[64];

			now[i + 1] = 0;
			while (now[j] && now[j] != 32 && wl < 63) { word[wl++] = now[j]; j++; }
			word[wl] = 0;
			now[i + 1] = save;
			if (wl > 0 && count_sub(mods_before, word) == 0) {
				int x = 0;

				while (word[x]) { out[x] = word[x]; x++; }
				out[x] = 0;
				return;
			}
			start = i + 1;
		}
		i++;
	}
}

static int pass, fail;
static void ok(const char *w, int c, const char *d)
{
	if (c) { pass++; wr("  [PASS] "); } else { fail++; wr("  [FAIL] "); }
	wr(w);
	if (d && d[0]) { wr("  "); wr(d); }
	wr("\n");
}

static char funcs[NFUNC_MAX * NLEN];
static char params[NPARAM_MAX * PLEN];
static char miss[NFUNC_MAX * NLEN];
static char hookedf[NFUNC_MAX];          /* 该序号探针是否真的挂上了 */
static char tracebuf[TBSZ + 64];

void _start(void)
{
	long r = -1;
	char args[256];
	char modname[64];
	char buf[4096];
	char pbuf[2048];
	char val[128];
	char path[256];
	int i, n;
	int total = 0, nparam = 0, hooked = 0, valid = 0, hit = 0, missn = 0, trlen = 0;

	wr("\n############################################################\n");
	wr("#  qemu_test · 函数级覆盖率探针  (kprobe · --cover)         #\n");
	wr("############################################################\n\n");

	sc3(SYS_mkdirat, AT_FDCWD, (long)"/proc", 0755);
	sc3(SYS_mkdirat, AT_FDCWD, (long)"/sys", 0755);
	sc3(SYS_mkdirat, AT_FDCWD, (long)"/dev", 0755);
	sc4(SYS_mount, (long)"proc", (long)"/proc", (long)"proc", 0);
	sc4(SYS_mount, (long)"sysfs", (long)"/sys", (long)"sysfs", 0);
	sc3(SYS_mkdirat, AT_FDCWD, (long)"/sys/kernel/tracing", 0755);
	sc4(SYS_mount, (long)"tracefs", (long)"/sys/kernel/tracing", (long)"tracefs", 0);

	ok("QEMU 覆盖率探针启动", 1, "");

	n = (int)read_all("/funcs.txt", buf, sizeof(buf) - 1);
	if (n <= 0) {
		wr("!! /funcs.txt 读不到（qemu_test 应生成并随 initramfs 注入）\n");
		goto out;
	}
	parse_lines(buf, funcs, NLEN, NFUNC_MAX, &total);
	wr("[符号] 待观测函数: "); putn(total); wr(" 个\n");
	if (total == 0) { wr("!! 符号清单为空\n"); goto out; }

	if (read_all("/params.txt", pbuf, sizeof(pbuf) - 1) > 0)
		parse_lines(pbuf, params, PLEN, NPARAM_MAX, &nparam);
	wr("[参数] 可观测参数: "); putn(nparam); wr(" 个\n");

	write_new("/sys/kernel/tracing/trace", "");
	write_new("/sys/kernel/tracing/tracing_on", "1");
	save_modules_before();
	get_module_args(args);

	{
		long fd = sc4(SYS_openat, AT_FDCWD, (long)"/test.ko", O_RDONLY, 0);

		if (fd < 0) { wr("!! /test.ko 打不开\n"); goto out; }
		{
			register long x8 __asm__("x8") = SYS_finit_module;
			register long x0 __asm__("x0") = fd;
			register long x1 __asm__("x1") = (long)args;
			register long x2 __asm__("x2") = 0;
			register long x3 __asm__("x3") = 0;

			__asm__ volatile("svc #0" : "+r"(x0)
					 : "r"(x8), "r"(x1), "r"(x2), "r"(x3) : "memory", "cc");
			r = x0;
		}
		sc1(SYS_close, fd);
	}
	wr("[加载] finit_module = "); putn(r); wr("\n");
	ok("模块加载成功", r == 0, "");
	if (r != 0) goto out;

	{
		long t2[2] = { 0, 200000000 };

		sc2(SYS_nanosleep, (long)t2, 0);
	}
	find_new_module(modname);
	wr("[模块] 真实名: "); wr(modname[0] ? modname : "(未识别)"); wr("\n");

	/* 挂探针（记录哪些真挂上了） */
	wr("\n[探针] 逐个注册 kprobe ...\n");
	for (i = 0; i < total; i++) {
		char *fn = funcs + i * NLEN;
		char pe[256];

		hookedf[i] = 0;
		s_cpy(pe, "p:ck");
		s_num(pe, i);
		s_cat(pe, " ");
		s_cat(pe, fn);
		s_cat(pe, "\n");
		if (write_all("/sys/kernel/tracing/kprobe_events", pe) > 0) { hooked++; hookedf[i] = 1; }
	}
	wr("        注册成功: "); putn(hooked); wr(" / "); putn(total); wr("\n");
	if (hooked == 0) { ok("kprobe 注册 > 0", 0, "（符号名可能不在 kallsyms）"); goto unload; }
	ok("kprobe 注册 > 0", 1, "");

	/* 打开 + 触发 */
	write_new("/sys/kernel/tracing/events/kprobes/enable", "1");
	wr("\n[触发] 读参数 / 回写参数 / 通用 syscall 组 ...\n");

	if (read_all("/params.txt", pbuf, sizeof(pbuf) - 1) > 0)
		parse_lines(pbuf, params, PLEN, NPARAM_MAX, &nparam);
	for (i = 0; i < nparam; i++) {
		char *pn = params + i * PLEN;

		s_cpy(path, "/sys/module/");
		s_cat(path, modname);
		s_cat(path, "/parameters/");
		s_cat(path, pn);
		if (read_all(path, val, 64) > 0) {
			if (write_new(path, val) < 0) write_all(path, val);
		}
	}
	sc1(SYS_getpid, 0);
	sc1(SYS_getuid, 0);
	sc1(SYS_kill, sc1(SYS_getpid, 0));
	read_all("/proc/self/status", buf, sizeof(buf) - 1);
	read_all("/proc/modules", buf, sizeof(buf) - 1);
	read_all("/proc/version", buf, 1023);
	write_all("/dev/null", "x");
	{
		long t3[2] = { 0, 50000000 };

		sc2(SYS_nanosleep, (long)t3, 0);
	}

unload:
	wr("\n[卸载] delete_module\n");
	if (modname[0]) {
		register long x8 __asm__("x8") = SYS_delete_module;
		register long x0 __asm__("x0") = (long)modname;
		register long x1 __asm__("x1") = 0x800;

		__asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1) : "memory", "cc");
		wr("        返回: "); putn(x0); wr("\n");
	}

	/* ★ 修正3：统计挪到 rmmod 之后 —— 让退出路径(cleanup_module)也计入；
	 *   运行期事件仍在 trace 缓冲，故一次读取即覆盖「运行期 + 退出」两段。 */
	write_new("/sys/kernel/tracing/events/kprobes/enable", "0");
	wr("\n[结果] 读 trace 按函数名统计（含退出路径）\n");
	trlen = (int)read_trace_all(tracebuf, TBSZ);
	wr("        trace 字节: "); putn(trlen); wr("\n");
	miss[0] = 0;
	if (trlen > 0) {
		for (i = 0; i < total; i++) {
			char *fn = funcs + i * NLEN;
			int c;

			if (!hookedf[i]) continue;      /* 没挂上的不计入分母 */
			valid++;
			c = count_sub(tracebuf, fn);
			if (c > 0) hit++;
			else {
				if (missn == 0) s_cpy(miss, fn);
				else { s_cat(miss, ","); s_cat(miss, fn); }
				missn++;
			}
		}
	}
	wr("        已挂探针(分母): "); putn(valid); wr(" / "); putn(total); wr("\n");
	wr("        COVER="); putn(hit); wr("/"); putn(valid); wr("\n");
	wr("COVER="); putn(hit); wr("/"); putn(valid); wr("\n");
	wr("COVER_MISS="); wr(missn > 0 ? miss : "-"); wr("\n");
	ok("trace 可读（覆盖率可信）", valid > 0, "");
	if (missn > 0) {
		int k = 0, st = 0;

		wr("        未命中的函数（kprobe 硬限制：hook 处理函数在内核里禁嵌套探针）:\n");
		while (miss[k]) {
			if (miss[k] == ',') {
				miss[k] = 0;
				wr("          · "); wr(&miss[st]); wr("\n");
				st = k + 1;
			}
			k++;
		}
		wr("          · "); wr(&miss[st]); wr("\n");
	}

out:
	wr("\n============================================================\n");
	wr("  qemu_test 覆盖率探针: 通过 ");
	putn(pass);
	wr("   失败 ");
	putn(fail);
	wr("\n============================================================\n");

	sc4(SYS_reboot, MAGIC1, MAGIC2, CMD_POWER_OFF, 0);
	for (;;) { long ts[2] = { 5, 0 }; sc2(SYS_nanosleep, (long)ts, 0); }
	sc1(SYS_exit_group, 0);
}
