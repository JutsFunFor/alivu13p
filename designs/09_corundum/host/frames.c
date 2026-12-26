// Send Ethernet frames out of one interface, take them in on another (or the same one, with the
// transceivers looped back), and check every byte.
//   cc -O3 -march=native -pthread -o frames frames.c
//   sudo ./frames <send interface> <receive interface> <seconds> [frame bytes, default 9014] [threads, default 4]
// Every frame carries its sender, a sequence number and a pattern made from both.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <linux/if_ether.h>
#include <linux/if_packet.h>
#include <net/if.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define TYPE 0x88B5                      // reserved for local experiments
#define BATCH 64
static int tx_if, rx_if, bytes = 9014, threads = 4;
static atomic_int stop_tx, stop_rx;
static atomic_ullong sent, seen, wrong;
struct body { uint64_t sender, number, word[]; };

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static uint64_t mix(uint64_t x) { x ^= x >> 31; x *= 0x9E3779B97F4A7C15ull; return x ^ x >> 29; }
static void die(const char *what) { perror(what); exit(1); }

static int open_on(int index, int type) {
    int s = socket(AF_PACKET, SOCK_RAW, type ? htons(type) : 0);
    struct sockaddr_ll a = {.sll_family = AF_PACKET, .sll_protocol = type ? htons(type) : 0, .sll_ifindex = index};
    if (s < 0 || bind(s, (struct sockaddr *) &a, sizeof a)) die("packet socket");
    return s;
}

static void *sender(void *arg) {
    uint64_t id = (uintptr_t) arg, number = 0;
    int s = open_on(tx_if, 0), one = 1, room = 8 << 20, words = (bytes - 14 - 16) / 8;
    setsockopt(s, SOL_PACKET, PACKET_QDISC_BYPASS, &one, sizeof one);
    setsockopt(s, SOL_SOCKET, SO_SNDBUF, &room, sizeof room);
    unsigned char *buffer = aligned_alloc(64, (size_t) BATCH * 16384);
    struct mmsghdr m[BATCH] = {0}; struct iovec v[BATCH];
    for (int i = 0; i < BATCH; i++) {
        unsigned char *f = buffer + i * 16384 + 2;                       // the body starts on a multiple of 16
        memset(f, 0xFF, 6); memcpy(f + 6, "\x02\xa1\x13\0\0\x01", 6); f[12] = TYPE >> 8; f[13] = TYPE & 255;
        v[i] = (struct iovec){f, bytes}; m[i].msg_hdr.msg_iov = &v[i]; m[i].msg_hdr.msg_iovlen = 1;
    }
    while (!stop_tx) {
        for (int i = 0; i < BATCH; i++) {
            struct body *b = (struct body *) (buffer + i * 16384 + 16);
            b->sender = id; b->number = number + i; uint64_t p = mix(id << 48 | b->number);
            for (int w = 0; w < words; w++) b->word[w] = p + w;
        }
        int n = sendmmsg(s, m, BATCH, 0);
        if (n > 0) { number += n; sent += n; }
    }
    return NULL;
}

static void *receiver(void *arg) {
    int s = open_on(rx_if, TYPE), fan = (rx_if & 0xffff) | PACKET_FANOUT_LB << 16, room = 256 << 20, words = (bytes - 14 - 16) / 8;
    if (setsockopt(s, SOL_PACKET, PACKET_FANOUT, &fan, sizeof fan)) die("fanout");
    setsockopt(s, SOL_SOCKET, SO_RCVBUFFORCE, &room, sizeof room);
    int ignore = 1; setsockopt(s, SOL_PACKET, PACKET_IGNORE_OUTGOING, &ignore, sizeof ignore);
    struct timeval t = {0, 100000}; setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t);
    unsigned char *buffer = aligned_alloc(64, (size_t) BATCH * 16384);
    struct mmsghdr m[BATCH] = {0}; struct iovec v[BATCH];
    for (int i = 0; i < BATCH; i++) {
        v[i] = (struct iovec){buffer + i * 16384 + 2, 16000}; m[i].msg_hdr.msg_iov = &v[i]; m[i].msg_hdr.msg_iovlen = 1;
    }
    while (!stop_rx) {
        int n = recvmmsg(s, m, BATCH, MSG_WAITFORONE, NULL);
        for (int i = 0; i < n; i++) {
            struct body *b = (struct body *) (buffer + i * 16384 + 16); uint64_t p = mix(b->sender << 48 | b->number), bad = 0;
            for (int w = 0; w < words; w++) bad |= b->word[w] ^ (p + w);
            if ((int) m[i].msg_len != bytes || bad) wrong++;
            seen++;
        }
    }
    return arg;
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: frames <send if> <receive if> <seconds> [bytes] [threads]\n"); return 2; }
    tx_if = if_nametoindex(argv[1]); rx_if = if_nametoindex(argv[2]);
    if (!tx_if || !rx_if) die("interface");
    if (argc > 4) bytes = atoi(argv[4]);
    if (argc > 5) threads = atoi(argv[5]);
    if (bytes < 64 || bytes > 9214 || threads < 1 || threads > 16) { fprintf(stderr, "64..9214 bytes, 1..16 threads\n"); return 2; }
    pthread_t t[16], r[16];
    for (long i = 0; i < threads; i++) pthread_create(&r[i], NULL, receiver, NULL);
    usleep(300000);
    double begin = now();
    for (long i = 0; i < threads; i++) pthread_create(&t[i], NULL, sender, (void *) (i + 1));
    usleep((useconds_t) (atof(argv[3]) * 1e6)); stop_tx = 1;
    for (int i = 0; i < threads; i++) pthread_join(t[i], NULL);
    double time = now() - begin;
    usleep(500000); stop_rx = 1;
    for (int i = 0; i < threads; i++) pthread_join(r[i], NULL);
    printf("%d-byte frames, %.1f s: sent %llu (%.2f Gb/s), received %llu (%.2f Gb/s), wrong contents %llu\n", bytes, time,
           (unsigned long long) sent, sent * 8.0 * bytes / time / 1e9, (unsigned long long) seen, seen * 8.0 * bytes / time / 1e9, (unsigned long long) wrong);
    return wrong || !seen;
}
