// SPDX-License-Identifier: GPL-2.0
// Copyright (C) 2026 Yoni Gozman
/*
 * bd37033ctl - talk to a ROHM BD37033 sound processor through /dev/i2c-N.
 *
 * The BD37033 is write-only over I2C: one write is the chip address, a
 * "select address" (register) byte and data. Every command prints exactly
 * the bytes it will send, one transaction per line, before sending them;
 * with -n (--dry-run) it prints and sends nothing (the device is not even
 * opened). No retries unless -r is given (stock retried 5 times).
 *
 * Sequences and value mappings (research/audio-port.md, "BD37033"):
 *
 *   init        the stock 3.4 kernel driver's start-up, recovered from the
 *               unit's own kernel Image (bd37033_init 0x80318a1c, then
 *               bd37033_set_default 0x803187d0, every module parameter -1 as
 *               stock): a 20-byte write at select address 0x01 (relies on
 *               the chip's auto-increment through its register list), input
 *               D (3) under mute, loudness f0 800 Hz, master volume 0x94
 *               (-20 dB), input gain 0, front-left fader 0x71 (+15 dB; the
 *               other faders stay 0xFF = off), unmute. 9 transactions.
 *   init-msn    the stock userspace's start-up (libMsnSound.so
 *               Sound_BD37033::bd37033_init 0x9950): one 20-byte write at
 *               0x01. On this unit (MsnProductInfo.ini SoundType=5) the
 *               stock userspace never runs it; listed for completeness.
 *   volume DB   master volume (0x20): 0x80 - DB for -79..+15 dB, 0xFF for
 *               "off" (vendor driver mapping and clamps).
 *   fader CH DB faders 0x28 fl, 0x29 fr, 0x2a rl, 0x2b rr, 0x2c sub, same
 *               scale as the volume.
 *   mute on|off register 0x06 bit 7; bits 4:0 are the input gain, which the
 *               chip cannot report: -g GAIN gives it (default 0, stock).
 *   input NAME [muted|unmuted]
 *               input selector 0x05 as stock does it: mute, select, then
 *               leave muted (default) or unmute. NAME: a b c d e1 e2
 *               d-diff e-diff short (stock codes 0 1 2 3 10 11 6 8 9).
 *   raw REG BYTE...  one write of the given bytes at select address REG.
 *   probe       a zero-length write to the address (ACK or not). Needs
 *               --allow-probe: it is a bus transaction like any other.
 *
 * Options come before the command (so "volume -20" works).
 * Default bus /dev/i2c-2 and address 0x40 (the stock userspace's address;
 * the stock kernel client used 0x41). Exit status: 0 if every transaction
 * was acknowledged (or dry run), 1 on a failed transaction, 2 on bad usage.
 *
 * Build: static armhf, kernel-boot/k612/inner.sh (output tools/bd37033ctl).
 */
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <linux/i2c.h>
#include <linux/i2c-dev.h>

#define MAXLEN 32

static const char *dev_path = "/dev/i2c-2";
static unsigned int addr = 0x40;
static int dry_run;
static int retries;
static int fd = -1;
static int failures;

static void usage(FILE *f)
{
	fprintf(f,
		"usage: bd37033ctl [-d /dev/i2c-N] [-a ADDR] [-n] [-r RETRIES] [-g GAIN] COMMAND\n"
		"  init | init-msn | volume DB|off | fader fl|fr|rl|rr|sub DB|off\n"
		"  mute on|off | input a|b|c|d|e1|e2|d-diff|e-diff|short [muted|unmuted]\n"
		"  raw REG BYTE... | probe --allow-probe\n"
		"  -n, --dry-run   print the bytes, open nothing, send nothing\n");
}

static void die_usage(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	fprintf(stderr, "bd37033ctl: ");
	vfprintf(stderr, fmt, ap);
	fprintf(stderr, "\n");
	va_end(ap);
	usage(stderr);
	exit(2);
}

static int bus_open(void)
{
	if (dry_run || fd >= 0)
		return 0;
	fd = open(dev_path, O_RDWR);
	if (fd < 0) {
		fprintf(stderr, "bd37033ctl: %s: %s\n", dev_path, strerror(errno));
		exit(1);
	}
	return 0;
}

