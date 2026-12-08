// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Yoni Gozman
/*
 * p2000-sshkey: the unit's own SSH host key, made on the unit (NAND-ROOT
 * install kernel, /bin/p2000-sshkey; research/ssh-access.md, docs/SSH.md
 * "Settings SSH access"). Static ARM binary built with the kernel's nolibc
 * and the vendored Monocypher (Ed25519), like ota/p2000-ota.c.
 *
 *   p2000-sshkey gen FILE    32 bytes from /dev/random (the kernel RNG; on
 *                            6.12 it blocks until the CRNG is initialised),
 *                            the Ed25519 key pair from them, written as a
 *                            Dropbear host key file (the 83-byte format of
 *                            Dropbear's buf_put_ed25519_priv_key: string
 *                            "ssh-ed25519", uint32 64, seed, public key) to
 *                            FILE, which must not exist (O_EXCL, mode 0600,
 *                            fsync). Prints nothing.
 *   p2000-sshkey check FILE  FILE is such a key and its public half belongs
 *                            to its seed (a damaged file is refused).
 *
 * Exit: 0 ok, 1 error, 2 usage, 3 FILE is not a valid key (check).
 * The private half is never printed; the caller (/bin/p2000-ssh) computes
 * the fingerprint from the public half only. Never put a key made here in
 * an image: it is per unit, in the flash state.
 */
#ifndef P2000_NOLIBC
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#endif
#include "monocypher/monocypher.h"
#include "monocypher/monocypher-ed25519.h"

#define KEY_LEN 83

static const unsigned char head[19] = {
	0, 0, 0, 11, 's', 's', 'h', '-', 'e', 'd', '2', '5', '5', '1', '9', 0, 0, 0, 64,
};

static void err(const char *a, const char *b)
{
	write(2, "p2000-sshkey: ", 14);
	write(2, a, strlen(a));
	if (b) {
		write(2, ": ", 2);
		write(2, b, strlen(b));
	}
	write(2, "\n", 1);
}

static int read_all(int fd, unsigned char *p, int n)
{
	while (n > 0) {
		int r = read(fd, p, n);
		if (r <= 0)
			return -1;
		p += r;
		n -= r;
	}
	return 0;
}

static int write_all(int fd, const unsigned char *p, int n)
{
	while (n > 0) {
		int r = write(fd, p, n);
		if (r <= 0)
			return -1;
		p += r;
		n -= r;
	}
	return 0;
}

static int gen(const char *path)
{
	unsigned char seed[32], sk[64], pk[32], out[KEY_LEN];
	int fd = open("/dev/random", O_RDONLY | O_CLOEXEC), rc = 1;

	if (fd < 0 || read_all(fd, seed, 32)) {
		err("cannot read /dev/random", 0);
		if (fd >= 0)
			close(fd);
		return 1;
	}
	close(fd);
	crypto_ed25519_key_pair(sk, pk, seed);	/* wipes seed; sk = seed || pk */
	memcpy(out, head, sizeof head);
	memcpy(out + sizeof head, sk, 64);
	fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
	if (fd < 0)
		err("cannot create (it must not exist)", path);
	else if (write_all(fd, out, KEY_LEN) || fsync(fd))
		err("cannot write", path);
	else
		rc = 0;
	if (fd >= 0 && close(fd))
		rc = 1;
	if (rc && fd >= 0)
		unlink(path);
	crypto_wipe(sk, sizeof sk);
	crypto_wipe(out, sizeof out);
	crypto_wipe(pk, sizeof pk);
	return rc;
}

static int check(const char *path)
{
	unsigned char in[KEY_LEN + 1], seed[32], sk[64], pk[32];
	int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC), n = 0, r, rc = 3;

	if (fd < 0) {
		err("cannot open", path);
		return 3;
	}
	while (n < KEY_LEN + 1 && (r = read(fd, in + n, KEY_LEN + 1 - n)) > 0)
		n += r;
	close(fd);
	if (n == KEY_LEN && !memcmp(in, head, sizeof head)) {
		memcpy(seed, in + sizeof head, 32);
		crypto_ed25519_key_pair(sk, pk, seed);
		if (!crypto_verify32(pk, in + sizeof head + 32))
			rc = 0;
	}
	if (rc)
		err("not a valid Ed25519 Dropbear host key", path);
	crypto_wipe(in, sizeof in);
	crypto_wipe(sk, sizeof sk);
	return rc;
}

int main(int argc, char **argv)
{
	if (argc == 3 && !strcmp(argv[1], "gen"))
		return gen(argv[2]);
	if (argc == 3 && !strcmp(argv[1], "check"))
		return check(argv[2]);
	err("usage: p2000-sshkey gen|check FILE", 0);
	return 2;
}
