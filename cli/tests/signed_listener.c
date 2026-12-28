#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static const char kReply[] =
    "{\"version\":1,\"ok\":true,\"complete\":true,\"problems\":[],\"servers\":[]}\n";

static int send_all(int fd, const char *data, size_t len) {
    while (len > 0) {
        ssize_t n = send(fd, data, len, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) return -1;
        data += n;
        len -= (size_t)n;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "usage: %s <socket-path>\n", argv[0]);
        return 2;
    }
    signal(SIGPIPE, SIG_IGN);
    alarm(20);

    const char *path = argv[1];
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    if (strlen(path) >= sizeof(addr.sun_path)) {
        fprintf(stderr, "socket path is too long\n");
        return 1;
    }
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, path, sizeof(addr.sun_path) - 1);

    int listener = socket(AF_UNIX, SOCK_STREAM, 0);
    if (listener < 0) {
        perror("socket");
        return 1;
    }
    unlink(path);
    if (bind(listener, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        perror("bind");
        close(listener);
        return 1;
    }
    if (listen(listener, 1) < 0) {
        perror("listen");
        close(listener);
        return 1;
    }

    char ready[sizeof(addr.sun_path) + 16];
    int ready_len = snprintf(ready, sizeof(ready), "%s.ready", path);
    if (ready_len < 0 || (size_t)ready_len >= sizeof(ready)) {
        fprintf(stderr, "ready path is too long\n");
        close(listener);
        return 1;
    }
    FILE *ready_file = fopen(ready, "w");
    if (ready_file == NULL) {
        perror("ready");
        close(listener);
        return 1;
    }
    fclose(ready_file);

    int conn = -1;
    while (conn < 0) {
        conn = accept(listener, NULL, NULL);
        if (conn < 0 && errno == EINTR) continue;
        if (conn < 0) {
            perror("accept");
            close(listener);
            return 1;
        }
    }
    close(listener);

    char buf[4096];
    size_t received = 0;
    int saw_newline = 0;
    while (!saw_newline && received < 65536) {
        ssize_t n = recv(conn, buf, sizeof(buf), 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (n == 0) break;
        for (ssize_t i = 0; i < n; i++) {
            if (buf[i] == '\n') {
                saw_newline = 1;
                break;
            }
        }
        received += (size_t)n;
    }

    printf("%zu\n", received);
    fflush(stdout);
    (void)send_all(conn, kReply, sizeof(kReply) - 1);

    close(conn);
    unlink(path);
    unlink(ready);
    return 0;
}
