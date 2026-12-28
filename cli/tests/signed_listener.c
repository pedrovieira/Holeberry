#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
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
    if (argc == 2 && strcmp(argv[1], "--hold") == 0) {
        alarm(20);
        for (;;) {
            pause();
        }
    }

    const char *child_program = NULL;
    const char *path = NULL;
    if (argc == 2) {
        path = argv[1];
    } else if (argc == 4 && strcmp(argv[1], "--attack") == 0) {
        child_program = argv[2];
        path = argv[3];
    } else {
        fprintf(stderr, "usage: %s [--attack <child-program>] <socket-path>\n", argv[0]);
        return 2;
    }
    signal(SIGPIPE, SIG_IGN);
    alarm(20);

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

    // Attack mode copies the trusted program's audit token: a child calls
    // listen and becomes the trusted program, while the parent answers.
    pid_t child = -1;
    if (child_program != NULL) {
        int status_pipe[2];
        if (pipe(status_pipe) < 0) {
            perror("pipe");
            close(listener);
            return 1;
        }
        if (fcntl(status_pipe[1], F_SETFD, FD_CLOEXEC) < 0) {
            perror("fcntl");
            close(status_pipe[0]);
            close(status_pipe[1]);
            close(listener);
            return 1;
        }
        child = fork();
        if (child < 0) {
            perror("fork");
            close(status_pipe[0]);
            close(status_pipe[1]);
            close(listener);
            return 1;
        }
        if (child == 0) {
            close(status_pipe[0]);
            if (listen(listener, SOMAXCONN) < 0) {
                (void)write(status_pipe[1], "x", 1);
                _exit(1);
            }
            execl(child_program, child_program, "--hold", (char *)NULL);
            (void)write(status_pipe[1], "x", 1);
            _exit(127);
        }
        close(status_pipe[1]);
        char byte;
        ssize_t n;
        do {
            n = read(status_pipe[0], &byte, 1);
        } while (n < 0 && errno == EINTR);
        close(status_pipe[0]);
        if (n != 0) {
            fprintf(stderr, "failed to start child program: %s\n", child_program);
            kill(child, SIGKILL);
            while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {
            }
            close(listener);
            return 1;
        }
    } else if (listen(listener, SOMAXCONN) < 0) {
        perror("listen");
        close(listener);
        return 1;
    }

    char ready[sizeof(addr.sun_path) + 16];
    int ready_len = snprintf(ready, sizeof(ready), "%s.ready", path);
    if (ready_len < 0 || (size_t)ready_len >= sizeof(ready)) {
        fprintf(stderr, "ready path is too long\n");
        if (child > 0) kill(child, SIGKILL);
        close(listener);
        return 1;
    }
    FILE *ready_file = fopen(ready, "w");
    if (ready_file == NULL) {
        perror("ready");
        if (child > 0) kill(child, SIGKILL);
        close(listener);
        return 1;
    }
    fclose(ready_file);

    if (child > 0) {
        // Let the child finish exec'ing the trusted program before accepting.
        usleep(1000000);
    }

    int conn = -1;
    while (conn < 0) {
        conn = accept(listener, NULL, NULL);
        if (conn < 0 && errno == EINTR) continue;
        if (conn < 0) {
            perror("accept");
            if (child > 0) kill(child, SIGKILL);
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

    char drain[256];
    for (;;) {
        ssize_t n = recv(conn, drain, sizeof(drain), 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
    }

    if (child > 0) {
        kill(child, SIGKILL);
        while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {
        }
    }
    close(conn);
    unlink(path);
    unlink(ready);
    return 0;
}
