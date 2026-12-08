/* SPDX-License-Identifier: GPL-3.0-or-later */
/* Copyright (C) 2026 Yoni Gozman */
#ifndef P2000_SSH_CREDENTIAL_H
#define P2000_SSH_CREDENTIAL_H

#include <fcntl.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define P2000_SSH_STATE "/data/p2000-ssh"
#define P2000_SSH_CREDENTIAL "owner.credential"
#define P2000_SSH_KEY_DIRECTORY "owner-keys"
#define P2000_SSH_HASH_PREFIX "$6$rounds=10000$"
#define P2000_SSH_HASH_LENGTH (sizeof P2000_SSH_HASH_PREFIX - 1 + 16 + 1 + 86)

static inline int p2000_ssh_private_file(const struct stat *st)
{
    return S_ISREG(st->st_mode) && st->st_uid == 0 && st->st_gid == 0 && st->st_nlink == 1
        && (st->st_mode & 07777) == 0600;
}

static inline int p2000_ssh_open_directory(int directory, const char *path)
{
    struct stat st;
    int fd = openat(directory, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return -1;
    if (fstat(fd, &st) == 0 && st.st_uid == 0 && st.st_gid == 0 && (st.st_mode & 07777) == 0700)
        return fd;
    close(fd);
    return -1;
}

/* An absent, malformed or untrusted file disables both password and key auth. */
static inline int p2000_ssh_read_credential(int directory, char hash[P2000_SSH_HASH_LENGTH + 1])
{
    struct stat st;
    const size_t prefix = sizeof P2000_SSH_HASH_PREFIX - 1;
    const char alphabet[] = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    int fd = openat(directory, P2000_SSH_CREDENTIAL, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    ssize_t count = -1;
    if (fd < 0) return -1;
    if (fstat(fd, &st) == 0 && p2000_ssh_private_file(&st)
            && (st.st_size == 1 || st.st_size == P2000_SSH_HASH_LENGTH))
        count = read(fd, hash, (size_t)st.st_size);
    close(fd);
    if (count == 1 && hash[0] == '!') {
        hash[1] = '\0';
        return 0;
    }
    if (count != P2000_SSH_HASH_LENGTH || memcmp(hash, P2000_SSH_HASH_PREFIX, prefix)
            || hash[prefix + 16] != '$') return -1;
    hash[count] = '\0';
    if (strspn(hash + prefix, alphabet) != 16 || strspn(hash + prefix + 17, alphabet) != 86) return -1;
    return 0;
}

#endif
