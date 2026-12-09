/* openp2000-webui: the DSP/EQ backend (openp2000-dsp, research/dsp-eq section
 * 2.3; mock/openp2000-dsp on the host) and the test-signal helper are external
 * commands with a JSON interface: "CMD --json ARGS", one JSON object on
 * stdout. This file only runs them with fixed, server-built arguments, a
 * bounded stdin, a deadline and a 32 KiB output cap. Arguments never come
 * from the request verbatim. SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
#include "status.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#define DSP_DEADLINE_S 6.0	/* openp2000-dsp: lock wait 2 s + rate sleep + 3 frames */
#define DSP_OUT_CAP (32 * 1024)

const char *g_dsp_cmd = "/run/p2000-modules/bin/openp2000-dsp";
const char *g_tone_cmd = "/newroot/usr/lib/openp2000/openp2000-testsignal";

int dsp_run(struct sb *o, const char *cmd, const char *const *args, const char *in, size_t in_len)
{
	char *argv[12];
	int n = 0;
	argv[n++] = (char *)cmd;
	argv[n++] = (char *)"--json";
	for (int i = 0; args[i] && n < 11; i++) argv[n++] = (char *)args[i];
	argv[n] = NULL;
	int pin[2], pout[2];
	if (pipe(pin)) return 500;
	if (pipe(pout)) { close(pin[0]); close(pin[1]); return 500; }
	pid_t pid = fork();
	if (pid < 0) { close(pin[0]); close(pin[1]); close(pout[0]); close(pout[1]); return 500; }
	if (pid == 0) {
		dup2(pin[0], 0);
		dup2(pout[1], 1);
		int nul = open("/dev/null", O_WRONLY);
		if (nul >= 0) dup2(nul, 2);
		for (int fd = 3; fd < 64; fd++) close(fd);
		execv(argv[0], argv);
		_exit(127);
	}
	close(pin[0]);
	close(pout[1]);
	if (in && in_len) {
		/* small (<= 8 KiB body): fits the pipe buffer, no deadlock */
		ssize_t w = write(pin[1], in, in_len);
		(void)w;
	}
	close(pin[1]);
	fcntl(pout[0], F_SETFL, O_NONBLOCK);
	struct sb out;
	sb_init(&out);
	double deadline = mono_now() + DSP_DEADLINE_S;
	int timed_out = 0;
	for (;;) {
		int ms = (int)((deadline - mono_now()) * 1000);
		if (ms <= 0) { timed_out = 1; break; }
		struct pollfd p = { pout[0], POLLIN, 0 };
		int r = poll(&p, 1, ms);
		if (r < 0 && errno == EINTR) continue;
		if (r <= 0) { timed_out = 1; break; }
		char buf[4096];
		ssize_t got = read(pout[0], buf, sizeof buf);
		if (got < 0 && (errno == EAGAIN || errno == EINTR)) continue;
		if (got <= 0) break;
		if (out.len + got > DSP_OUT_CAP) { timed_out = 2; break; }
		sb_putn(&out, buf, got);
	}
	close(pout[0]);
	if (timed_out) kill(pid, SIGKILL);
	int st = 0;
	while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
	int rc = 0;
	if (timed_out == 1) rc = 504;
	else if (timed_out == 2) rc = 502;
	else if (!WIFEXITED(st) || WEXITSTATUS(st) == 127) rc = 503;	/* backend missing or crashed */
	else if (!out.s || !json_is_object(out.s, out.len)) rc = 502;
	if (rc == 0) {
		sb_putn(o, out.s, out.len);
		/* openp2000-dsp exit codes: 2 refused input, 3 no transmit gate,
		 * 6 busy/rate limited, 8 not enabled, others failed; its JSON says why */
		switch (WEXITSTATUS(st)) {
		case 0: break;
		case 2: rc = 400; break;
		case 3: rc = 501; break;
		case 6: rc = 429; break;
		case 8: rc = 403; break;
		default: rc = 500; break;
		}
	}
	sb_free(&out);
	return rc;
}
