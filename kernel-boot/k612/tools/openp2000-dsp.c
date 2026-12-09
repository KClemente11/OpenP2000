// SPDX-License-Identifier: GPL-2.0
// SPDX-FileCopyrightText: 2026 Yoni Gozman
/*
 * openp2000-dsp - send the hardware equalizer settings to the vehicle MCU.
 *
 *   openp2000-dsp [--file PATH] [--only gains|all]            print the frames, send nothing (default)
 *   openp2000-dsp --send [--file PATH] [--only gains|all]     send them through the transmit gate
 *       [--tty /dev/ttyAMAn] [--gate-file PATH]             another port or gate (host test)
 *       [--enable-file PATH] [--lock-file PATH]             other switch / lock (host test)
 *
 * The ADAU1701 DSP is controlled by the MCU: the SoC only sends indexes and
 * the MCU computes the biquads and keeps them in its EEPROM (research/dsp-eq/
 * README.md). Three frames of group 0x11, the only ones this tool can build:
 *
 *   11/51  16 gain indexes (0..36, 18 = flat)       exactly 16 payload bytes
 *   11/70  16 frequencies, big-endian u16 Hz        exactly 32 payload bytes
 *   11/71  16 Q indexes, big-endian u16 (1..295)    exactly 32 payload bytes
 *
 * Frame: FA seq grp cmd len payload... XOR AF, seq 00, XOR over FA..payload.
 * The lengths are constants: an 11/51 longer than 16 bytes would overwrite
 * MCU RAM. There is no raw or hex mode.
 *
 * Sending is OFF unless the root image carries /etc/openp2000/dsp-eq.enable
 * (an empty file; the image does not contain it by default). Without it
 * --send prints the frames, opens nothing and exits 8.
 *
 * The state file (strict; the OpenP2000 equalizer page writes it):
 *   # comments and blank lines
 *   preset=NAME                   optional, [a-z0-9-]{1,24}
 *   EQ f,q,g f,q,g ... (16 triples: Hz 31..18000, Q index 1..295, gain index 0..36)
 * Exactly one EQ line. A file that does not parse sends nothing (exit 5).
 *
 * Gate: as p2000-mcu-ready: one gated session per frame ("open N", N bytes,
 * tcdrain, "close"), the gate's report must be N sent, 0 dropped, idle.
 * Sessions are serialised with flock on the lock file; frames are at least
 * 50 ms apart.
 *
 * JSON mode, for the web page (openp2000-webui), one object on stdout:
 *
 *   openp2000-dsp --json get|status      {saved, applied, default, limits, enabled}
 *   openp2000-dsp --json set             request on stdin: {"eq":{"bands":[16],"preset":N},"apply":true}
 *                                        or {"bands":[{"index":i,...}],"apply":true}
 *   openp2000-dsp --json reset --apply   the factory flat equalizer
 *   openp2000-dsp --json save            writes nothing (applying already saves)
 *
 * It builds the same three frames with the same ranges and sends them the same
 * way. There is ONE equalizer, shared with the screen: applying writes the
 * state file and sends it. 11/70 and 11/71 go only when they differ from what
 * the MCU was last sent, which is recorded in "<state file>.sent" ("applied").
 * When that record says the MCU holds other frequencies or Q than the file,
 * --send --only gains sends all three, so the screen's gains cannot land on
 * frequencies the web page left behind.
 *
 * Exit: 0 done / printed; 1 not (all) sent; 2 usage; 3 port cannot transmit;
 * 4 gate report wrong; 5 state file invalid; 6 another sender holds the lock;
 * 8 sending is not enabled (no dsp-eq.enable). JSON mode also: 7 cannot write
 * the state file.
 */
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <limits.h>
#include <poll.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define MCU_UART_ADDR	"e8000000"
#define GATE_ATTR	"p2000_tx_gate"
#define ENABLE_FILE	"/etc/openp2000/dsp-eq.enable"
#define LOCK_FILE	"/run/p2000-mcu-tx.lock"
#define STATE_VAR	"/var/lib/openp2000/dsp-eq.conf"
#define FRAME_GAP_MS	50
#define BANDS		16
#define JSON_GAP_MS	250	/* JSON mode: wait this long before each send */
#define STDIN_MAX	8192
#define PRESET_MAX	24

struct band { unsigned freq, q, gain; };

/* FA seq group cmd len payload... xor AF; returns the frame length. */
static size_t frame(unsigned char *out, unsigned seq, unsigned grp, unsigned cmd,
		    const unsigned char *payload, size_t n)
{
	size_t i, len = 0;
	unsigned char x = 0;

	out[len++] = 0xfa;
	out[len++] = seq;
	out[len++] = grp;
	out[len++] = cmd;
	out[len++] = n;
	for (i = 0; i < n; i++)
		out[len++] = payload[i];
	for (i = 0; i < len; i++)
		x ^= out[i];
	out[len++] = x;
	out[len++] = 0xaf;
	return len;
}

/* The three frames of an EQ. Lengths are fixed: 23, 39, 39 bytes. */
static size_t build(const struct band *b, int which, unsigned char *f)
{
	unsigned char p[32];
	int i;

	if (which == 0x51) {
		for (i = 0; i < BANDS; i++)
			p[i] = b[i].gain;
		return frame(f, 0, 0x11, 0x51, p, 16);
	}
	for (i = 0; i < BANDS; i++) {
		unsigned v = which == 0x70 ? b[i].freq : b[i].q;

		p[2 * i] = v >> 8;
		p[2 * i + 1] = v & 0xff;
	}
	return frame(f, 0, 0x11, which, p, 32);
}

