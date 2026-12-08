/* openp2000-webui: minimal mDNS responder (RFC 6762) for one A record,
 * <name>.local -> the IPv4 address of one interface, answered on that interface
 * only. Fallback for a root without avahi-daemon: the P2000 root already runs
 * avahi with host-name=openp2000 on wlan0 (rootfs/files/etc/avahi/avahi-daemon.conf),
 * which publishes the same record, so this is off by default.
 * Answers: multicast responses (QM), unicast to the asker (QU bit), and legacy
 * unicast (source port != 5353: same id, question echoed, TTL 10).
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
#include "mdns.h"
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <unistd.h>

#define MDNS_GROUP "224.0.0.251"
#define TTL_A 120

static struct {
	int fd, port;
	char name[64];		/* label, e.g. "openp2000" */
	char ifname[IFNAMSIZ];
	unsigned ifindex;
	struct in_addr addr;
	int joined;
	double next_announce;
	int announces;
} M = { .fd = -1 };

static int iface_addr(const char *ifname, struct in_addr *out)
{
	struct ifaddrs *ifa, *i;
	int ok = -1;
	if (getifaddrs(&ifa)) return -1;
	for (i = ifa; i; i = i->ifa_next)
		if (i->ifa_addr && i->ifa_addr->sa_family == AF_INET && !strcmp(i->ifa_name, ifname)) {
			*out = ((struct sockaddr_in *)i->ifa_addr)->sin_addr;
			ok = 0;
			break;
		}
	freeifaddrs(ifa);
	return ok;
}

int mdns_open(const char *name, const char *ifname, int port)
{
	snprintf(M.name, sizeof M.name, "%s", name);
	snprintf(M.ifname, sizeof M.ifname, "%s", ifname);
	M.port = port;
	M.fd = socket(AF_INET, SOCK_DGRAM, 0);
	if (M.fd < 0) return -1;
	int on = 1, ttl = 255;
	setsockopt(M.fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
#ifdef SO_REUSEPORT
	setsockopt(M.fd, SOL_SOCKET, SO_REUSEPORT, &on, sizeof on);
#endif
#ifdef IP_PKTINFO
	setsockopt(M.fd, IPPROTO_IP, IP_PKTINFO, &on, sizeof on);
#endif
	unsigned char mttl = 255;
	setsockopt(M.fd, IPPROTO_IP, IP_MULTICAST_TTL, &mttl, sizeof mttl);
	setsockopt(M.fd, IPPROTO_IP, IP_TTL, &ttl, sizeof ttl);
	struct sockaddr_in sa = { .sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(INADDR_ANY) };
	if (bind(M.fd, (struct sockaddr *)&sa, sizeof sa)) { close(M.fd); M.fd = -1; return -1; }
	return M.fd;
}

/* join the group once the interface has its address (it may come up late) */
void mdns_tick(double now)
{
	if (M.fd < 0) return;
	struct in_addr a;
	if (iface_addr(M.ifname, &a)) { M.joined = 0; return; }
	if (M.joined && a.s_addr == M.addr.s_addr) {
		if (M.announces < 2 && now >= M.next_announce) {
			uint8_t pkt[512];
			int n = mdns_build_answer(pkt, sizeof pkt, 0, NULL, 0, M.name, a, TTL_A);
			struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = htons(M.port) };
			inet_pton(AF_INET, MDNS_GROUP, &to.sin_addr);
			if (n > 0) sendto(M.fd, pkt, n, 0, (struct sockaddr *)&to, sizeof to);
			M.announces++;
			M.next_announce = now + 1.0;
		}
		return;
	}
	struct ip_mreq mr;
	inet_pton(AF_INET, MDNS_GROUP, &mr.imr_multiaddr);
	mr.imr_interface = a;
	if (setsockopt(M.fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mr, sizeof mr) && errno != EADDRINUSE)
		fprintf(stderr, "openp2000-webui: mdns: cannot join the group on %s (%s); unicast answers only\n",
			M.ifname, strerror(errno));
	setsockopt(M.fd, IPPROTO_IP, IP_MULTICAST_IF, &a, sizeof a);
	M.addr = a;
	M.ifindex = if_nametoindex(M.ifname);
	M.joined = 1;
	M.announces = 0;
	M.next_announce = now;
	char s[INET_ADDRSTRLEN];
	fprintf(stderr, "openp2000-webui: mdns %s.local -> %s on %s\n", M.name, inet_ntop(AF_INET, &a, s, sizeof s), M.ifname);
}

/* read a (possibly compressed) name at pos into dotted lower-case form */
static int read_name(const uint8_t *pkt, int len, int pos, char *out, int cap, int *next)
{
	int o = 0, jumps = 0, end = -1;
	while (pos < len) {
		uint8_t l = pkt[pos];
		if (l == 0) { if (end < 0) end = pos + 1; out[o ? o - 1 : 0] = 0; if (!o) out[0] = 0; *next = end; return 0; }
		if ((l & 0xc0) == 0xc0) {
			if (pos + 1 >= len || ++jumps > 8) return -1;
			if (end < 0) end = pos + 2;
			pos = ((l & 0x3f) << 8) | pkt[pos + 1];
			continue;
		}
		if (l & 0xc0) return -1;
		if (pos + 1 + l > len || o + l + 1 >= cap) return -1;
		for (int i = 0; i < l; i++) {
			char c = pkt[pos + 1 + i];
			out[o++] = (c >= 'A' && c <= 'Z') ? c + 32 : c;
		}
		out[o++] = '.';
		pos += 1 + l;
	}
	return -1;
}

