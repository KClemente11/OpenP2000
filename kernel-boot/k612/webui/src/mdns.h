/* SPDX-License-Identifier: GPL-2.0 */
/* Copyright (C) 2026 Yoni Gozman */
#ifndef WEBUI_MDNS_H
#define WEBUI_MDNS_H
#include <netinet/in.h>
#include <stdint.h>
int mdns_open(const char *label, const char *ifname, int port);
void mdns_tick(double now);
void mdns_input(void);
int mdns_parse_query(const uint8_t *pkt, int len, const char *label, int *qstart, int *qend, int *qu);
int mdns_build_answer(uint8_t *b, int cap, uint16_t id, const uint8_t *question, int qlen,
		      const char *label, struct in_addr a, uint32_t ttl);
#endif