static const unsigned short factory_freq[BANDS] = {
	31, 63, 80, 160, 375, 600, 800, 1000, 1250, 1600, 2200, 3150, 4400, 6300, 8000, 18000
};

/* Refuse to run if the flat EQ does not produce the documented bytes. */
static int self_check(void)
{
	static const unsigned char flat51[] = {
		0xfa, 0x00, 0x11, 0x51, 0x10, 0x12, 0x12, 0x12, 0x12, 0x12, 0x12, 0x12, 0x12, 0x12,
		0x12, 0x12, 0x12, 0x12, 0x12, 0x12, 0x12, 0xaa, 0xaf };
	struct band b[BANDS];
	unsigned char f[48];
	int i;

	for (i = 0; i < BANDS; i++) {
		b[i].freq = factory_freq[i];
		b[i].q = 81;
		b[i].gain = 18;
	}
	return build(b, 0x51, f) == sizeof flat51 && !memcmp(f, flat51, sizeof flat51) &&
	       build(b, 0x70, f) == 39 && build(b, 0x71, f) == 39;
}

/* Reads a canonical unsigned decimal (no leading zero), up to max, then stop. */
static int number(const char **p, char stop, unsigned long max, unsigned *out)
{
	const char *s = *p;
	unsigned long v = 0;
	int digits = 0;

	while (*s >= '0' && *s <= '9') {
		if (digits && v == 0)
			return -1;
		v = v * 10 + (*s - '0');
		if (++digits > 5 || v > max)
			return -1;
		s++;
	}
	if (!digits || *s != stop)
		return -1;
	*p = stop ? s + 1 : s;
	*out = v;
	return 0;
}

/* Parses one EQ line body ("f,q,g f,q,g ..."). */
static int parse_eq(const char *s, struct band *b)
{
	int i;

	for (i = 0; i < BANDS; i++) {
		if (number(&s, ',', 18000, &b[i].freq) || b[i].freq < 31 ||
		    number(&s, ',', 295, &b[i].q) || b[i].q < 1 ||
		    number(&s, i == BANDS - 1 ? '\0' : ' ', 36, &b[i].gain))
			return -1;
	}
	return 0;
}

static int preset_ok(const char *s)
{
	size_t n = strlen(s), i;

	for (i = 0; i < n; i++)
		if (!((s[i] >= 'a' && s[i] <= 'z') || (s[i] >= '0' && s[i] <= '9') || s[i] == '-'))
			return 0;
	return n >= 1 && n <= 24;
}

/* 0 ok; -1 invalid or unreadable; -2 absent. name: the preset ("" none), or NULL. */
static int load(const char *path, struct band *b, char *name)
{
	char line[512];
	FILE *fp = fopen(path, "r");
	int have = 0, preset = 0, ln = 0;

	if (name)
		*name = 0;
	if (!fp)
		return errno == ENOENT ? -2 : -1;
	while (fgets(line, sizeof line, fp)) {
		size_t l = strlen(line);

		ln++;
		if (!l || line[l - 1] != '\n')
			goto bad;	/* too long, or no final newline */
		line[--l] = 0;
		if (!*line || *line == '#')
			continue;
		if (!strncmp(line, "preset=", 7)) {
			if (preset++ || !preset_ok(line + 7))
				goto bad;
			if (name)
				strcpy(name, line + 7);
		} else if (!strncmp(line, "EQ ", 3)) {
			if (have++ || parse_eq(line + 3, b))
				goto bad;
		} else {
			goto bad;
		}
	}
	fclose(fp);
	if (have == 1)
		return 0;
	fprintf(stderr, "openp2000-dsp: %s: no EQ line\n", path);
	return -1;
bad:
	fprintf(stderr, "openp2000-dsp: %s:%d: not a valid equalizer file\n", path, ln);
	fclose(fp);
	return -1;
}

static int find_mcu_tty(char *path, size_t size)
{
	glob_t g;
	size_t i;
	int found = 0;

	if (glob("/sys/class/tty/ttyAMA*", 0, NULL, &g) != 0)
		return 0;
	for (i = 0; i < g.gl_pathc && !found; i++) {
		char dev[PATH_MAX], real[PATH_MAX];

		snprintf(dev, sizeof dev, "%s/device", g.gl_pathv[i]);
		if (!realpath(dev, real) || !strstr(real, MCU_UART_ADDR))
			continue;
		snprintf(path, size, "/dev/%s", strrchr(g.gl_pathv[i], '/') + 1);
		found = 1;
	}
	globfree(&g);
	return found;
}

/* 1 receive-only, 0 not, -1 no device tree node (a pty in tests). */
static int rx_only(const char *tty)
{
	const char *name = strrchr(tty, '/');
	char p[PATH_MAX];

	name = name ? name + 1 : tty;
	snprintf(p, sizeof p, "/sys/class/tty/%s/device/of_node", name);
	if (access(p, F_OK) != 0)
		return -1;
	snprintf(p, sizeof p, "/sys/class/tty/%s/device/of_node/p2000,rx-only", name);
	return access(p, F_OK) == 0;
}

static void on_alarm(int s) { (void)s; }

static int gate_write(const char *gate, const char *cmd)
{
	int fd = open(gate, O_WRONLY);
	ssize_t n;

	if (fd < 0)
		return -1;
	n = write(fd, cmd, strlen(cmd));
	if (close(fd) || n != (ssize_t)strlen(cmd))
		return -1;
	return 0;
}

