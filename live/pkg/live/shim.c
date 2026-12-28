/* The pipe to the resident compiler: one socket wired to the child's stdin and stdout.
   std.sys.Process only runs a command to its end, so the long-lived child is started here.
   The compiler leaves when its socket closes, which a stopped server does. */
#include <spawn.h>
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

extern char **environ;

/* The socket's descriptor, or 0 when the compiler could not be started. */
uint64_t cc_start(const uint8_t *args, uint64_t len) {
    const char *part[4], *p = (const char *)args, *end = p + len;
    for (int i = 0; i < 4; i++) {
        if (p >= end) return 0;
        part[i] = p;
        p += strnlen(p, (size_t)(end - p)) + 1;
    }
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, pair)) return 0;
    posix_spawn_file_actions_t a;
    posix_spawn_file_actions_init(&a);
    posix_spawn_file_actions_adddup2(&a, pair[1], 0);
    posix_spawn_file_actions_adddup2(&a, pair[1], 1);
    char *argv[] = {(char *)part[0], "--truth-serve", (char *)part[1], (char *)part[2], (char *)part[3], NULL};
    pid_t child;
    int rc = posix_spawn(&child, part[0], &a, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&a);
    close(pair[1]);
    if (rc) { close(pair[0]); return 0; }
    return (uint64_t)pair[0];
}

uint64_t cc_send(uint64_t fd, const uint8_t *data, uint64_t len) {
    uint64_t done = 0;
    while (done < len) {
        ssize_t n = send((int)fd, data + done, len - done, MSG_NOSIGNAL);
        if (n <= 0) return 0;
        done += (uint64_t)n;
    }
    return 1;
}

/* Returns the bytes read, 0 once the compiler is gone. */
uint64_t cc_recv(uint64_t fd, uint8_t *into, uint64_t len) {
    ssize_t n = recv((int)fd, into, len, 0);
    return n <= 0 ? 0 : (uint64_t)n;
}

void cc_stop(uint64_t fd) { close((int)fd); }