/* One write transaction (as stock i2c_transfer of one message). */
static void xfer(const uint8_t *buf, unsigned int len, const char *what)
{
	struct i2c_msg msg;
	struct i2c_rdwr_ioctl_data data;
	unsigned int i;
	int try, ret = -1;

	printf("write 0x%02x:", addr);
	for (i = 0; i < len; i++)
		printf(" %02x", buf[i]);
	printf("%s   # %s\n", len ? "" : " (zero length)", what);
	fflush(stdout);
	if (dry_run)
		return;

	bus_open();
	msg.addr = addr;
	msg.flags = 0;
	msg.len = len;
	msg.buf = (uint8_t *)buf;
	data.msgs = &msg;
	data.nmsgs = 1;
	for (try = 0; try <= retries; try++) {
		ret = ioctl(fd, I2C_RDWR, &data);
		if (ret == 1)
			break;
	}
	if (ret == 1) {
		printf("  ack\n");
	} else {
		printf("  FAILED: %s\n", strerror(errno));
		failures++;
	}
}

static void write_reg(uint8_t reg, const uint8_t *val, unsigned int n, const char *what)
{
	uint8_t buf[MAXLEN + 1];

	buf[0] = reg;
	memcpy(buf + 1, val, n);
	xfer(buf, n + 1, what);
}

static void write1(uint8_t reg, uint8_t val, const char *what)
{
	write_reg(reg, &val, 1, what);
}

static long parse_num(const char *s, long lo, long hi, const char *what)
{
	char *end;
	long v;

	errno = 0;
	v = strtol(s, &end, 0);
	if (errno || *s == 0 || *end != 0 || v < lo || v > hi)
		die_usage("bad %s '%s' (%ld..%ld)", what, s, lo, hi);
	return v;
}

/* Master volume and fader scale: 0x80 = 0 dB, 1 dB steps, 0xFF = off */
static uint8_t db_to_byte(const char *s)
{
	if (!strcmp(s, "off"))
		return 0xff;
	return (uint8_t)(0x80 - parse_num(s, -79, 15, "dB value"));
}

static const struct {
	const char *name;
	uint8_t code;
} inputs[] = {
	{ "a", 0x00 }, { "b", 0x01 }, { "c", 0x02 }, { "d", 0x03 },
	{ "e1", 0x0a }, { "e2", 0x0b }, { "d-diff", 0x06 }, { "e-diff", 0x08 },
	{ "short", 0x09 },
};

static void cmd_init(void)
{
	/*
	 * bd37033_init: the 20-byte select_data table written at 0x01:
	 * initial setup A4, LPF 00, mixing 00, input 00, input gain 80 (mute),
	 * volume FF, faders 28..2C FF, mixing 30 FF, bass/middle/treble setup
	 * 00 00 00, gains 80 80 80, loudness 00, system reset 81.
	 */
	static const uint8_t table[20] = {
		0xa4, 0x00, 0x00, 0x00, 0x80, 0xff, 0xff, 0xff, 0xff, 0xff,
		0xff, 0xff, 0x00, 0x00, 0x00, 0x80, 0x80, 0x80, 0x00, 0x81,
	};

	write_reg(0x01, table, sizeof(table), "stock bd37033_init: register table from 0x01 (auto-increment)");
	/* bd37033_set_default with every module parameter -1 */
	write1(0x06, 0x80, "select_input_channel(D): mute (input gain 0)");
	write1(0x05, 0x03, "select_input_channel(D): input selector = D single");
	write1(0x06, 0x80, "select_input_channel(D): restore previous mute state (muted)");
	write1(0x03, 0x08, "mixing_setup: loudness f0 = 1 (800 Hz)");
	write1(0x20, 0x94, "set_volume_gain(0x94): master volume -20 dB");
	write1(0x06, 0x80, "set_input_gain(0): input gain 0, still muted");
	write1(0x28, 0x71, "set_fader_mixing_gain(FL, 0) clamped to 0x71: front-left fader +15 dB");
	write1(0x06, 0x00, "set_mute(off): unmute");
}

static void cmd_init_msn(void)
{
	static const uint8_t table[20] = {
		0xa5, 0x03, 0x00, 0x00, 0x80, 0xff, 0xff, 0xff, 0xff, 0xff,
		0xff, 0xff, 0x00, 0x00, 0x00, 0x80, 0x80, 0x80, 0x00, 0x82,
	};

	write_reg(0x01, table, sizeof(table), "libMsnSound bd37033_init: register table from 0x01");
}