static int gate_read(const char *gate, char *buf, size_t size)
{
	int fd = open(gate, O_RDONLY);
	size_t have = 0;
	ssize_t n;

	if (fd < 0)
		return -1;
	while (have + 1 < size && (n = read(fd, buf + have, size - 1 - have)) > 0)
		have += n;
	close(fd);
	buf[have] = 0;
	buf[strcspn(buf, "\n")] = 0;
	return 0;
}

static long gate_field(const char *line, const char *key)
{
	char k[32];
	const char *p;

	snprintf(k, sizeof k, " %s=", key);
	p = strstr(line, k);
	return p ? strtol(p + strlen(k), NULL, 10) : -1;
}

static int write_frame(int fd, const unsigned char *f, size_t len)
{
	size_t done = 0;

	while (done < len) {
		ssize_t w = write(fd, f + done, len - done);

		if (w > 0) {
			done += w;
		} else if (w < 0 && errno == EAGAIN) {
			struct pollfd p = { .fd = fd, .events = POLLOUT };

			if (poll(&p, 1, 1000) <= 0)
				return -1;
		} else if (!(w < 0 && errno == EINTR)) {
			perror("write");
			return -1;
		}
	}
	return 0;
}

static int drain(int fd)
{
	struct sigaction sa;

	memset(&sa, 0, sizeof sa);
	sa.sa_handler = on_alarm;
	sigaction(SIGALRM, &sa, NULL);
	alarm(2);
	if (tcdrain(fd)) {
		fprintf(stderr, "openp2000-dsp: frame queued but not drained within 2 s; output discarded\n");
		tcflush(fd, TCOFLUSH);
		alarm(0);
		return -1;
	}
	alarm(0);
	return 0;
}

static void sleep_ms(unsigned ms)
{
	struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };

	while (nanosleep(&ts, &ts) && errno == EINTR)
		;
}

/* One gated session: exactly this frame, then closed. 0 sent; 1 not sent; 4 gate report wrong. */
static int gate_session(int fd, const char *gate, const unsigned char *f, size_t len)
{
	char state[160] = "", cmd[16];
	int ok, tries, opened;

	if (write(fd, f, 0) < 0 || tcflush(fd, TCOFLUSH)) {
		perror("flushing the output queue");
		return 1;
	}
	snprintf(cmd, sizeof cmd, "open %zu\n", len);
	for (tries = 0; (opened = gate_write(gate, cmd)) && errno == EBUSY && tries < 40; tries++)
		sleep_ms(50);
	if (opened) {
		fprintf(stderr, "openp2000-dsp: %s: cannot open the gate (%s); nothing sent\n",
			gate, strerror(errno));
		return 1;
	}
	if (gate_read(gate, state, sizeof state) || strncmp(state, "open ", 5) ||
	    gate_field(state, "budget") != (long)len || gate_field(state, "sent") != 0) {
		fprintf(stderr, "openp2000-dsp: gate not open as asked (\"%s\"); nothing sent\n", state);
		gate_write(gate, "close\n");
		return 1;
	}
	printf("gate open: %s\n", state);
	ok = !write_frame(fd, f, len);
	ok = !drain(fd) && ok;
	if (gate_write(gate, "close\n"))
		fprintf(stderr, "openp2000-dsp: %s: close failed (%s)\n", gate, strerror(errno));
	if (gate_read(gate, state, sizeof state) || strncmp(state, "closed ", 7)) {
		fprintf(stderr, "openp2000-dsp: GATE NOT CLOSED (\"%s\")\n", state);
		return 4;
	}
	printf("gate closed: %s\n", state);
	if (gate_field(state, "sent") != (long)len || gate_field(state, "dropped") != 0 ||
	    gate_field(state, "idle") != 1) {
		fprintf(stderr, "openp2000-dsp: the gate reports %ld bytes sent, %ld dropped, idle %ld; "
				"wanted exactly %zu, 0, 1\n", gate_field(state, "sent"),
			gate_field(state, "dropped"), gate_field(state, "idle"), len);
		return 4;
	}
	return ok ? 0 : 1;
}

static void factory(struct band *b)
{
	int i;

	for (i = 0; i < BANDS; i++) {
		b[i].freq = factory_freq[i];
		b[i].q = 81;
		b[i].gain = 18;
	}
}

/* Which of the frequency (2) and Q (4) frames two equalizers differ in. */
static int differs(const struct band *a, const struct band *b)
{
	int i, mask = 0;

	for (i = 0; i < BANDS; i++)
		mask |= (a[i].freq != b[i].freq ? 2 : 0) | (a[i].q != b[i].q ? 4 : 0);
	return mask;
}

/* Temporary file next to it, flushed, renamed over it. b NULL: "not known". */
static int store(const char *path, const char *preset, const struct band *b)
{
	char tmp[PATH_MAX], dir[PATH_MAX], *slash;
	FILE *fp;
	int fd, i, ok;

	snprintf(dir, sizeof dir, "%s", path);
	slash = strrchr(dir, '/');
	if (slash && slash != dir) {
		*slash = 0;
		mkdir(dir, 0755);
	}
	snprintf(tmp, sizeof tmp, "%s.new.%ld", path, (long)getpid());
	unlink(tmp);
	fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL, 0644);
	if (fd < 0 || !(fp = fdopen(fd, "w"))) {
		perror(tmp);
		return -1;
	}
	fprintf(fp, "# OpenP2000 equalizer, written by openp2000-dsp (research/dsp-eq/README.md).\n");
	if (b) {
		if (preset && *preset)
			fprintf(fp, "preset=%s\n", preset);
		fprintf(fp, "EQ");
		for (i = 0; i < BANDS; i++)
			fprintf(fp, " %u,%u,%u", b[i].freq, b[i].q, b[i].gain);
		fprintf(fp, "\n");
	} else {
		fprintf(fp, "# a send did not finish: what the MCU holds is not known\n");
	}
	ok = !fflush(fp) && !fsync(fd);
	ok = !fclose(fp) && ok;
	if (!ok || rename(tmp, path)) {
		perror(path);
		unlink(tmp);
		return -1;
	}
	return 0;
}

