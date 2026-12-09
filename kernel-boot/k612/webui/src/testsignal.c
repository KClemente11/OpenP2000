/* openp2000-testsignal: the web page's test signal (pink noise or a sweep),
 * played through the root's PipeWire with pacat.
 *
 *   openp2000-testsignal --json pink|sweep [--level-dbfs N] [--seconds N]
 *   openp2000-testsignal --json stop
 *   openp2000-testsignal --pcm pink|sweep [...]   write the samples to stdout (tests)
 *
 * Static; it lives in the root (/usr/lib/openp2000) and the web server runs it
 * from outside by that path. The part of the path before /usr/lib is the root
 * it chroots into for pacat and pactl. "pink"/"sweep" return at once; a
 * detached process generates exactly the requested samples (48 kHz, S16_LE,
 * stereo, both channels equal) into pacat.
 *
 * Limits, whatever the caller asks: RMS level at most -20 dBFS (0 dBFS = a
 * full-scale square wave), no sample above -6 dBFS, at most 30 s. Three clocks
 * end it without the server: the player's alarm(), the generator's wall-clock
 * deadline and its alarm(); the player also dies with the generator. Refused
 * while something records from the sound server (a call or Siri), stopped when
 * the call echo canceller appears. No volume is read or changed, nothing is
 * sent to the MCU.
 *
 * Exit: 0 done, 1 failed, 2 refused input, 6 busy (microphone in use).
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sched.h>
#include <sys/prctl.h>
#endif

#define RATE 48000
#define MAX_LEVEL_DBFS (-20.0)
#define MIN_LEVEL_DBFS (-50.0)
#define MAX_SECONDS 30
#define PEAK 0.501		/* -6 dBFS */
#define FADE 4800		/* frames: 0.1 s at RATE */
#define CHUNK 1024		/* frames */
#define NAME "openp2000-testsignal"
#define SUFFIX "/usr/lib/openp2000/" NAME

static char root[256];		/* the OpenP2000 root; "" when we run inside it */
static char pidfile[256];

/* ---- signal ---- */
struct gen {
	int sweep;
	long n, total;
	double gain, phase;
	uint32_t rnd;
	double b[7], x1, y1;
};

/* pink noise: xorshift white through Paul Kellet's filter, then a 10 Hz DC block */
static double pink(struct gen *g)
{
	g->rnd ^= g->rnd << 13;
	g->rnd ^= g->rnd >> 17;
	g->rnd ^= g->rnd << 5;
	double w = g->rnd / 2147483648.0 - 1.0, *b = g->b;
	b[0] = 0.99886 * b[0] + w * 0.0555179;
	b[1] = 0.99332 * b[1] + w * 0.0750759;
	b[2] = 0.96900 * b[2] + w * 0.1538520;
	b[3] = 0.86650 * b[3] + w * 0.3104856;
	b[4] = 0.55000 * b[4] + w * 0.5329522;
	b[5] = -0.7616 * b[5] - w * 0.0168980;
	double p = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + w * 0.5362;
	b[6] = w * 0.115926;
	double y = p - g->x1 + (1.0 - 2 * M_PI * 10 / RATE) * g->y1;
	g->x1 = p;
	g->y1 = y;
	return y;
}

static void gen_reset(struct gen *g)
{
	g->rnd = 0x2000u;
	memset(g->b, 0, sizeof g->b);
	g->x1 = g->y1 = g->phase = 0;
	g->n = 0;
	if (!g->sweep) for (int i = 0; i < RATE / 10; i++) pink(g);	/* settle */
}

static void gen_init(struct gen *g, int sweep, double level_dbfs, int seconds)
{
	double rms = pow(10, level_dbfs / 20);
	g->sweep = sweep;
	g->total = (long)seconds * RATE;
	if (sweep) {
		g->gain = rms * sqrt(2.0);	/* the amplitude of a sine with that RMS */
	} else {
		double sum = 0;
		gen_reset(g);
		for (int i = 0; i < 1 << 17; i++) {
			double v = pink(g);
			sum += v * v;
		}
		g->gain = rms / sqrt(sum / (1 << 17));
	}
	gen_reset(g);
}

