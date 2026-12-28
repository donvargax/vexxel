/* The pipe to the resident compiler: one socket wired to the child's stdin and stdout.
   std.sys.Process only runs a command to its end, so the long-lived child is started here. */
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

extern char **environ;
static int fd = -1;
static pid_t child;

uint64_t cc_start(const uint8_t *args, uint64_t len) {
    const char *part[4], *p = (const char *)args, *end = p + len;
    for (int i = 0; i < 4; i++) {
        if (p >= end) return 0;
        part[i] = p;
        p += strnlen(p, (size_t)(end - p)) + 1;
    }
    const char *blood = part[0];
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) return 0;
    posix_spawn_file_actions_t a;
    posix_spawn_file_actions_init(&a);
    posix_spawn_file_actions_adddup2(&a, pair[1], 0);
    posix_spawn_file_actions_adddup2(&a, pair[1], 1);
    posix_spawn_file_actions_addclose(&a, pair[0]);
    char *argv[] = {(char *)blood, "--truth-serve", (char *)part[1], (char *)part[2], (char *)part[3], NULL};
    int rc = posix_spawn(&child, blood, &a, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&a);
    close(pair[1]);
    if (rc) return 0;
    fd = pair[0];
    return (uint64_t)child;
}

uint64_t cc_send(const uint8_t *data, uint64_t len) {
    uint64_t done = 0;
    while (done < len) {
        ssize_t n = send(fd, data + done, len - done, MSG_NOSIGNAL);
        if (n <= 0) return 0;
        done += (uint64_t)n;
    }
    return 1;
}

/* Returns the bytes read, 0 once the compiler is gone. */
uint64_t cc_recv(uint8_t *into, uint64_t len) {
    ssize_t n = recv(fd, into, len, 0);
    return n <= 0 ? 0 : (uint64_t)n;
}