/* The record of what the MCU was last sent: 0 known; -1 not known; -2 none yet. */
static int record(const char *path, struct band *b, char *preset)
{
	char line[512];
	FILE *fp = fopen(path, "r");
	int eq = 0;

	if (!fp)
		return errno == ENOENT ? -2 : -1;
	while (fgets(line, sizeof line, fp))
		eq |= !strncmp(line, "EQ ", 3);
	fclose(fp);
	return eq && !load(path, b, preset) ? 0 : -1;
}

/* The MCU's port and its transmit gate. 0 ok; 1 no port; 3 cannot transmit. */
static int find_port(const char **tty, const char **gate)
{
	static char found[64], gatebuf[PATH_MAX];
	const char *name;

	if (!*tty) {
		if (!find_mcu_tty(found, sizeof found)) {
			fprintf(stderr, "openp2000-dsp: no ttyAMA* at %s\n", MCU_UART_ADDR);
			return 1;
		}
		*tty = found;
	}
	name = strrchr(*tty, '/');
	name = name ? name + 1 : *tty;
	if (!*gate) {
		snprintf(gatebuf, sizeof gatebuf, "/sys/class/tty/%s/" GATE_ATTR, name);
		if (access(gatebuf, F_OK) == 0)
			*gate = gatebuf;
	}
	if (!*gate && rx_only(*tty) != -1) {
		fprintf(stderr, "openp2000-dsp: %s has no usable transmit gate; nothing sent\n", *tty);
		return 3;
	}
	return 0;
}

/* One sender at a time; held until exit. 0 ok; 1 error; 6 held by another. */
static int lock_tx(const char *lock)
{
	int fd = open(lock, O_RDWR | O_CREAT | O_CLOEXEC, 0600), r;

	if (fd < 0) {
		if (errno == ENOENT || errno == EROFS)
			return 0;
		fprintf(stderr, "openp2000-dsp: %s: %s\n", lock, strerror(errno));
		return 1;
	}
	for (r = 0; flock(fd, LOCK_EX | LOCK_NB) && r < 40; r++)
		sleep_ms(50);
	if (r == 40) {
		fprintf(stderr, "openp2000-dsp: another sender holds %s; nothing sent\n", lock);
		return 6;
	}
	return 0;
}

static int open_port(const char *tty)
{
	struct termios tio;
	int fd = open(tty, O_WRONLY | O_NOCTTY | O_NONBLOCK);

	if (fd < 0) {
		perror(tty);
		return -1;
	}
	if (tcgetattr(fd, &tio)) {
		perror("tcgetattr");
		return -1;
	}
	cfmakeraw(&tio);
	tio.c_cflag |= CLOCAL | CREAD;
	tio.c_cflag &= ~(CRTSCTS | CSTOPB | PARENB);
	tio.c_iflag &= ~(IXON | IXOFF | IXANY);
	tio.c_cc[VMIN] = 1;
	tio.c_cc[VTIME] = 0;
	cfsetispeed(&tio, B115200);
	cfsetospeed(&tio, B115200);
	if (tcsetattr(fd, TCSANOW, &tio)) {
		perror("tcsetattr");
		return -1;
	}
	tcflow(fd, TCOON);
	return fd;
}

static const int cmds[3] = { 0x51, 0x70, 0x71 };

/* Sends the frames in mask (1 = 11/51, 2 = 11/70, 4 = 11/71) of b and keeps the
 * record: "not known" while frequencies or Q are on their way. *sent: what left. */
static int send_eq(int fd, const char *gate, const char *tty, const struct band *b, int mask,
		   const char *rec, const char *preset, int *sent)
{
	struct band mcu[BANDS];
	unsigned char f[48];
	size_t len;
	int i, rc;

	*sent = 0;
	if (record(rec, mcu, NULL))
		factory(mcu);
	if (mask & 6)
		store(rec, NULL, NULL);
	for (i = 0; i < 3; i++) {
		if (!(mask & (1 << i)))
			continue;
		if (*sent)
			sleep_ms(FRAME_GAP_MS);
		len = build(b, cmds[i], f);
		rc = gate ? gate_session(fd, gate, f, len) :
			    ((write_frame(fd, f, len) || drain(fd)) ? 1 : 0);
		if (rc) {
			fprintf(stderr, "openp2000-dsp: 11/%02x not sent; stopping\n", cmds[i]);
			return rc;
		}
		*sent |= 1 << i;
		printf("sent 11/%02x (%zu bytes) to %s\n", cmds[i], len, tty);
	}
	for (i = 0; i < BANDS; i++) {
		mcu[i].gain = b[i].gain;
		if (mask & 2)
			mcu[i].freq = b[i].freq;
		if (mask & 4)
			mcu[i].q = b[i].q;
	}
	store(rec, preset, mcu);
	return 0;
}

/* ---- JSON mode ------------------------------------------------------------- */

static const char *ws(const char *p)
{
	while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')
		p++;
	return p;
}

static const char *digits(const char *p)
{
	const char *s = p;

	while (*p >= '0' && *p <= '9')
		p++;
	return p == s ? NULL : p;
}