/* the next frames (interleaved stereo); 0 at the end */
static int gen_fill(struct gen *g, int16_t *out, int frames)
{
	int i;
	for (i = 0; i < frames && g->n < g->total; i++, g->n++) {
		double v;
		if (g->sweep) {		/* logarithmic, 20 Hz to 20 kHz */
			v = sin(g->phase) * g->gain;
			g->phase = fmod(g->phase + 2 * M_PI * 20 * pow(1000, (double)g->n / g->total) / RATE, 2 * M_PI);
		} else {
			v = pink(g) * g->gain;
		}
		long left = g->total - 1 - g->n;
		if (g->n < FADE) v *= (double)g->n / FADE;
		if (left < FADE) v *= (double)left / FADE;
		if (v > PEAK) v = PEAK;
		if (v < -PEAK) v = -PEAK;
		int16_t s = (int16_t)lrint(v * 32767);
		out[2 * i] = out[2 * i + 1] = s;	/* S16_LE: both targets are little-endian */
	}
	return i;
}

/* ---- processes ---- */
static double now_s(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static void nap_ms(int ms)
{
	struct timespec t = { ms / 1000, (ms % 1000) * 1000000L };
	nanosleep(&t, NULL);
}

static int fail(int code, const char *what, const char *message)
{
	printf("{\"ok\":false,\"error\":{\"code\":\"%s\",\"message\":\"%s\"}}\n", what, message);
	return code;
}

/* the web server runs itself at nice 19, SCHED_IDLE and a small data limit,
 * all inherited: a player needs none of them */
static void normal_process(void)
{
#ifdef __linux__
	struct sched_param sp = { 0 };
	if (sched_setscheduler(0, SCHED_OTHER, &sp)) {}
#endif
	if (setpriority(PRIO_PROCESS, 0, 0)) {}
	struct rlimit rl;
	if (!getrlimit(RLIMIT_DATA, &rl)) {
		rl.rlim_cur = rl.rlim_max;
		setrlimit(RLIMIT_DATA, &rl);
	}
}

/* in a child: run a program of the root, with the sound server's environment */
static void exec_in_root(char *const argv[])
{
	static char *env[] = { "PATH=/usr/bin:/bin", "HOME=/root", "XDG_RUNTIME_DIR=/run/user/0",
			       "PULSE_SERVER=unix:/run/user/0/pulse/native", NULL };
	char path[320];
	snprintf(path, sizeof path, "%s", argv[0]);
	if (root[0] && (chroot(root) || chdir("/"))) {
		/* (test hook: the host tests are not root and use a fake player) */
		const char *t = getenv("OPENP2000_ALLOW_NONROOT");
		if (!t || strcmp(t, "1")) _exit(126);
		snprintf(path, sizeof path, "%s%s", root, argv[0]);
	}
	execve(path, argv, env);
	_exit(127);
}

static int in_root_exists(const char *path)
{
	char p[320];
	snprintf(p, sizeof p, "%s%s", root, path);
	return !access(p, F_OK);
}

/* is PID a process whose command line holds WHAT? (a zombie's is empty) */
static int proc_has(long pid, const char *what)
{
	char p[64], buf[512];
	if (pid <= 1) return 0;
	snprintf(p, sizeof p, "/proc/%ld/cmdline", pid);
	int fd = open(p, O_RDONLY);
	if (fd < 0) return access("/proc/self/cmdline", F_OK) ? !kill(pid, 0) : 0;	/* no /proc: host test */
	ssize_t n = read(fd, buf, sizeof buf - 1);
	close(fd);
	if (n <= 0) return 0;
	for (ssize_t i = 0; i < n; i++) if (!buf[i]) buf[i] = ' ';
	buf[n] = 0;
	return strstr(buf, what) != NULL;
}

static long read_pid(const char *path)
{
	char buf[24] = "";
	int fd = open(path, O_RDONLY);
	if (fd < 0) return 0;
	ssize_t n = read(fd, buf, sizeof buf - 1);
	close(fd);
	return n > 0 ? atol(buf) : 0;
}

/* a phone call: the echo canceller (openp2000-call-aec) exists only during one */
static int call_active(void)
{
	char p[320];
	snprintf(p, sizeof p, "%s/run/user/0/openp2000-call-aec.pid", root);
	long pid = read_pid(p);
	return pid && proc_has(pid, "openp2000-call-aec");
}

/* anything recording from the sound server (call, Siri): 1 yes, 0 no, -1 no answer */
static int mic_in_use(void)
{
	char *argv[] = { "/usr/bin/pactl", "list", "short", "source-outputs", NULL };
	int p[2], st = 0, used = 0;
	if (pipe(p)) return -1;
	pid_t pid = fork();
	if (pid < 0) { close(p[0]); close(p[1]); return -1; }
	if (!pid) {
		dup2(p[1], 1);
		close(p[0]);
		close(p[1]);
		alarm(2);
		exec_in_root(argv);
	}
	close(p[1]);
	char buf[256];
	ssize_t n;
	while ((n = read(p[0], buf, sizeof buf)) > 0 || (n < 0 && errno == EINTR))
		if (n > 0) used = 1;
	close(p[0]);
	while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
	if (!WIFEXITED(st) || WEXITSTATUS(st)) return -1;
	return used;
}

static void stop_running(void)
{
	long pid = read_pid(pidfile);
	if (pid && proc_has(pid, NAME)) {
		kill(pid, SIGTERM);
		for (int i = 0; i < 100 && proc_has(pid, NAME); i++) nap_ms(20);
		if (proc_has(pid, NAME)) kill(-pid, SIGKILL);	/* its session: the player too */
	}
	unlink(pidfile);
}

static volatile sig_atomic_t stopping;
static void on_stop(int sig) { stopping = sig; }

/* reap the player within ms; 1 if it is gone */
static int reap(pid_t pid, int ms, int *st)
{
	for (;; ms -= 20) {
		if (waitpid(pid, st, WNOHANG) == pid) return 1;
		if (ms <= 0) return 0;
		nap_ms(20);
	}
}

/* the detached process: feeds the player, reports "started or not" on ready_fd */
static void play(struct gen *g, int seconds, int ready_fd)
{
	char *argv[] = { "/usr/bin/pacat", "--playback", "--raw", "--format=s16le", "--rate=48000", "--channels=2",
			 "--latency-msec=200", "--client-name=openp2000-testsignal", "--stream-name=test-signal", NULL };
	setsid();
	int nul = open("/dev/null", O_RDWR);
	if (nul >= 0) { dup2(nul, 0); dup2(nul, 1); dup2(nul, 2); if (nul > 2) close(nul); }

	struct sigaction sa;
	memset(&sa, 0, sizeof sa);
	sa.sa_handler = on_stop;
	sigaction(SIGTERM, &sa, NULL);
	sigaction(SIGINT, &sa, NULL);
	signal(SIGPIPE, SIG_IGN);
	signal(SIGALRM, SIG_DFL);
	sigset_t none;
	sigemptyset(&none);
	sigprocmask(SIG_SETMASK, &none, NULL);
	alarm(seconds + 8);

	char num[24];
	int len = snprintf(num, sizeof num, "%ld\n", (long)getpid());
	int fd = open(pidfile, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
	if (fd < 0 || write(fd, num, len) != len) _exit(1);
	close(fd);

	int p[2];
	if (pipe(p)) _exit(1);
	pid_t player = fork();
	if (player < 0) _exit(1);
	if (!player) {
#ifdef __linux__
		prctl(PR_SET_PDEATHSIG, SIGKILL);
#endif
		dup2(p[0], 0);
		close(p[0]);
		close(p[1]);
		close(ready_fd);
		signal(SIGPIPE, SIG_DFL);
		alarm(seconds + 5);	/* kept across execve: the player's own hard limit */
		exec_in_root(argv);
	}
	close(p[0]);
	fcntl(p[1], F_SETFL, O_NONBLOCK);

	int16_t buf[CHUNK * 2];
	size_t have = 0, off = 0;
	int st = 0, gone = 0, fed = 0, said = 0;
	double start = now_s(), deadline = start + seconds + 3;
	while (!stopping && !gone && !fed && now_s() < deadline) {
		if (off == have) {
			have = gen_fill(g, buf, CHUNK) * 4;
			off = 0;
			if (!have) { fed = 1; break; }
		}
		struct pollfd pf = { p[1], POLLOUT, 0 };
		if (poll(&pf, 1, 100) > 0) {
			ssize_t w = write(p[1], (char *)buf + off, have - off);
			if (w > 0) off += w;
			else if (w < 0 && errno != EAGAIN && errno != EINTR) nap_ms(20);	/* it closed: reaped below */
		}
		gone = reap(player, 0, &st);
		if (call_active()) stopping = 1;
		if (!said && !gone && now_s() - start > 0.3) {
			said = 1;
			if (write(ready_fd, "k", 1) == 1) close(ready_fd);
		}
	}
	close(p[1]);
	if (!said) {	/* ended within the first 0.3 s: report how */
		gone = gone || reap(player, fed ? 300 : 0, &st);
		if (!gone || (fed && WIFEXITED(st) && !WEXITSTATUS(st))) {
			if (write(ready_fd, "k", 1) == 1) close(ready_fd);
		} else {
			close(ready_fd);
		}
	}
	/* everything written: let it drain */
	while (fed && !gone && !stopping && now_s() < deadline) {
		gone = reap(player, 100, &st);
		if (call_active()) stopping = 1;
	}
	if (!gone) {
		kill(player, SIGTERM);
		if (!reap(player, 500, &st)) {
			kill(player, SIGKILL);
			while (waitpid(player, &st, 0) < 0 && errno == EINTR) {}
		}
	}
	if (read_pid(pidfile) == (long)getpid()) unlink(pidfile);
	_exit(0);
}

static void set_paths(const char *argv0)
{
	const char *e = getenv("OPENP2000_TESTSIGNAL_ROOT"), *run = getenv("OPENP2000_TESTSIGNAL_RUN");
	size_t n = strlen(argv0), s = strlen(SUFFIX);
	if (e) snprintf(root, sizeof root, "%s", e);
	else if (n >= s && !strcmp(argv0 + n - s, SUFFIX)) snprintf(root, sizeof root, "%.*s", (int)(n - s), argv0);
	else snprintf(root, sizeof root, "/newroot");
	snprintf(pidfile, sizeof pidfile, "%s/%s.pid", run ? run : "/run", NAME);
}

int main(int argc, char **argv)
{
	const char *sig = argc > 2 ? argv[2] : "";
	int json = argc > 1 && !strcmp(argv[1], "--json"), pcm = argc > 1 && !strcmp(argv[1], "--pcm");
	double level = MAX_LEVEL_DBFS;
	long seconds = 15;
	if ((!json && !pcm) || (strcmp(sig, "pink") && strcmp(sig, "sweep") && !(json && !strcmp(sig, "stop"))))
		return fail(2, "usage", "pink, sweep or stop");
	for (int i = 3; i < argc; i += 2) {
		char *end = NULL;
		if (i + 1 < argc && !strcmp(argv[i], "--level-dbfs")) level = strtod(argv[i + 1], &end);
		else if (i + 1 < argc && !strcmp(argv[i], "--seconds")) seconds = strtol(argv[i + 1], &end, 10);
		if (!end || end == argv[i + 1] || *end || !isfinite(level)) return fail(2, "usage", "bad option");
	}
	/* never louder or longer than this, only quieter and shorter */
	if (level > MAX_LEVEL_DBFS) level = MAX_LEVEL_DBFS;
	if (level < MIN_LEVEL_DBFS) level = MIN_LEVEL_DBFS;
	if (seconds > MAX_SECONDS) seconds = MAX_SECONDS;
	if (seconds < 1) seconds = 1;

	struct gen g;
	if (pcm) {
		int16_t buf[CHUNK * 2];
		int n;
		gen_init(&g, !strcmp(sig, "sweep"), level, seconds);
		while ((n = gen_fill(&g, buf, CHUNK)) > 0)
			if (fwrite(buf, 4, n, stdout) != (size_t)n) return 1;
		return fflush(stdout) ? 1 : 0;
	}

	set_paths(argv[0]);
	normal_process();
	signal(SIGCHLD, SIG_DFL);
	stop_running();		/* one signal at a time */
	if (!strcmp(sig, "stop")) {
		puts("{\"ok\":true,\"playing\":null}");
		return 0;
	}
	if (!in_root_exists("/usr/bin/pacat") || !in_root_exists("/usr/bin/pactl"))
		return fail(1, "no_player", "no player in this build");
	if (!in_root_exists("/run/user/0/pulse/native"))
		return fail(1, "no_sound", "sound is not running yet");
	if (call_active())
		return fail(6, "call_active", "not during a phone call");
	switch (mic_in_use()) {
	case 0: break;
	case 1: return fail(6, "mic_in_use", "the microphone is in use (phone call or Siri)");
	default: return fail(1, "no_sound", "the sound system does not answer");
	}

	gen_init(&g, !strcmp(sig, "sweep"), level, seconds);
	int ready[2];
	if (pipe(ready)) return fail(1, "failed", "could not start");
	pid_t pid = fork();
	if (pid < 0) return fail(1, "failed", "could not start");
	if (!pid) {
		close(ready[0]);
		play(&g, seconds, ready[1]);
	}
	close(ready[1]);
	struct pollfd pf = { ready[0], POLLIN, 0 };
	char k = 0;
	if (poll(&pf, 1, 2500) <= 0 || read(ready[0], &k, 1) != 1) {
		stop_running();
		return fail(1, "player_failed", "the player did not start");
	}
	printf("{\"ok\":true,\"playing\":{\"signal\":\"%s\",\"level_dbfs\":%.0f,\"seconds\":%ld}}\n", sig, level, seconds);
	return 0;
}
