#define _POSIX_C_SOURCE 200809L
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

/* Read a single close-delimited fixture response without HTTP client semantics. */
int main(int argc, char **argv) {
    if (argc != 7 && argc != 8) return 2;
    const char *mode = argv[1], *address = argv[2], *path = argv[3];
    const char *auth_path = argv[4], *etag = argv[5], *view = argv[6];
    if (strchr(path, '\r') || strchr(path, '\n') || strchr(etag, '\r') ||
        strchr(etag, '\n') || strchr(view, '\r') || strchr(view, '\n')) return 2;
    char auth[8192] = "";
    if (strcmp(auth_path, "-")) {
        FILE *f = fopen(auth_path, "r");
        if (!f || !fgets(auth, sizeof(auth), f) || fgetc(f) != EOF) {
            if (f) fclose(f);
            return 2;
        }
        fclose(f);
        auth[strcspn(auth, "\r\n")] = 0;
        if (strncmp(auth, "Authorization: Bearer ", 22) &&
            strcmp(auth, "X-BloodAPI-Subject: agent-demo")) return 2;
    }
    int fd = socket(!strcmp(mode, "unix") ? AF_UNIX : AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return 1;
    struct timeval timeout = { .tv_sec = 5 };
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout))) return 1;
    if (!strcmp(mode, "unix")) {
        struct sockaddr_un sa = { .sun_family = AF_UNIX };
        if (strlen(address) >= sizeof(sa.sun_path)) return 2;
        strcpy(sa.sun_path, address);
        if (connect(fd, (struct sockaddr *)&sa, sizeof(sa))) return 1;
    } else if (!strcmp(mode, "tcp")) {
        char *end;
        long port = strtol(address, &end, 10);
        if (*end || port < 1 || port > 65535) return 2;
        struct sockaddr_in sa = { .sin_family = AF_INET, .sin_port = htons((unsigned short)port) };
        if (inet_pton(AF_INET, "127.0.0.1", &sa.sin_addr) != 1) return 1;
        if (connect(fd, (struct sockaddr *)&sa, sizeof(sa))) return 1;
    } else return 2;
    char request[16384];
    int n = snprintf(request, sizeof(request), "GET %s HTTP/1.1\r\nHost: bloodapi.test\r\n%s%s%s%s%s%sConnection: close\r\n\r\n", path,
        *auth ? auth : "", *auth ? "\r\n" : "", strcmp(etag, "-") ? "If-None-Match: " : "",
        strcmp(etag, "-") ? etag : "", strcmp(etag, "-") ? "\r\n" : "",
        "");
    if (n < 0 || (size_t)n >= sizeof(request)) return 2;
    if (strcmp(view, "-")) {
        size_t at = (size_t)n - strlen("Connection: close\r\n\r\n");
        n = snprintf(request + at, sizeof(request) - at, "X-Catalog-View: %s\r\nConnection: close\r\n\r\n", view);
        if (n < 0 || (size_t)n >= sizeof(request) - at) return 2;
        n += (int)at;
    }
    size_t sent = 0;
    while (sent < (size_t)n) {
        ssize_t count = send(fd, request + sent, (size_t)n - sent, 0);
        if (count <= 0) return 1;
        sent += (size_t)count;
    }
    char response[65537];
    size_t used = 0;
    for (;;) {
        if (used == sizeof(response) - 1) return 1;
        ssize_t count = recv(fd, response + used, sizeof(response) - 1 - used, 0);
        if (count < 0) return 1;
        if (!count) break;
        used += (size_t)count;
    }
    close(fd);
    response[used] = 0;
    char *head_end = strstr(response, "\r\n\r\n");
    const char *expected = argc == 8 ? argv[7] : "304";
    if (strcmp(expected, "304") && strcmp(expected, "403")) return 2;
    char status[16];
    if (snprintf(status, sizeof(status), "HTTP/1.1 %s ", expected) != 13 ||
        !head_end || strncmp(response, status, 13)) return 1;
    if (!strcmp(expected, "304") && (size_t)(head_end + 4 - response) != used) return 1;
    return fwrite(response, 1, used, stdout) == used ? 0 : 1;
}