/* The end of the JSON value at p, or NULL when it is not one. */
static const char *value(const char *p, int depth)
{
	if (*p == '"') {
		for (p++; *p != '"'; p++) {
			if ((unsigned char)*p < 0x20)
				return NULL;
			if (*p == '\\' && (!*++p || !strchr("\"\\/bfnrtu", *p)))
				return NULL;
		}
		return p + 1;
	}
	if (*p == '{' || *p == '[') {
		char close = *p == '{' ? '}' : ']';

		if (depth > 6)
			return NULL;
		p = ws(p + 1);
		if (*p == close)
			return p + 1;
		for (;;) {
			if (close == '}') {
				if (*p != '"' || !(p = value(p, depth + 1)) || *(p = ws(p)) != ':')
					return NULL;
				p = ws(p + 1);
			}
			if (!(p = value(p, depth + 1)))
				return NULL;
			p = ws(p);
			if (*p == close)
				return p + 1;
			if (*p != ',')
				return NULL;
			p = ws(p + 1);
		}
	}
	if (!strncmp(p, "true", 4) || !strncmp(p, "null", 4))
		return p + 4;
	if (!strncmp(p, "false", 5))
		return p + 5;
	if (*p == '-')
		p++;
	if (*p == '0')
		p++;
	else if (!(p = digits(p)))
		return NULL;
	if (*p == '.' && !(p = digits(p + 1)))
		return NULL;
	if (*p == 'e' || *p == 'E') {
		p++;
		if (*p == '+' || *p == '-')
			p++;
		p = digits(p);
	}
	return p;
}

/* A string without escapes, at most n-1 bytes; anything else gives "?". */
static void text(const char *v, char *out, size_t n)
{
	const char *e = *v == '"' ? value(v, 0) : NULL;
	size_t len = e ? (size_t)(e - v - 2) : 0;

	if (!e || len >= n || memchr(v + 1, '\\', len)) {
		snprintf(out, n, "?");
		return;
	}
	memcpy(out, v + 1, len);
	out[len] = 0;
}

/* The next member of a checked object or array: at starts behind its brace.
 * NULL at the end. key: NULL for an array. */
static const char *item(const char *at, char *key, size_t n, const char **val)
{
	at = ws(at);
	if (*at == '}' || *at == ']')
		return NULL;
	if (key) {
		text(at, key, n);
		at = ws(ws(value(at, 0)) + 1);
	}
	*val = at;
	at = ws(value(at, 0));
	return *at == ',' ? at + 1 : at;
}

/* The index of key in names, once only per object; -1 unknown or repeated. */
static int which_key(const char *key, const char *const *names, unsigned *seen)
{
	int i;

	for (i = 0; names[i]; i++)
		if (!strcmp(key, names[i]) && !(*seen & (1u << i))) {
			*seen |= 1u << i;
			return i;
		}
	return -1;
}

static int num(const char *v, double lo, double hi, double *out)
{
	if (*v != '-' && !(*v >= '0' && *v <= '9'))
		return -1;
	*out = strtod(v, NULL);
	return *out >= lo && *out <= hi ? 0 : -1;
}

static int integer(const char *v, long lo, long hi, unsigned *out)
{
	double d;

	if (num(v, lo, hi, &d) || d != (double)(long)d)
		return -1;
	*out = (long)d;
	return 0;
}

/* The MCU's Q of a Q index 1..295 (research/dsp-eq/README.md). */
static double q_of(int i)
{
	if (i <= 80)
		return 142.947 / (i + 4.946);
	if (i <= 160)
		return 131.247 / (i - 2.033);
	if (i <= 240)
		return 114.02 / (i - 23.067);
	return 97.048 / (i - 54.356);
}

static unsigned q_index(double q)
{
	double best = 1e9, d;
	unsigned at = 1;
	int i;

	for (i = 1; i <= 295; i++) {
		d = q_of(i) > q ? q_of(i) - q : q - q_of(i);
		if (d < best) {
			best = d;
			at = i;
		}
	}
	return at;
}

static FILE *reply;
static const char *jcmd = "?";
static int jenabled;

static void head(int ok)
{
	fprintf(reply, "{\"ok\":%s,\"cmd\":\"%s\",\"enabled\":%s", ok ? "true" : "false", jcmd,
		jenabled ? "true" : "false");
}

static int jfail(int code, const char *err, const char *msg, const char *field)
{
	head(0);
	fprintf(reply, ",\"error\":{\"code\":\"%s\",\"message\":\"%s\"", err, msg);
	if (field)
		fprintf(reply, ",\"field\":\"%s\"", field);
	fprintf(reply, "},\"exit\":%d}\n", code);
	return code;
}

static void put_eq(const char *name, const struct band *b, const char *preset)
{
	int i;

	if (!b) {
		fprintf(reply, ",\"%s\":null", name);
		return;
	}
	fprintf(reply, ",\"%s\":{\"preset\":\"%s\",\"bands\":[", name, *preset ? preset : "custom");
	for (i = 0; i < BANDS; i++)
		fprintf(reply, "%s{\"freqHz\":%u,\"qIndex\":%u,\"gainIndex\":%u,\"gainDb\":%.2f,\"q\":%.3f}",
			i ? "," : "", b[i].freq, b[i].q, b[i].gain, ((int)b[i].gain - 18) / 1.5, q_of(b[i].q));
	fprintf(reply, "]}");
}

