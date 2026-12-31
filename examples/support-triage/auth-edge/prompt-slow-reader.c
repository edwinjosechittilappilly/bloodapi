#define _POSIX_C_SOURCE 200809L
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#ifdef __linux__
#include <netinet/tcp.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

/* Pause all reads on a small receive window until the controller resumes us. */
int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--monotonic-ms")) {
        struct timespec now;
        if (clock_gettime(CLOCK_MONOTONIC, &now)) return 1;
        printf("%llu\n", (unsigned long long)now.tv_sec * 1000ULL + (unsigned long long)now.tv_nsec / 1000000ULL);
        return 0;
    }
    if (argc != 6 && argc != 7) return 2;
    int stress = argc == 7 && !strcmp(argv[6], "t-stress");
    if (argc == 7 && !stress) return 2;
    char *end;
    long port = strtol(argv[1], &end, 10);
    if (*argv[1] == '\0' || *end || port < 1 || port > 65535) return 2;
    FILE *auth_file = fopen(argv[2], "r");
    if (!auth_file) return 2;
    char auth[8192];
    if (!fgets(auth, sizeof auth, auth_file) || fgetc(auth_file) != EOF) { fclose(auth_file); return 2; }
    fclose(auth_file);
    auth[strcspn(auth, "\r\n")] = '\0';
    if (strncmp(auth, "Authorization: Bearer ", 22) || strchr(auth, '\r') || strchr(auth, '\n')) return 2;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return 1;
    int window = 1024;
    struct timeval limit = { .tv_sec = 6 };
    if (setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &window, sizeof window) ||
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit) ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof limit)) return 1;
#ifdef __linux__
    if (stress) {
        int clamp = 1024;
        socklen_t size = sizeof clamp;
        if (setsockopt(fd, IPPROTO_TCP, TCP_WINDOW_CLAMP, &clamp, sizeof clamp) ||
            getsockopt(fd, IPPROTO_TCP, TCP_WINDOW_CLAMP, &clamp, &size) ||
            clamp <= 0 || clamp > 2304) return 1;
        size = sizeof window;
        if (getsockopt(fd, SOL_SOCKET, SO_RCVBUF, &window, &size) ||
            window <= 0 || window > 4096) return 1;
        fprintf(stderr, "STRESS_RECV_WINDOW=%d\nSTRESS_RCVBUF=%d\n", clamp, window);
    }
#endif
    struct sockaddr_in sa = { .sin_family = AF_INET, .sin_port = htons((unsigned short)port) };
    if (inet_pton(AF_INET, "127.0.0.1", &sa.sin_addr) != 1 || connect(fd, (struct sockaddr *)&sa, sizeof sa)) return 1;
    const char *body = stress ? "{\"ticket_id\":\"t-stress\"}" : "{\"ticket_id\":\"t-17\"}";
    char request[16384];
    int n = snprintf(request, sizeof request, "POST /prompts/ticket-classification/events HTTP/1.1\r\nHost: bloodapi.test\r\n%s\r\nX-Tenant-ID: acme\r\nContent-Type: application/json\r\nContent-Length: %zu\r\nConnection: close\r\n\r\n%s", auth, strlen(body), body);
    if (n < 0 || (size_t)n >= sizeof request) return 2;
    size_t sent = 0;
    while (sent < (size_t)n) {
        ssize_t count = send(fd, request + sent, (size_t)n - sent, 0);
        if (count <= 0) return 1;
        sent += (size_t)count;
    }
    FILE *ready = fopen(argv[3], "w");
    if (!ready || fclose(ready)) return 1;
    struct timespec pause = { .tv_nsec = 10000000 };
    struct stat st;
    int resumed = 0;
    for (int i = 0; i < 1500; i++) {
        if (!stat(argv[4], &st)) { resumed = 1; break; }
        if (errno != ENOENT) return 1;
        nanosleep(&pause, NULL);
    }
    if (!resumed) return 1;
    char response[65537];
    size_t used = 0;
    for (;;) {
        if (used == sizeof response - 1) return 1;
        ssize_t count = recv(fd, response + used, sizeof response - 1 - used, 0);
        if (count < 0) return 1;
        if (!count) break;
        used += (size_t)count;
    }
    close(fd);
    response[used] = '\0';
    char *header_end = strstr(response, "\r\n\r\n");
    if (!header_end || strncmp(response, "HTTP/1.1 200 ", 13)) return 1;
    FILE *headers = fopen(argv[5], "w");
    if (!headers) return 1;
    size_t header_len = (size_t)(header_end + 4 - response);
    if (fwrite(response, 1, header_len, headers) != header_len || fclose(headers)) return 1;
    char *p = response + header_len, *limitp = response + used;
    /* nginx sends chunked responses for streaming HTTP/1.1. */
    if (!strstr(response, "Transfer-Encoding: chunked\r\n") && !strstr(response, "transfer-encoding: chunked\r\n")) return 1;
    for (;;) {
        char *line = strstr(p, "\r\n");
        if (!line) {
            if (stress) { fputs("EOF_INCOMPLETE\n", stderr); return 0; }
            return 1;
        }
        if (line == p) return 1;
        errno = 0;
        unsigned long size = strtoul(p, &end, 16);
        if (errno || end != line) return 1;
        p = line + 2;
        if (!size) return p + 2 == limitp && !memcmp(p, "\r\n", 2) ? 0 : 1;
        if ((size_t)(limitp - p) < size + 2) {
            if (stress) { fputs("EOF_INCOMPLETE\n", stderr); return 0; }
            return 1;
        }
        if (memcmp(p + size, "\r\n", 2)) return 1;
        if (fwrite(p, 1, size, stdout) != size) return 1;
        p += size + 2;
    }
}