static int put_name(uint8_t *b, int cap, int o, const char *label)
{
	int l = strlen(label);
	if (o + l + 8 > cap) return -1;
	b[o++] = l; memcpy(b + o, label, l); o += l;
	b[o++] = 5; memcpy(b + o, "local", 5); o += 5;
	b[o++] = 0;
	return o;
}

int mdns_build_answer(uint8_t *b, int cap, uint16_t id, const uint8_t *question, int qlen,
		      const char *label, struct in_addr a, uint32_t ttl)
{
	if (cap < 12) return -1;
	memset(b, 0, 12);
	b[0] = id >> 8; b[1] = id; b[2] = 0x84;	/* response, authoritative */
	b[5] = question ? 1 : 0;
	b[7] = 1;
	int o = 12;
	if (question) {
		if (o + qlen > cap) return -1;
		memcpy(b + o, question, qlen);
		o += qlen;
	}
	o = put_name(b, cap, o, label);
	if (o < 0 || o + 14 > cap) return -1;
	uint16_t cls = question ? 0x0001 : 0x8001;	/* cache-flush bit only on multicast */
	b[o++] = 0; b[o++] = 1; b[o++] = cls >> 8; b[o++] = cls;
	b[o++] = ttl >> 24; b[o++] = ttl >> 16; b[o++] = ttl >> 8; b[o++] = ttl;
	b[o++] = 0; b[o++] = 4;
	memcpy(b + o, &a.s_addr, 4);
	return o + 4;
}

/* parse a query; returns 1 if it asks for <label>.local A/ANY, setting the
 * question span (for legacy answers) and whether the QU bit is set */
int mdns_parse_query(const uint8_t *pkt, int len, const char *label, int *qstart, int *qend, int *qu)
{
	if (len < 12 || (pkt[2] & 0x80) || (pkt[2] & 0x78)) return 0;	/* responses, non-QUERY opcodes */
	int qd = (pkt[4] << 8) | pkt[5], pos = 12;
	char want[80], got[260];
	snprintf(want, sizeof want, "%s.local", label);
	for (char *c = want; *c; c++) if (*c >= 'A' && *c <= 'Z') *c += 32;
	for (int q = 0; q < qd && q < 16; q++) {
		int start = pos, next;
		if (read_name(pkt, len, pos, got, sizeof got, &next) || next + 4 > len) return 0;
		int type = (pkt[next] << 8) | pkt[next + 1], cls = (pkt[next + 2] << 8) | pkt[next + 3];
		pos = next + 4;
		if (!strcmp(got, want) && (type == 1 || type == 255) && (cls & 0x7fff) == 1) {
			*qstart = start; *qend = pos; *qu = !!(cls & 0x8000);
			return 1;
		}
	}
	return 0;
}

void mdns_input(void)
{
	uint8_t pkt[1500], out[512];
	struct sockaddr_in from;
	char cbuf[128];
	struct iovec iov = { pkt, sizeof pkt };
	struct msghdr mh = { .msg_name = &from, .msg_namelen = sizeof from, .msg_iov = &iov, .msg_iovlen = 1,
			     .msg_control = cbuf, .msg_controllen = sizeof cbuf };
	ssize_t n = recvmsg(M.fd, &mh, MSG_DONTWAIT);
	if (n <= 0 || !M.joined) return;
#ifdef IP_PKTINFO
	/* on the unit: only queries that arrived on our interface */
	int seen = 0;
	for (struct cmsghdr *c = CMSG_FIRSTHDR(&mh); c; c = CMSG_NXTHDR(&mh, c))
		if (c->cmsg_level == IPPROTO_IP && c->cmsg_type == IP_PKTINFO) {
			struct in_pktinfo pi;
			memcpy(&pi, CMSG_DATA(c), sizeof pi);
			if ((unsigned)pi.ipi_ifindex != M.ifindex && from.sin_addr.s_addr != htonl(INADDR_LOOPBACK)) return;
			seen = 1;
		}
	(void)seen;
#endif
	int qs, qe, qu;
	if (!mdns_parse_query(pkt, n, M.name, &qs, &qe, &qu)) return;
	int legacy = ntohs(from.sin_port) != M.port;
	uint16_t id = (pkt[0] << 8) | pkt[1];
	int len = legacy ? mdns_build_answer(out, sizeof out, id, pkt + qs, qe - qs, M.name, M.addr, 10)
			 : mdns_build_answer(out, sizeof out, 0, NULL, 0, M.name, M.addr, TTL_A);
	if (len <= 0) return;
	if (legacy || qu) {
		sendto(M.fd, out, len, 0, (struct sockaddr *)&from, sizeof from);
	} else {
		struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = htons(M.port) };
		inet_pton(AF_INET, MDNS_GROUP, &to.sin_addr);
		sendto(M.fd, out, len, 0, (struct sockaddr *)&to, sizeof to);
	}
}
