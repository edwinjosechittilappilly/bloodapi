#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

/* Loaded only into the synthetic listener used for the pressure replay. */
static int limit_fixture_socket(int fd) {
    if (fd < 0) return fd;
    struct sockaddr_un local = {0};
    socklen_t len = sizeof local;
    if (getsockname(fd, (struct sockaddr *)&local, &len) || local.sun_family != AF_UNIX) return fd;
    local.sun_path[sizeof local.sun_path - 1] = '\0';
    const char *prefix = "/tmp/bloodapi-";
    size_t prefix_len = strlen(prefix);
    if (strncmp(local.sun_path, prefix, prefix_len)) return fd;
    const char *p = local.sun_path + prefix_len;
    const char *start = p;
    while ((*p >= '0' && *p <= '9') || (*p >= 'a' && *p <= 'f')) p++;
    if (p == start || strcmp(p, "/app.sock")) return fd;
    int size = 1024;
    if (setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, sizeof size)) {
        int saved = errno; close(fd); errno = saved; return -1;
    }
    socklen_t size_len = sizeof size;
    if (getsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, &size_len)) {
        int saved = errno; close(fd); errno = saved; return -1;
    }
    fprintf(stderr, "PROMPT_SSE_SHIM_SNDBUF=%d\n", size);
    return fd;
}
int accept(int fd, struct sockaddr *address, socklen_t *length) {
    int (*next)(int, struct sockaddr *, socklen_t *) = dlsym(RTLD_NEXT, "accept");
    if (!next) { errno = ENOSYS; return -1; }
    return limit_fixture_socket(next(fd, address, length));
}
int accept4(int fd, struct sockaddr *address, socklen_t *length, int flags) {
    int (*next)(int, struct sockaddr *, socklen_t *, int) = dlsym(RTLD_NEXT, "accept4");
    if (!next) { errno = ENOSYS; return -1; }
    return limit_fixture_socket(next(fd, address, length, flags));
}