/* "saved" (the state file) and "applied" (the record), as they are now. */
static void put_state(const char *file, const char *rec)
{
	struct band b[BANDS];
	char name[PRESET_MAX + 1];
	int r = load(file, b, name);

	put_eq("saved", r ? NULL : b, name);
	if (r == -1)
		fprintf(reply, ",\"savedInvalid\":true");
	r = record(rec, b, name);
	put_eq("applied", r ? NULL : b, name);
}

/* One band object over the band it names. partial: it carries its "index". */
static int parse_band(const char *obj, struct band *all, int at, int partial)
{
	static const char *const names[] = { "freqHz", "qIndex", "q", "gainIndex", "gainDb", "index", NULL };
	const char *it, *v, *vals[6] = { 0 };
	char key[16], field[48];
	unsigned seen = 0, idx = at;
	struct band b;
	double d;
	int k;

	snprintf(field, sizeof field, "bands[%d]", at);
	if (*obj != '{')
		return jfail(2, "invalid_value", "band is not an object", field);
	for (it = obj + 1; (it = item(it, key, sizeof key, &v));) {
		k = which_key(key, names, &seen);
		if (k < 0 || (k == 5 && !partial))
			return jfail(2, "invalid_value", "unknown or repeated key in a band", field);
		vals[k] = v;
	}
	if (partial && (!vals[5] || integer(vals[5], 0, BANDS - 1, &idx)))
		return jfail(2, "invalid_value", "index 0..15 required", field);
	b = all[idx];
	if ((vals[1] && vals[2]) || (vals[3] && vals[4]))
		return jfail(2, "invalid_value", "both forms given for one field", field);
	if (vals[0] && integer(vals[0], 31, 18000, &b.freq))
		return jfail(2, "invalid_value", "frequency out of range (31..18000)", field);
	if (vals[1] && integer(vals[1], 1, 295, &b.q))
		return jfail(2, "invalid_value", "Q index out of range (1..295)", field);
	if (vals[2]) {
		if (num(vals[2], 0.39, 24.1, &d))
			return jfail(2, "invalid_value", "Q out of range", field);
		b.q = q_index(d);
	}
	if (vals[3] && integer(vals[3], 0, 36, &b.gain))
		return jfail(2, "invalid_value", "gain index out of range (0..36)", field);
	if (vals[4]) {
		if (num(vals[4], -12.0, 12.0, &d))
			return jfail(2, "invalid_value", "gain out of range (-12..12 dB)", field);
		b.gain = (int)(d * 1.5 + 18.5);
	}
	all[idx] = b;
	return 0;
}

/* The request of "set" merged over b. 0 ok, else the exit code (reply made). */
static int parse_set(const char *req, struct band *b, char *preset, int *apply, int *save)
{
	static const char *const top[] = { "eq", "bands", "apply", "save", NULL };
	static const char *const eqk[] = { "bands", "preset", NULL };
	const char *it, *v, *vals[4] = { 0 }, *list = NULL, *name = NULL;
	char key[16], t[PRESET_MAX + 1];
	unsigned seen = 0;
	int k, n, rc;

	for (it = req + 1; (it = item(it, key, sizeof key, &v));) {
		if ((k = which_key(key, top, &seen)) < 0)
			return jfail(2, "invalid_value", "unknown or repeated key", NULL);
		vals[k] = v;
	}
	for (k = 2; k < 4; k++)
		if (vals[k] && strncmp(vals[k], "true", 4) && strncmp(vals[k], "false", 5))
			return jfail(2, "invalid_value", "apply and save are true or false", NULL);
	*apply = vals[2] && *vals[2] == 't';
	*save = vals[3] && *vals[3] == 't';
	if (!vals[0] == !vals[1])
		return jfail(2, "usage", "expected eq or bands", NULL);
	strcpy(preset, "custom");
	if (vals[0]) {
		if (*vals[0] != '{')
			return jfail(2, "invalid_value", "eq is not an object", "eq");
		seen = 0;
		for (it = vals[0] + 1; (it = item(it, key, sizeof key, &v));) {
			if ((k = which_key(key, eqk, &seen)) < 0)
				return jfail(2, "invalid_value", "unknown or repeated key in eq", "eq");
			if (k == 0)
				list = v;
			else
				name = v;
		}
		if (name) {
			text(name, t, sizeof t);
			if (!preset_ok(t))
				return jfail(2, "invalid_value", "preset: a-z, 0-9 and -, 1..24", "eq.preset");
			strcpy(preset, t);
		}
	} else {
		list = vals[1];
	}
	if (!list || *list != '[')
		return jfail(2, "invalid_value", "bands is not an array", "bands");
	for (n = 0, it = list + 1; (it = item(it, NULL, 0, &v)); n++) {
		if (n >= BANDS)
			return jfail(2, "invalid_value", "at most 16 bands", "bands");
		if ((rc = parse_band(v, b, n, !vals[0])))
			return rc;
	}
	if (vals[0] ? n != BANDS : !n)
		return jfail(2, "invalid_value", "an eq has exactly 16 bands", "eq.bands");
	return 0;
}

/* The server runs at SCHED_IDLE and nice 19; a send must not stall inside an
 * open gate (the gate times out after 1 s). */
static void normal_priority(void)
{
#ifdef SCHED_IDLE
	struct sched_param sp = { 0 };

	if (sched_getscheduler(0) == SCHED_IDLE && sched_setscheduler(0, SCHED_OTHER, &sp))
		perror("openp2000-dsp: scheduling policy");
#endif
	if (setpriority(PRIO_PROCESS, 0, 0))
		perror("openp2000-dsp: priority");
}