int main(int argc, char **argv)
{
	static const struct option opts[] = {
		{ "device", required_argument, NULL, 'd' },
		{ "address", required_argument, NULL, 'a' },
		{ "dry-run", no_argument, NULL, 'n' },
		{ "retries", required_argument, NULL, 'r' },
		{ "gain", required_argument, NULL, 'g' },
		{ "allow-probe", no_argument, NULL, 'P' },
		{ "help", no_argument, NULL, 'h' },
		{ NULL, 0, NULL, 0 },
	};
	int gain = 0, allow_probe = 0, c;
	const char *cmd;
	char what[96];

	while ((c = getopt_long(argc, argv, "+d:a:nr:g:h", opts, NULL)) != -1) {
		switch (c) {
		case 'd':
			dev_path = optarg;
			break;
		case 'a':
			addr = (unsigned int)parse_num(optarg, 0x03, 0x77, "address");
			break;
		case 'n':
			dry_run = 1;
			break;
		case 'r':
			retries = (int)parse_num(optarg, 0, 10, "retries");
			break;
		case 'g':
			gain = (int)parse_num(optarg, 0, 16, "input gain");
			break;
		case 'P':
			allow_probe = 1;
			break;
		case 'h':
			usage(stdout);
			return 0;
		default:
			usage(stderr);
			return 2;
		}
	}
	if (optind >= argc)
		die_usage("no command");
	cmd = argv[optind++];

	printf("# bd37033ctl %s on %s address 0x%02x%s\n", cmd, dev_path, addr,
	       dry_run ? " (dry run: nothing is sent)" : "");

	if (!strcmp(cmd, "init")) {
		cmd_init();
	} else if (!strcmp(cmd, "init-msn")) {
		cmd_init_msn();
	} else if (!strcmp(cmd, "volume") && argc - optind == 1) {
		uint8_t v = db_to_byte(argv[optind]);

		snprintf(what, sizeof(what), "master volume %s dB", argv[optind]);
		write1(0x20, v, what);
	} else if (!strcmp(cmd, "fader") && argc - optind == 2) {
		static const char *const ch[] = { "fl", "fr", "rl", "rr", "sub" };
		unsigned int i;

		for (i = 0; i < 5 && strcmp(argv[optind], ch[i]); i++)
			;
		if (i == 5)
			die_usage("unknown fader '%s'", argv[optind]);
		snprintf(what, sizeof(what), "fader %s %s dB", ch[i], argv[optind + 1]);
		write1(0x28 + i, db_to_byte(argv[optind + 1]), what);
	} else if (!strcmp(cmd, "mute") && argc - optind == 1 &&
		   (!strcmp(argv[optind], "on") || !strcmp(argv[optind], "off"))) {
		int on = !strcmp(argv[optind], "on");

		snprintf(what, sizeof(what), "%s (input gain %d)", on ? "mute" : "unmute", gain);
		write1(0x06, (on ? 0x80 : 0x00) | gain, what);
	} else if (!strcmp(cmd, "input") && (argc - optind == 1 || argc - optind == 2)) {
		const char *final = argc - optind == 2 ? argv[optind + 1] : "muted";
		unsigned int i;

		for (i = 0; i < sizeof(inputs) / sizeof(inputs[0]) && strcmp(argv[optind], inputs[i].name); i++)
			;
		if (i == sizeof(inputs) / sizeof(inputs[0]))
			die_usage("unknown input '%s'", argv[optind]);
		if (strcmp(final, "muted") && strcmp(final, "unmuted"))
			die_usage("final state must be muted or unmuted");
		write1(0x06, 0x80 | gain, "mute while switching input");
		snprintf(what, sizeof(what), "input selector = %s", inputs[i].name);
		write1(0x05, inputs[i].code, what);
		if (!strcmp(final, "unmuted"))
			write1(0x06, gain, "unmute");
		else
			printf("# left muted; 'mute off' to unmute\n");
	} else if (!strcmp(cmd, "raw") && argc - optind >= 2) {
		uint8_t val[MAXLEN];
		uint8_t reg = (uint8_t)parse_num(argv[optind], 0, 0xff, "register");
		int n = argc - optind - 1, i;

		if (n > MAXLEN)
			die_usage("at most %d data bytes", MAXLEN);
		for (i = 0; i < n; i++)
			val[i] = (uint8_t)parse_num(argv[optind + 1 + i], 0, 0xff, "byte");
		write_reg(reg, val, (unsigned int)n, "raw write");
	} else if (!strcmp(cmd, "probe")) {
		if (argc - optind == 1 && !strcmp(argv[optind], "--allow-probe"))
			allow_probe = 1;
		if (!allow_probe)
			die_usage("probe sends a zero-length write; add --allow-probe");
		xfer(NULL, 0, "probe: does the address acknowledge?");
	} else {
		die_usage("unknown command or wrong arguments: %s", cmd);
	}

	if (fd >= 0)
		close(fd);
	if (failures)
		printf("# %d transaction(s) failed\n", failures);
	return failures ? 1 : 0;
}
