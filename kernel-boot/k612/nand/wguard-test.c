// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Yoni Gozman
/*
 * Host test of ark_nand_ro.c's write guard and OOB assembly: the block
 * between ARK-WGUARD-BEGIN and ARK-WGUARD-END is extracted from the driver
 * source unchanged (statefs-test.sh) and included here.
 *
 *   wguard-test selftest     guard checks, prints "ok ..."/"FAIL ...", exit 1 on any failure
 *   wguard-test oob          stdin: records of 64 bytes OOB + 2 x 16 bytes encoder
 *                            output; stdout: the 64 OOB bytes the driver programs
 *
 * The driver side that is NOT in the block is mirrored in cmd_ctrl() below
 * (the ark_nfc_cmd_ctrl / ark_nfc_release logic, without registers), and
 * nand_command_lp() mirrors the 6.12 core's legacy command function
 * (drivers/mtd/nand/raw/nand_legacy.c:389-431) for the calls the core makes.
 */
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "wguard.inc"

static int fails, oks;

static void check(bool ok, const char *what)
{
	printf("%s %s\n", ok ? "ok" : "FAIL", what);
	if (ok)
		oks++;
	else
		fails++;
}

/* ---- a model of the controller latch: what reaches the chip ---- */
static unsigned char bus[64];	/* 'C'/'A'/'D' + value */
static unsigned int nbus, ndata;
static bool op_refused;

static void emit(char kind, unsigned int v)
{
	if (nbus + 2 <= sizeof(bus)) {
		bus[nbus++] = kind;
		bus[nbus++] = v;
	}
}

static struct ark_wguard g;
static bool latch_cle, latch_on, cmd_blocked;

#define CTRL_CHANGE 0x80
#define CLE 0x02
#define ALE 0x04
#define NONE (-1)

/* ark_nfc_cmd_ctrl without registers */
static void cmd_ctrl(int dat, unsigned int ctrl)
{
	int act;

	if (ctrl & CTRL_CHANGE) {
		if (ctrl & CLE) {
			latch_on = true;
			latch_cle = true;
		} else if (ctrl & ALE) {
			latch_on = true;
			latch_cle = false;
		} else {
			if (g.pending) {
				unsigned char cmd = ark_wg_release(&g);
				unsigned int i;

				if (!cmd) {
					op_refused = true;
				} else {
					emit('C', cmd);
					for (i = 0; i < g.naddr; i++)
						emit('A', g.addr[i]);
				}
			}
			latch_on = false;
		}
	}
	if (dat == NONE)
		return;
	if (!latch_on)
		return;
	if (latch_cle) {
		if (dat == ARK_WG_SEQIN || dat == ARK_WG_ERASE1)
			op_refused = false;
		act = ark_wg_cmd(&g, dat);
		cmd_blocked = act == ARK_WG_DROP;
		if (act == ARK_WG_DROP) {
			op_refused = true;
			return;
		}
		if (act == ARK_WG_HOLD)
			return;
		emit('C', dat);
	} else {
		act = ark_wg_addr(&g, dat, cmd_blocked);
		if (act != ARK_WG_SEND)
			return;
		emit('A', dat);
	}
}

/* nand_command_lp for 8-bit opcodes on a 2-row-cycle large-page chip */
static void nand_command_lp(unsigned int command, int column, int page)
{
	if (command == 0x50) {	/* READOOB */
		column += 2048;
		command = 0x00;
	}
	cmd_ctrl(command, CLE | CTRL_CHANGE);
	if (column != -1 || page != -1) {
		unsigned int ctrl = CTRL_CHANGE | ALE;

		if (column != -1) {
			cmd_ctrl(column & 0xff, ctrl);
			ctrl &= ~CTRL_CHANGE;
			if (command != 0x90 && command != 0xee)
				cmd_ctrl((column >> 8) & 0xff, ctrl);
		}
		if (page != -1) {
			cmd_ctrl(page & 0xff, ctrl);
			cmd_ctrl((page >> 8) & 0xff, ALE);
			if (g.row_cycles == 3)
				cmd_ctrl((page >> 16) & 0xff, ALE);
		}
	}
	cmd_ctrl(NONE, CTRL_CHANGE);
}

static bool data_out(unsigned int len)
{
	if (!ark_wg_data(&g, len)) {
		op_refused = true;
		return false;
	}
	ndata += len;
	return true;
}