static int json_main(const char *cmd, int apply, int save, int dry, const char *file,
		     const char *enable, const char *lock, const char *tty, const char *gate)
{
	static char req[STDIN_MAX + 2];
	struct band b[BANDS], old[BANDS], mcu[BANDS], now[BANDS];
	char rec[PATH_MAX], preset[PRESET_MAX + 1] = "flat", oldname[PRESET_MAX + 1], name[PRESET_MAX + 1];
	unsigned char f[48];
	const char *end;
	size_t n = 0, len, j;
	ssize_t got;
	int known, had, mask, sent = 0, fd, rc, i, set, bytes = 0, listed = 0;

	reply = fdopen(dup(1), "w");
	if (!reply || dup2(2, 1) < 0)	/* only the reply goes to stdout */
		return 1;
	jenabled = access(enable, F_OK) == 0;
	snprintf(rec, sizeof rec, "%s.sent", file);
	if (cmd && (!strcmp(cmd, "get") || !strcmp(cmd, "status"))) {
		jcmd = "get";
		head(1);
		put_state(file, rec);
		factory(b);
		put_eq("default", b, "flat");
		fprintf(reply, ",\"limits\":{\"bands\":16,\"freqHz\":[31,18000],\"qIndex\":[1,295],"
			       "\"gainIndex\":[0,36],\"flatGainIndex\":18,\"gainDbStep\":0.6667,"
			       "\"minSendIntervalMs\":%d,\"maxGainIndexPolicy\":36}}\n", JSON_GAP_MS);
		return 0;
	}
	if (cmd && !strcmp(cmd, "set"))
		jcmd = "set";
	else if (cmd && !strcmp(cmd, "reset"))
		jcmd = "reset";
	else if (cmd && !strcmp(cmd, "save"))
		jcmd = "save";
	else
		return jfail(2, "usage", "unknown command", NULL);
	if (!jenabled && !dry)
		return jfail(8, "not_enabled", "the equaliser is not enabled on this unit; nothing sent or saved", NULL);
	if (!strcmp(jcmd, "save")) {
		head(1);
		put_state(file, rec);
		fprintf(reply, ",\"sent\":[]}\n");
		return 0;
	}
	set = !strcmp(jcmd, "set");
	if (set) {
		while (n <= STDIN_MAX && (got = read(0, req + n, STDIN_MAX + 1 - n)) != 0) {
			if (got > 0)
				n += got;
			else if (errno != EINTR)
				break;
		}
		req[n] = 0;
		end = n <= STDIN_MAX && strlen(req) == n && *ws(req) == '{' ? value(ws(req), 0) : NULL;
		if (!end || *ws(end))
			return jfail(2, "invalid_json", "stdin is not one JSON object of at most 8 KiB", NULL);
		factory(b);	/* checked once before the port and the lock */
		if ((rc = parse_set(ws(req), b, preset, &apply, &save)))
			return rc;
	}
	if (save && !apply)
		return jfail(2, "invalid_value", "there is one equaliser: it is saved by applying it", "save");

	if (apply && !dry) {
		rc = find_port(&tty, &gate);
		if (rc)
			return jfail(rc, rc == 3 ? "no_transmit" : "not_sent",
				     "the MCU port cannot transmit; nothing sent", NULL);
		rc = lock_tx(lock);
		if (rc)
			return jfail(rc, rc == 6 ? "busy" : "io_error", "another sender is busy; nothing sent", NULL);
		normal_priority();
		sleep_ms(JSON_GAP_MS);
	}
	/* under the lock: the shared state as it is now */
	had = load(file, old, oldname);
	known = record(rec, mcu, name);
	factory(b);
	if (set) {
		if (!had)
			memcpy(b, old, sizeof b);
		else if (!known)
			memcpy(b, mcu, sizeof b);
		if ((rc = parse_set(ws(req), b, preset, &apply, &save)))
			return rc;
	}
	if (!apply) {	/* a check only: nothing written or sent */
		head(1);
		put_state(file, rec);
		fprintf(reply, ",\"sent\":[],\"bytes\":0,\"dryRun\":true}\n");
		return 0;
	}
	mask = 1 | (known ? 6 : differs(mcu, b));
	if (dry) {
		head(1);
		put_state(file, rec);
		fprintf(reply, ",\"sent\":[],\"bytes\":0,\"dryRun\":true,\"frames\":[");
		for (i = 0; i < 3; i++) {
			if (!(mask & (1 << i)))
				continue;
			len = build(b, cmds[i], f);
			fprintf(reply, "%s\"", listed++ ? "," : "");
			for (j = 0; j < len; j++)
				fprintf(reply, "%s%02x", j ? " " : "", f[j]);
			fprintf(reply, "\"");
		}
		fprintf(reply, "]}\n");
		return 0;
	}
	fd = open_port(tty);
	if (fd < 0)
		return jfail(1, "not_sent", "cannot open the MCU port; nothing sent", NULL);
	/* the file first: the screen writes it without the lock, and its send,
	 * waiting for the lock, then sends whatever is newest */
	if (store(file, preset, b))
		return jfail(7, "io_error", "cannot write the equaliser file; nothing sent", NULL);
	rc = send_eq(fd, gate, tty, b, mask, rec, preset, &sent);
	if (rc) {
		/* put the old file back, unless someone has written another since */
		if (!load(file, now, name) && !memcmp(now, b, sizeof b) && !strcmp(name, preset)) {
			if (!had)
				store(file, oldname, old);
			else if (had == -2)
				unlink(file);
		}
		return jfail(rc, rc == 4 ? "gate_mismatch" : "not_sent",
			     sent ? "only part of the equaliser reached the MCU" : "the equaliser was not sent", NULL);
	}
	head(1);
	put_state(file, rec);
	fprintf(reply, ",\"sent\":[");
	for (i = 0; i < 3; i++)
		if (sent & (1 << i)) {
			fprintf(reply, "%s\"%x\"", listed++ ? "," : "", cmds[i]);
			bytes += i ? 39 : 23;
		}
	fprintf(reply, "],\"bytes\":%d,\"dryRun\":false}\n", bytes);
	return 0;
}

