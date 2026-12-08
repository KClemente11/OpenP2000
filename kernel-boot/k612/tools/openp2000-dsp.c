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
 * Exit: 0 done / printed; 1 not (all) sent; 2 usage; 3 port cannot transmit;
 * 4 gate report wrong; 5 state file invalid; 6 another sender holds the lock;
 * 8 sending is not enabled (no dsp-eq.enable).
 */
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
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

/* 0 ok; -1 invalid or unreadable; -2 absent. */
static int load(const char *path, struct band *b)
{
	char line[512];
	FILE *fp = fopen(path, "r");
	int have = 0, preset = 0, ln = 0;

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

static int usage(void)
{
	fprintf(stderr, "usage: openp2000-dsp [--file PATH] [--only gains|all]\n"
			"       openp2000-dsp --send [--file PATH] [--only gains|all] [--tty PATH] [--gate-file PATH]\n"
			"                   [--enable-file PATH] [--lock-file PATH]\n");
	return 2;
}

int main(int argc, char **argv)
{
	struct band b[BANDS];
	unsigned char f[3][48];
	size_t fl[3];
	static const int cmds[3] = { 0x51, 0x70, 0x71 };
	char found[64], gatebuf[PATH_MAX] = "";
	const char *tty = NULL, *gate = NULL, *file = STATE_VAR, *enable = ENABLE_FILE, *lock = LOCK_FILE;
	int send = 0, gains_only = 0, r, node, fd, lockfd, rc, n, loaded, i;
	struct termios tio;

	/* The UI runs outside the Debian root and passes the root's paths in its
	 * environment (p2000-autostart); the flags below still win. */
	if (getenv("OPENP2000_DSP_ENABLE") && *getenv("OPENP2000_DSP_ENABLE"))
		enable = getenv("OPENP2000_DSP_ENABLE");
	if (getenv("OPENP2000_DSP_FILE") && *getenv("OPENP2000_DSP_FILE"))
		file = getenv("OPENP2000_DSP_FILE");
	for (r = 1; r < argc; r++) {
		if (!strcmp(argv[r], "--send"))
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
			send = 0;
	if (!self_check()) {
		fprintf(stderr, "openp2000-dsp: built frames differ from the documented bytes\n");
		return 1;
	}
	loaded = load(file, b);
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

	if (!tty) {
		if (!find_mcu_tty(found, sizeof found)) {
			fprintf(stderr, "openp2000-dsp: no ttyAMA* at %s\n", MCU_UART_ADDR);
			return 1;
		}
		tty = found;
	}
	{
		const char *name = strrchr(tty, '/');

		name = name ? name + 1 : tty;
		if (!gate)
			snprintf(gatebuf, sizeof gatebuf, "/sys/class/tty/%s/" GATE_ATTR, name);
	}
	if (!gate && access(gatebuf, F_OK) == 0)
		gate = gatebuf;
	node = rx_only(tty);
	if (!gate && node != -1) {
		fprintf(stderr, "openp2000-dsp: %s has no usable transmit gate; nothing sent\n", tty);
		return 3;
	}

	lockfd = open(lock, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
	if (lockfd >= 0) {
		for (r = 0; flock(lockfd, LOCK_EX | LOCK_NB) && r < 40; r++)
			sleep_ms(50);
		if (r == 40) {
			fprintf(stderr, "openp2000-dsp: another sender holds %s; nothing sent\n", lock);
			return 6;
		}
	} else if (errno != ENOENT && errno != EROFS) {
		fprintf(stderr, "openp2000-dsp: %s: %s\n", lock, strerror(errno));
		return 1;
	}

	fd = open(tty, O_WRONLY | O_NOCTTY | O_NONBLOCK);
	if (fd < 0) {
		perror(tty);
		return 1;
	}
	if (tcgetattr(fd, &tio)) {
		perror("tcgetattr");
		return 1;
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
		return 1;
	}
	tcflow(fd, TCOON);

	for (i = 0; i < n; i++) {
		if (i)
			sleep_ms(FRAME_GAP_MS);
		rc = gate ? gate_session(fd, gate, f[i], fl[i]) :
			    ((write_frame(fd, f[i], fl[i]) || drain(fd)) ? 1 : 0);
		if (rc) {
			fprintf(stderr, "openp2000-dsp: 11/%02x not sent; stopping\n", cmds[i]);
			return rc;
		}
		printf("sent 11/%02x (%zu bytes) to %s\n", cmds[i], fl[i], tty);
	}
	close(fd);
	return 0;
}