static void reset_bus(void)
{
	nbus = 0;
	ndata = 0;
}

/* the core's program of one page at column col with len data bytes; returns the waitfunc verdict */
static bool program(int page, int col, unsigned int len)
{
	nand_command_lp(0x80, col, page);
	data_out(len);
	nand_command_lp(0x10, -1, -1);
	return !op_refused;
}

static bool erase(int page)
{
	nand_command_lp(0x60, -1, page);
	nand_command_lp(0xd0, -1, -1);
	return !op_refused;
}

static bool bus_has(char kind, unsigned int v)
{
	unsigned int i;

	for (i = 0; i + 1 < nbus; i += 2)
		if (bus[i] == kind && bus[i + 1] == v)
			return true;
	return false;
}

/* p2000-addon: the last 160 blocks of the stock rootfs range (0x5ba0000..0x6fa0000) */
#define ADDON_FIRST (0x5ba0000 / 2048)
#define ADDON_END (0x6fa0000 / 2048)

/* state: p2000-state switch; addon: p2000-addon switch (the range exists: rootfs split) */
static void init_guard2(bool state, bool addon)
{
	memset(&g, 0, sizeof(g));
	g.page_size = 2048;
	g.oob_size = 64;
	g.pages_per_block = 64;
	g.first_page = 0x7c60000 / 2048;
	g.end_page = 0x7f80000 / 2048;
	g.addon_first = ADDON_FIRST;
	g.addon_end = ADDON_END;
	g.row_cycles = 2;
	g.enabled = state;
	g.addon_enabled = addon;
	op_refused = false;
	cmd_blocked = false;
	latch_on = false;
}

static void init_guard(bool enabled)
{
	init_guard2(enabled, false);
}

/*
 * Exhaustive: for the given switches, a program of every page and an erase of
 * every block reaches the chip exactly inside the switched-on areas.
 */
static void exhaustive(bool state, bool addon, const char *what)
{
	const int first = 0x7c60000 / 2048, end = 0x7f80000 / 2048;
	int p, b, pin = 0, pwrong = 0, bin = 0, bwrong = 0, want_p = 0, want_b = 0;
	char msg[240];

	for (p = 0; p < 65536; p++) {
		bool in = (state && p >= first && p < end) || (addon && p >= ADDON_FIRST && p < ADDON_END);

		want_p += in;
		init_guard2(state, addon);
		reset_bus();
		if (program(p, 0, 2112) != in || (in ? !bus_has('C', 0x10) : nbus != 0))
			pwrong++;
		else if (in)
			pin++;
	}
	for (b = 0; b < 1024; b++) {
		bool in = (state && b * 64 >= first && b * 64 < end) ||
			  (addon && b * 64 >= ADDON_FIRST && b * 64 < ADDON_END);

		want_b += in;
		init_guard2(state, addon);
		reset_bus();
		if (erase(b * 64) != in || (in ? !bus_has('C', 0xd0) : nbus != 0))
			bwrong++;
		else if (in)
			bin++;
	}
	snprintf(msg, sizeof(msg), "%s: all 65536 pages / 1024 blocks: program reaches the chip for exactly %d pages, erase for exactly %d blocks (%d/%d wrong)",
		 what, want_p, want_b, pwrong, bwrong);
	check(pwrong == 0 && bwrong == 0 && pin == want_p && bin == want_b, msg);
}

