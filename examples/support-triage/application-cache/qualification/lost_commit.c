// Qualification only: inside the isolated synthetic database network namespace.
// Forward plaintext PostgreSQL frames to this fixture's fixed primary. If the
// supervisor arms a COMMIT, close only after PostgreSQL sends CommandComplete.
#define _POSIX_C_SOURCE 200809L
#include <arpa/inet.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

static int transfer(int fd, void *buffer, size_t count, int sending) {
    unsigned char *next = buffer;
    while (count) {
        ssize_t n = sending ? send(fd, next, count, MSG_NOSIGNAL) : recv(fd, next, count, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return 0;
        next += n;
        count -= (size_t)n;
    }
    return 1;
}

static int address(int fd, uint16_t port, int listening) {
    struct sockaddr_in local = { .sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(UINT32_C(0x7f000001)) };
    return listening ? bind(fd, (struct sockaddr *)&local, sizeof(local)) : connect(fd, (struct sockaddr *)&local, sizeof(local));
}

static int bounded(int fd) {
    struct timeval timeout = { .tv_sec = 4 };
    return setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) == 0 &&
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) == 0;
}

static void forward(int client, int primary, const char *arm, const char *claimed, const char *lost) {
    uint32_t length;
    unsigned char body[65536];
    if (!bounded(client) || !bounded(primary) || !transfer(client, &length, sizeof(length), 0)) return;
    size_t n = ntohl(length);
    if (n < sizeof(length) || n > sizeof(body)) return;
    n -= sizeof(length);
    if (!transfer(client, body, n, 0) || !transfer(primary, &length, sizeof(length), 1) || !transfer(primary, body, n, 1)) return;
    struct pollfd setup[2] = {{ .fd = client, .events = POLLIN }, { .fd = primary, .events = POLLIN }};
    int dropping = 0;
    for (;;) {
        int ready = poll(setup, 2, 4000);
        if (ready < 0 && errno == EINTR) continue;
        if (ready <= 0) return;
        for (int i = 0; i < 2; ++i) {
            if (!setup[i].revents) continue;
            int from = setup[i].fd;
            int to = setup[1-i].fd;
            unsigned char kind;
            if (!transfer(from, &kind, 1, 0) || !transfer(from, &length, sizeof(length), 0)) return;
            n = ntohl(length);
            if (n < sizeof(length) || n > sizeof(body)) return;
            n -= sizeof(length);
            if (!transfer(from, body, n, 0)) return;
            if (n == sizeof("COMMIT") && !memcmp(body, "COMMIT", n)) {
                if (i == 0 && kind == 'Q' && rename(arm, claimed) == 0) dropping = 1;
                if (i == 1 && kind == 'C' && dropping) {
                    // Signal only after the real backend reached committed state.
                    if (rename(claimed, lost) != 0) _exit(2);
                    return;
                }
            }
            if (!transfer(to, &kind, 1, 1) || !transfer(to, &length, sizeof(length), 1) || !transfer(to, body, n, 1)) return;
        }
    }
}

int main(int argc, char **argv) {
    char arm[112], claimed[112], lost[112];
    if (argc != 2 || strncmp(argv[1], "/tmp/bloodapi-catalog-", 22) || strlen(argv[1]) > 80) return 2;
    snprintf(arm, sizeof(arm), "%s/commit.arm", argv[1]);
    snprintf(claimed, sizeof(claimed), "%s/commit.claimed", argv[1]);
    snprintf(lost, sizeof(lost), "%s/commit.lost", argv[1]);
    if (signal(SIGCHLD, SIG_IGN) == SIG_ERR) return 2;
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    if (listener < 0 || address(listener, 15432, 1) || listen(listener, 4)) return 2;
    for (;;) {
        int client = accept(listener, NULL, NULL);
        if (client < 0 && errno == EINTR) continue;
        if (client < 0) return 2;
        pid_t child = fork();
        if (child == 0) {
            close(listener);
            int primary = socket(AF_INET, SOCK_STREAM, 0);
            if (primary >= 0 && address(primary, 5432, 0) == 0) forward(client, primary, arm, claimed, lost);
            _exit(0);
        }
        close(client);
        if (child < 0) return 2;
    }
}
