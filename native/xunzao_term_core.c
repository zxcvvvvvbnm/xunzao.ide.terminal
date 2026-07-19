#include "xunzao_term_core.h"
#include <string.h>
#include <stdio.h>

static const char *const k_builtins[] = {
    "help", "clear", "pwd", "cd", "root", "pushd", "popd",
    "ls", "tree", "open", "reveal", "mkdir", "rmdir", "touch",
    "rm", "mv", "cp", "cat", "head", "tail", "wc", "grep", "find",
    "stat", "file", "du", "basename", "dirname", "realpath",
    "echo", "printf", "env", "export", "printenv", "unset",
    "test", "which", "type", "history", "git", "pkg", "apk", "tar", "run",
    "python", "python3", "node", "java", "javac", "adapt",
    "whoami", "date", "uname", "true", "false", "exit",
    NULL
};

const char *xunzao_term_core_version(void) {
    return "0.3.0-runtime";
}

int xunzao_term_complete(const char *prefix, char *out, unsigned out_sz) {
    if (!out || out_sz < 2) {
        return 0;
    }
    out[0] = '\0';
    if (!prefix) {
        prefix = "";
    }
    size_t plen = strlen(prefix);
    const char *matches[64];
    unsigned n = 0;
    for (unsigned i = 0; k_builtins[i] != NULL && n < 64; ++i) {
        const char *name = k_builtins[i];
        if (strncmp(name, prefix, plen) == 0) {
            matches[n++] = name;
        }
    }
    if (n == 0) {
        return 0;
    }
    if (n == 1) {
        strncpy(out, matches[0], out_sz - 1);
        out[out_sz - 1] = '\0';
        return 1;
    }
    /* 多匹配：找公共前缀 */
    size_t common = strlen(matches[0]);
    for (unsigned i = 1; i < n; ++i) {
        size_t j = 0;
        while (j < common && matches[0][j] && matches[i][j] && matches[0][j] == matches[i][j]) {
            ++j;
        }
        common = j;
    }
    if (common > plen) {
        size_t copy = common < (out_sz - 1) ? common : (out_sz - 1);
        memcpy(out, matches[0], copy);
        out[copy] = '\0';
        return 1; /* 当作可继续补全 */
    }
    /* 列出候选 */
    size_t used = 0;
    for (unsigned i = 0; i < n; ++i) {
        size_t len = strlen(matches[i]);
        if (used + len + 2 >= out_sz) {
            break;
        }
        if (used > 0) {
            out[used++] = ' ';
        }
        memcpy(out + used, matches[i], len);
        used += len;
        out[used] = '\0';
    }
    return 2;
}

static int append_json_escaped(char *out, unsigned out_sz, size_t *used, const char *s, size_t len) {
    if (*used + 1 >= out_sz) {
        return -1;
    }
    out[(*used)++] = '"';
    for (size_t i = 0; i < len; ++i) {
        unsigned char c = (unsigned char)s[i];
        if (c == '"' || c == '\\') {
            if (*used + 2 >= out_sz) {
                return -1;
            }
            out[(*used)++] = '\\';
            out[(*used)++] = (char)c;
        } else if (c < 0x20) {
            /* 控制字符跳过 */
            continue;
        } else {
            if (*used + 1 >= out_sz) {
                return -1;
            }
            out[(*used)++] = (char)c;
        }
    }
    if (*used + 1 >= out_sz) {
        return -1;
    }
    out[(*used)++] = '"';
    return 0;
}

int xunzao_term_tokenize(const char *line, char *out, unsigned out_sz) {
    if (!out || out_sz < 3) {
        return -1;
    }
    if (!line) {
        line = "";
    }
    size_t used = 0;
    out[used++] = '[';
    out[used] = '\0';
    int count = 0;
    const char *p = line;
    while (*p) {
        while (*p == ' ' || *p == '\t') {
            ++p;
        }
        if (!*p) {
            break;
        }
        char tok[256];
        size_t ti = 0;
        if (*p == '"' || *p == '\'') {
            char q = *p++;
            while (*p && *p != q && ti + 1 < sizeof(tok)) {
                tok[ti++] = *p++;
            }
            if (*p == q) {
                ++p;
            }
        } else {
            while (*p && *p != ' ' && *p != '\t' && ti + 1 < sizeof(tok)) {
                tok[ti++] = *p++;
            }
        }
        tok[ti] = '\0';
        if (count > 0) {
            if (used + 1 >= out_sz) {
                return -1;
            }
            out[used++] = ',';
        }
        if (append_json_escaped(out, out_sz, &used, tok, ti) != 0) {
            return -1;
        }
        out[used] = '\0';
        ++count;
    }
    if (used + 2 > out_sz) {
        return -1;
    }
    out[used++] = ']';
    out[used] = '\0';
    return count;
}

int xunzao_term_echo(int argc, const char *const *argv, char *out, unsigned out_sz, int *omit_nl) {
    if (!out || out_sz < 1) {
        return -1;
    }
    out[0] = '\0';
    if (omit_nl) {
        *omit_nl = 0;
    }
    int start = 0;
    if (argc > 0 && argv[0] && strcmp(argv[0], "-n") == 0) {
        if (omit_nl) {
            *omit_nl = 1;
        }
        start = 1;
    }
    size_t used = 0;
    for (int i = start; i < argc; ++i) {
        const char *s = argv[i] ? argv[i] : "";
        size_t len = strlen(s);
        if (i > start) {
            if (used + 1 >= out_sz) {
                return -1;
            }
            out[used++] = ' ';
        }
        if (used + len >= out_sz) {
            return -1;
        }
        memcpy(out + used, s, len);
        used += len;
        out[used] = '\0';
    }
    return 0;
}
