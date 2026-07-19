#include "xunzao_term_spawn.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile pid_t g_child_pid = -1;
static volatile int g_cancel = 0;

static void append_err(char *buf, unsigned sz, const char *msg) {
    if (!buf || sz < 2 || !msg) {
        return;
    }
    size_t used = strlen(buf);
    size_t len = strlen(msg);
    if (used + len + 1 >= sz) {
        len = sz > used + 1 ? (sz - used - 1) : 0;
    }
    if (len > 0) {
        memcpy(buf + used, msg, len);
        buf[used + len] = '\0';
    }
}

static void set_nonblock(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }
}

static int read_into(int fd, char *buf, unsigned sz, size_t *used) {
    if (!buf || sz < 2 || !used) {
        char dump[256];
        return (int)read(fd, dump, sizeof(dump));
    }
    if (*used + 1 >= sz) {
        char dump[256];
        return (int)read(fd, dump, sizeof(dump));
    }
    ssize_t n = read(fd, buf + *used, sz - *used - 1);
    if (n > 0) {
        *used += (size_t)n;
        buf[*used] = '\0';
    }
    return (int)n;
}

int xunzao_chmod_exec(const char *path) {
    if (!path || path[0] == '\0') {
        return -1;
    }
    struct stat st;
    if (stat(path, &st) != 0) {
        return -1;
    }
    mode_t mode = st.st_mode | S_IXUSR | S_IXGRP | S_IXOTH;
    return chmod(path, mode);
}

int xunzao_term_spawn_is_running(void) {
    return g_child_pid > 0 ? 1 : 0;
}

int xunzao_term_spawn_interrupt(void) {
    g_cancel = 1;
    pid_t pid = g_child_pid;
    if (pid <= 0) {
        return 0;
    }
    if (kill(pid, SIGTERM) == 0) {
        return 1;
    }
    kill(pid, SIGKILL);
    return 1;
}

int xunzao_term_spawn(const char *path, char *const argv[],
                      const char *const *env_pairs, int env_n,
                      char *out_stdout, unsigned out_sz_stdout,
                      char *out_stderr, unsigned out_sz_stderr,
                      int *exit_code) {
    if (out_stdout && out_sz_stdout > 0) {
        out_stdout[0] = '\0';
    }
    if (out_stderr && out_sz_stderr > 0) {
        out_stderr[0] = '\0';
    }
    if (exit_code) {
        *exit_code = 126;
    }
    if (!path || path[0] == '\0') {
        append_err(out_stderr, out_sz_stderr, "无可执行路径\n");
        return -1;
    }
    if (g_child_pid > 0) {
        append_err(out_stderr, out_sz_stderr, "已有命令在运行\n");
        return -1;
    }

    int out_pipe[2] = { -1, -1 };
    int err_pipe[2] = { -1, -1 };
    if (pipe(out_pipe) != 0 || pipe(err_pipe) != 0) {
        append_err(out_stderr, out_sz_stderr, "创建管道失败\n");
        return -1;
    }

    g_cancel = 0;
    pid_t pid = fork();
    if (pid < 0) {
        close(out_pipe[0]);
        close(out_pipe[1]);
        close(err_pipe[0]);
        close(err_pipe[1]);
        append_err(out_stderr, out_sz_stderr,
                   "fork 失败：当前环境可能禁止创建子进程\n");
        return -1;
    }

    if (pid == 0) {
        close(out_pipe[0]);
        close(err_pipe[0]);
        dup2(out_pipe[1], STDOUT_FILENO);
        dup2(err_pipe[1], STDERR_FILENO);
        close(out_pipe[1]);
        close(err_pipe[1]);
        if (env_pairs && env_n > 0) {
            for (int i = 0; i < env_n; i++) {
                const char *kv = env_pairs[i];
                if (!kv || kv[0] == '\0') {
                    continue;
                }
                const char *eq = strchr(kv, '=');
                if (!eq || eq == kv) {
                    continue;
                }
                size_t klen = (size_t)(eq - kv);
                char key[256];
                if (klen >= sizeof(key)) {
                    klen = sizeof(key) - 1;
                }
                memcpy(key, kv, klen);
                key[klen] = '\0';
                setenv(key, eq + 1, 1);
            }
        }
        char *const fallback_argv[] = { (char *)path, NULL };
        char *const *av = argv ? argv : fallback_argv;
        execv(path, av);
        const char *msg = "exec 失败：无法执行该文件\n";
        write(STDERR_FILENO, msg, strlen(msg));
        _exit(127);
    }

    g_child_pid = pid;
    close(out_pipe[1]);
    close(err_pipe[1]);
    set_nonblock(out_pipe[0]);
    set_nonblock(err_pipe[0]);

    size_t out_used = 0;
    size_t err_used = 0;
    int out_open = 1;
    int err_open = 1;
    int child_done = 0;
    int status = 0;

    while (out_open || err_open || !child_done) {
        if (g_cancel && !child_done) {
            kill(pid, SIGTERM);
        }

        if (!child_done) {
            pid_t w = waitpid(pid, &status, WNOHANG);
            if (w == pid) {
                child_done = 1;
            } else if (w < 0 && errno != EINTR) {
                child_done = 1;
            }
        }

        struct pollfd fds[2];
        int nfds = 0;
        int out_idx = -1;
        int err_idx = -1;
        if (out_open) {
            out_idx = nfds;
            fds[nfds].fd = out_pipe[0];
            fds[nfds].events = POLLIN;
            fds[nfds].revents = 0;
            nfds++;
        }
        if (err_open) {
            err_idx = nfds;
            fds[nfds].fd = err_pipe[0];
            fds[nfds].events = POLLIN;
            fds[nfds].revents = 0;
            nfds++;
        }

        if (nfds > 0) {
            int pr = poll(fds, (nfds_t)nfds, child_done ? 50 : 200);
            if (pr > 0) {
                if (out_idx >= 0 && (fds[out_idx].revents & (POLLIN | POLLHUP | POLLERR))) {
                    int n = read_into(out_pipe[0], out_stdout, out_sz_stdout, &out_used);
                    if (n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK)) {
                        out_open = 0;
                        close(out_pipe[0]);
                    }
                }
                if (err_idx >= 0 && (fds[err_idx].revents & (POLLIN | POLLHUP | POLLERR))) {
                    int n = read_into(err_pipe[0], out_stderr, out_sz_stderr, &err_used);
                    if (n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK)) {
                        err_open = 0;
                        close(err_pipe[0]);
                    }
                }
            }
        } else if (!child_done) {
            usleep(20000);
        }

        if (child_done && nfds == 0) {
            break;
        }
        if (child_done && out_open) {
            int n = read_into(out_pipe[0], out_stdout, out_sz_stdout, &out_used);
            if (n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK)) {
                out_open = 0;
                close(out_pipe[0]);
            }
        }
        if (child_done && err_open) {
            int n = read_into(err_pipe[0], out_stderr, out_sz_stderr, &err_used);
            if (n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK)) {
                err_open = 0;
                close(err_pipe[0]);
            }
        }
    }

    if (!child_done) {
        waitpid(pid, &status, 0);
    }

    g_child_pid = -1;
    if (exit_code) {
        if (g_cancel) {
            *exit_code = 130;
        } else if (WIFEXITED(status)) {
            *exit_code = WEXITSTATUS(status);
        } else if (WIFSIGNALED(status)) {
            *exit_code = 128 + WTERMSIG(status);
        } else {
            *exit_code = 1;
        }
    }
    g_cancel = 0;
    return 0;
}