/* The p2000-addon area and its own switch. */
static void addon_tests(void)
{
	const int first = 0x7c60000 / 2048, root_last = ADDON_FIRST - 1;

	check(ADDON_END - ADDON_FIRST == 160 * 64 && ADDON_FIRST == (0x5a0000 + 688 * 0x20000) / 2048 &&
	      ADDON_END == 0x6fa0000 / 2048, "p2000-addon = the last 160 of rootfs's 848 blocks, ending where userdata (mtd7) starts");
	exhaustive(false, false, "both switches off");
	exhaustive(true, false, "state_write only");
	exhaustive(false, true, "addon_write only");
	exhaustive(true, true, "both switches on");
	/* boundaries with addon_write alone */
	init_guard2(false, true);
	reset_bus();
	check(!program(root_last, 0, 2112) && nbus == 0, "addon_write: program of the last page of the split rootfs (mtd6): refused");
	reset_bus();
	check(!erase(root_last - 63) && nbus == 0, "addon_write: erase of the last block of the split rootfs: refused");
	reset_bus();
	check(program(ADDON_FIRST, 0, 2112) && bus_has('C', 0x10), "addon_write: program of the first p2000-addon page passes");
	reset_bus();
	check(program(ADDON_END - 1, 2048, 64) && bus_has('C', 0x10), "addon_write: OOB program of the last p2000-addon page passes");
	reset_bus();
	check(erase(ADDON_END - 64) && bus_has('C', 0xd0), "addon_write: erase of the last p2000-addon block passes");
	reset_bus();
	check(!program(ADDON_END, 0, 2112) && nbus == 0, "addon_write: program of the first userdata (mtd7) page: refused");
	reset_bus();
	check(!erase(ADDON_END) && nbus == 0, "addon_write: erase of the first userdata block: refused");
	reset_bus();
	check(!program(first, 0, 2112) && nbus == 0, "addon_write: program of the first p2000-state page (its switch off): refused");
	reset_bus();
	check(!erase(first) && nbus == 0, "addon_write: erase of the first p2000-state block (its switch off): refused");
	/* state_write alone does not open the addon */
	init_guard2(true, false);
	reset_bus();
	check(!program(ADDON_FIRST, 0, 2112) && nbus == 0, "state_write: program of the first p2000-addon page (its switch off): refused");
	reset_bus();
	check(!erase(ADDON_FIRST) && nbus == 0, "state_write: erase of the first p2000-addon block: refused");
	/* no split: the addon range is empty even with its switch on */
	init_guard2(false, true);
	g.addon_first = g.addon_end = 0;
	reset_bus();
	check(!program(ADDON_FIRST, 0, 2112) && !program(0, 0, 2112) && nbus == 0,
	      "no split (empty addon range): addon_write opens nothing, page 0 included");
	/* a switch going off between a checked command and its confirm */
	init_guard2(true, true);
	reset_bus();
	nand_command_lp(0x80, 0, ADDON_FIRST);
	data_out(2048);
	g.addon_enabled = false;	/* state_write still on */
	check(!data_out(64), "addon_write off after SEQIN in p2000-addon: further data refused (state_write on does not count)");
	nand_command_lp(0x10, -1, -1);
	check(!bus_has('C', 0x10), "... and its PAGEPROG is not sent");
	init_guard2(true, true);
	reset_bus();
	nand_command_lp(0x60, -1, ADDON_FIRST);
	g.addon_enabled = false;
	nand_command_lp(0xd0, -1, -1);
	check(!bus_has('C', 0xd0) && bus_has('C', 0x60), "addon_write off between ERASE1 and ERASE2 in p2000-addon: ERASE2 not sent");
	init_guard2(true, true);
	reset_bus();
	nand_command_lp(0x60, -1, first);
	g.enabled = false;	/* addon still on */
	nand_command_lp(0xd0, -1, -1);
	check(!bus_has('C', 0xd0), "state_write off between ERASE1 and ERASE2 in p2000-state: ERASE2 not sent (addon_write on does not count)");
}