static int usage(void)
{
	fprintf(stderr, "usage: openp2000-dsp [--file PATH] [--only gains|all]\n"
			"       openp2000-dsp --send [--file PATH] [--only gains|all] [--tty PATH] [--gate-file PATH]\n"
			"                   [--enable-file PATH] [--lock-file PATH]\n"
			"       openp2000-dsp --json get|set|save|reset [--apply] [--dry-run]\n");
	return 2;
}

int main(int argc, char **argv)
{
	struct band b[BANDS], mcu[BANDS];
	unsigned char f[3][48];
	size_t fl[3];
	char preset[PRESET_MAX + 1], rec[PATH_MAX];
	const char *tty = NULL, *gate = NULL, *file = STATE_VAR, *enable = ENABLE_FILE, *lock = LOCK_FILE;
	const char *cmd = NULL;
	int send = 0, gains_only = 0, r, fd, rc, n, loaded, i, known, sent;
	int json = 0, apply = 0, save = 0, dry = 0;

	/* The UI runs outside the Debian root and passes the root's paths in its
	 * environment (p2000-autostart); the flags below still win. */
	if (getenv("OPENP2000_DSP_ENABLE") && *getenv("OPENP2000_DSP_ENABLE"))
		enable = getenv("OPENP2000_DSP_ENABLE");
	if (getenv("OPENP2000_DSP_FILE") && *getenv("OPENP2000_DSP_FILE"))
		file = getenv("OPENP2000_DSP_FILE");
	for (r = 1; r < argc; r++)
		json |= !strcmp(argv[r], "--json");
	for (r = 1; r < argc; r++) {
		if (!strcmp(argv[r], "--json"))
			;
		else if (json && !strcmp(argv[r], "--apply"))
			apply = 1;
		else if (json && !strcmp(argv[r], "--save"))
			save = 1;
		else if (json && !cmd && *argv[r] != '-')
			cmd = argv[r];
		else if (!strcmp(argv[r], "--send"))
			send = 1;
		else if (!strcmp(argv[r], "--dry-run") || !strcmp(argv[r], "-n"))
			;
		else if (!strcmp(argv[r], "--file") && r + 1 < argc)
			file = argv[++r];
		else if (!strcmp(argv[r], "--only") && r + 1 < argc) {
			r++;
			if (!strcmp(argv[r], "gains"))
				gains_only = 1;
			else if (strcmp(argv[r], "all"))
				return usage();
		} else if (!strcmp(argv[r], "--tty") && r + 1 < argc)
			tty = argv[++r];
		else if (!strcmp(argv[r], "--gate-file") && r + 1 < argc)
			gate = argv[++r];
		else if (!strcmp(argv[r], "--enable-file") && r + 1 < argc)
			enable = argv[++r];
		else if (!strcmp(argv[r], "--lock-file") && r + 1 < argc)
			lock = argv[++r];
		else
			return usage();
	}
	for (r = 1; r < argc; r++)	/* --dry-run wins wherever it appears */
		if (!strcmp(argv[r], "--dry-run") || !strcmp(argv[r], "-n"))
			send = 0, dry = 1;
	if (!self_check()) {
		fprintf(stderr, "openp2000-dsp: built frames differ from the documented bytes\n");
		return 1;
	}
	if (json) {
		if (send || gains_only)
			return usage();
		return json_main(cmd, apply, save, dry, file, enable, lock, tty, gate);
	}
	loaded = load(file, b, preset);
	if (loaded) {
		printf("equalizer file %s: %s; nothing to send\n", file, loaded == -2 ? "absent" : "invalid");
		return loaded == -2 ? 0 : 5;
	}
	n = gains_only ? 1 : 3;
	for (i = 0; i < n; i++) {
		fl[i] = build(b, cmds[i], f[i]);
		printf("11/%02x:", cmds[i]);
		for (r = 0; r < (int)fl[i]; r++)
			printf(" %02x", f[i][r]);
		printf("\n");
	}
	if (!send) {
		printf("dry run: nothing opened or sent (--send to write it)\n");
		return 0;
	}
	if (access(enable, F_OK) != 0) {
		printf("sending is off: no %s; nothing opened or sent\n", enable);
		return 8;
	}

	rc = find_port(&tty, &gate);
	if (!rc)
		rc = lock_tx(lock);
	if (rc)
		return rc;

	/* under the lock: the web page may have written the file or the MCU since */
	loaded = load(file, b, preset);
	if (loaded)
		return loaded == -2 ? 0 : 5;
	snprintf(rec, sizeof rec, "%s.sent", file);
	known = record(rec, mcu, NULL);
	if (gains_only && (known == -1 || (!known && differs(mcu, b)))) {
		printf("also 11/70, 11/71: the MCU was last sent other frequencies or Q\n");
		gains_only = 0;
	}
	fd = open_port(tty);
	if (fd < 0)
		return 1;
	rc = send_eq(fd, gate, tty, b, gains_only ? 1 : 7, rec, preset, &sent);
	if (rc)
		return rc;
	close(fd);
	return 0;
}