static int selftest(void)
{
	const int first = 0x7c60000 / 2048, end = 0x7f80000 / 2048;
	char msg[200];
	int p, inside_ok = 0, outside_sent = 0, b, eb_ok = 0, eb_bad = 0;

	init_guard(true);
	/* reads pass unchanged */
	reset_bus();
	nand_command_lp(0x00, 0, 1234);
	nand_command_lp(0x30, -1, -1);
	check(nbus == 2 * 6 && bus_has('C', 0x00) && bus_has('C', 0x30) && bus_has('A', 1234 & 0xff),
	      "READ0 + 4 address cycles + READSTART reach the chip unchanged (any page)");
	reset_bus();
	nand_command_lp(0x70, -1, -1);
	nand_command_lp(0xff, -1, -1);
	nand_command_lp(0x90, 0x00, -1);
	check(nbus == 2 * 4 && !op_refused, "STATUS, RESET, READID pass");

	/* a page program inside p2000-state */
	reset_bus();
	check(program(first, 0, 2112) && nbus == 2 * 6 && bus[0] == 'C' && bus[1] == 0x80 &&
	      bus[9] == ((first >> 8) & 0xff) && bus[7] == (first & 0xff) && bus_has('C', 0x10) && ndata == 2112,
	      "program of the first p2000-state page: SEQIN, 2+2 address cycles, 2112 bytes, PAGEPROG");
	reset_bus();
	check(program(end - 1, 0, 2112) && bus_has('C', 0x10), "program of the last p2000-state page passes");
	reset_bus();
	check(program(first + 5, 2048, 64) && bus_has('C', 0x10) && ndata == 64,
	      "OOB program (column 2048, 64 bytes) inside p2000-state passes");
	/* outside */
	reset_bus();
	check(!program(first - 1, 0, 2112) && nbus == 0 && ndata == 0,
	      "program of the page before p2000-state (Unicode): nothing reaches the chip, fails");
	reset_bus();
	check(!program(end, 0, 2112) && nbus == 0 && ndata == 0,
	      "program of the first stock-bbt page: nothing reaches the chip, fails");
	reset_bus();
	check(!program(0x5a0000 / 2048, 0, 2112) && nbus == 0, "program in rootfs (mtd6): refused");
	reset_bus();
	check(!program(0x6fa0000 / 2048 + 7, 0, 2112) && nbus == 0, "program in userdata (mtd7): refused");
	reset_bus();
	check(!program(0, 0, 2112) && nbus == 0, "program of page 0 (S-Loader): refused");
	reset_bus();
	check(!program(first, 1024, 64) && nbus == 0, "program at column 1024 (not 0 or 2048): refused");
	reset_bus();
	check(!program(first, 2048, 68) && !bus_has('C', 0x10) && ndata == 0,
	      "OOB program of 68 bytes: data refused, no PAGEPROG");
	reset_bus();
	check(!program(first, 0, 2116) && !bus_has('C', 0x10) && ndata == 0,
	      "2116 bytes after SEQIN: data refused, no PAGEPROG");
	reset_bus();
	nand_command_lp(0x80, 0, first);
	check(!data_out(1022) && ndata == 0, "data out of a length that is not whole words: refused");
	nand_command_lp(0x10, -1, -1);
	check(!bus_has('C', 0x10), "... and its PAGEPROG is not sent");
	/* sequence */
	reset_bus();
	nand_command_lp(0x10, -1, -1);
	check(nbus == 0 && op_refused, "PAGEPROG without SEQIN: refused");
	reset_bus();
	nand_command_lp(0x80, 0, first);
	nand_command_lp(0x10, -1, -1);
	check(!bus_has('C', 0x10), "PAGEPROG right after SEQIN with no data: refused");
	reset_bus();
	nand_command_lp(0x80, 0, first);
	data_out(2112);
	nand_command_lp(0x00, 0, first);
	nand_command_lp(0x10, -1, -1);
	check(!bus_has('C', 0x10), "a read command between SEQIN and PAGEPROG closes the program");
	reset_bus();
	nand_command_lp(0xd0, -1, -1);
	check(nbus == 0, "ERASE2 without ERASE1: refused");
	reset_bus();
	nand_command_lp(0x80, 0, first);
	data_out(2112);
	nand_command_lp(0xd0, -1, -1);
	check(!bus_has('C', 0xd0), "ERASE2 after SEQIN: refused");
	reset_bus();
	check(!(nand_command_lp(0x85, 0, -1), 0) && nbus == 0, "RNDIN (0x85): refused");
	reset_bus();
	nand_command_lp(0xef, 0x01, -1);
	check(nbus == 0, "SET FEATURES (0xef) and its address: refused");
	/* erase */
	reset_bus();
	check(erase(first) && nbus == 2 * 4 && bus[1] == 0x60 && bus_has('C', 0xd0),
	      "erase of the first p2000-state block: ERASE1, 2 row cycles, ERASE2");
	reset_bus();
	check(!erase(first + 1) && nbus == 0, "erase with a row that is not a block start: refused");
	reset_bus();
	check(!erase(end) && nbus == 0, "erase of the first stock-bbt block: refused");
	reset_bus();
	check(!erase(first - 64) && nbus == 0, "erase of the last Unicode block: refused");
	/* exhaustive: every page of the chip, every block */
	for (p = 0; p < 65536; p++) {
		bool in = p >= first && p < end;

		init_guard(true);
		reset_bus();
		if (program(p, 0, 2112) != in || (in ? !bus_has('C', 0x10) : nbus != 0))
			outside_sent++;
		else if (in)
			inside_ok++;
	}
	snprintf(msg, sizeof(msg), "all 65536 pages: program reaches the chip for exactly the %d p2000-state pages (%d wrong)",
		 end - first, outside_sent);
	check(outside_sent == 0 && inside_ok == end - first, msg);
	for (b = 0; b < 1024; b++) {
		bool in = b * 64 >= first && b * 64 < end;

		init_guard(true);
		reset_bus();
		if (erase(b * 64) == in && (in ? bus_has('C', 0xd0) : nbus == 0))
			eb_ok++;
		else
			eb_bad++;
	}
	snprintf(msg, sizeof(msg), "all 1024 blocks: erase reaches the chip for exactly the 25 p2000-state blocks (%d wrong)", eb_bad);
	check(eb_bad == 0 && eb_ok == 1024, msg);
	/* a 3-row-cycle address on this chip */
	init_guard(true);
	reset_bus();
	cmd_ctrl(0x60, CLE | CTRL_CHANGE);
	cmd_ctrl(first & 0xff, ALE | CTRL_CHANGE);
	cmd_ctrl(first >> 8, ALE);
	cmd_ctrl(0, ALE);
	cmd_ctrl(NONE, CTRL_CHANGE);
	check(nbus == 0 && op_refused, "ERASE1 with 3 row cycles on a 2-cycle chip: refused");
	reset_bus();
	cmd_ctrl(0x80, CLE | CTRL_CHANGE);
	for (b = 0; b < 7; b++)
		cmd_ctrl(0, b ? ALE : ALE | CTRL_CHANGE);
	cmd_ctrl(NONE, CTRL_CHANGE);
	check(nbus == 0, "SEQIN with 7 address bytes: refused");
	/* read-only mode */
	init_guard(false);
	reset_bus();
	check(!program(first, 0, 2112) && nbus == 0 && ndata == 0, "state_rw=0: program inside p2000-state refused");
	reset_bus();
	check(!erase(first) && nbus == 0, "state_rw=0: erase refused");
	reset_bus();
	nand_command_lp(0x00, 0, first);
	nand_command_lp(0x30, -1, -1);
	check(nbus == 12, "state_rw=0: reads unchanged");
	/* switched off after a held command */
	init_guard(true);
	reset_bus();
	cmd_ctrl(0x80, CLE | CTRL_CHANGE);
	cmd_ctrl(0, ALE | CTRL_CHANGE);
	cmd_ctrl(0, ALE);
	cmd_ctrl(first & 0xff, ALE);
	cmd_ctrl(first >> 8, ALE);
	g.enabled = false;
	cmd_ctrl(NONE, CTRL_CHANGE);
	check(nbus == 0, "writing switched off between SEQIN and the end of its address: nothing sent");
	/* OOB assembly */
	{
		unsigned char oob[64], code[2][16];
		int i, okb = 1;

		memset(oob, 0xff, sizeof(oob));
		oob[0] = 0x00;
		oob[40] = 0x5a;
		for (i = 0; i < 16; i++) {
			code[0][i] = 0x10 + i;
			code[1][i] = 0x40 + i;
		}
		ark_wg_oob_ecc(oob, (const unsigned char (*)[16])code);
		for (i = 0; i < 64; i++) {
			int want = i == 0 ? 0x00 : i == 40 ? 0x5a : i >= 3 && i < 16 ? 0x10 + i - 3 :
				   i >= 16 && i < 29 ? 0x40 + i - 16 : 0xff;
			if (oob[i] != want)
				okb = 0;
		}
		check(okb, "OOB: codes at 3..15 and 16..28, 29..31 ff, bytes 0..2 and 32..63 from the caller");
	}
	addon_tests();
	printf("%d ok, %d failed\n", oks, fails);
	return fails ? 1 : 0;
}

static int oob_filter(void)
{
	unsigned char rec[64 + 32];
	size_t n;

	while ((n = fread(rec, 1, sizeof(rec), stdin)) == sizeof(rec)) {
		ark_wg_oob_ecc(rec, (const unsigned char (*)[16])(rec + 64));
		fwrite(rec, 1, 64, stdout);
	}
	return n ? 1 : 0;
}

int main(int argc, char **argv)
{
	if (argc == 2 && !strcmp(argv[1], "selftest"))
		return selftest();
	if (argc == 2 && !strcmp(argv[1], "oob"))
		return oob_filter();
	fprintf(stderr, "usage: wguard-test selftest|oob\n");
	return 2;
}
