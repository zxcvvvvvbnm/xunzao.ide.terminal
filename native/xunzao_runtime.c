/**
 * 鸿蒙内置 Python(pocketpy) / Node(QuickJS) 运行入口。
 */
#include "xunzao_runtime.h"
#include "xunzao_java_mini.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>

#define PK_ENABLE_THREADS 0
#include "pocketpy.h"

#include "quickjs.h"

typedef struct {
    char *data;
    unsigned len;
    unsigned cap;
} XzBuf;

static void xz_buf_init(XzBuf *b) {
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

static void xz_buf_free(XzBuf *b) {
    free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

static void xz_buf_append(XzBuf *b, const char *s) {
    if (!s) {
        return;
    }
    size_t n = strlen(s);
    if (n == 0) {
        return;
    }
    if (b->len + (unsigned)n + 1 > b->cap) {
        unsigned nc = b->cap == 0 ? 4096 : b->cap;
        while (nc < b->len + (unsigned)n + 1) {
            nc *= 2;
            if (nc > 2 * 1024 * 1024) {
                nc = 2 * 1024 * 1024;
                break;
            }
        }
        char *p = (char *)realloc(b->data, nc);
        if (!p) {
            return;
        }
        b->data = p;
        b->cap = nc;
    }
    unsigned room = b->cap - b->len - 1;
    if ((unsigned)n > room) {
        n = room;
    }
    memcpy(b->data + b->len, s, n);
    b->len += (unsigned)n;
    b->data[b->len] = '\0';
}

static void xz_copy_out(char *dst, unsigned dst_sz, const XzBuf *b) {
    if (!dst || dst_sz == 0) {
        return;
    }
    dst[0] = '\0';
    if (!b->data || b->len == 0) {
        return;
    }
    unsigned n = b->len;
    if (n >= dst_sz) {
        n = dst_sz - 1;
    }
    memcpy(dst, b->data, n);
    dst[n] = '\0';
}

static XzBuf g_py_out;
static XzBuf g_py_err;

static void py_print_cb(const char *s) {
    xz_buf_append(&g_py_out, s);
}

static void py_flush_cb(void) {
}

static char *read_file_all(const char *path, size_t *out_len) {
    FILE *fp = fopen(path, "rb");
    if (!fp) {
        return NULL;
    }
    if (fseek(fp, 0, SEEK_END) != 0) {
        fclose(fp);
        return NULL;
    }
    long sz = ftell(fp);
    if (sz < 0) {
        fclose(fp);
        return NULL;
    }
    if (fseek(fp, 0, SEEK_SET) != 0) {
        fclose(fp);
        return NULL;
    }
    char *buf = (char *)malloc((size_t)sz + 1);
    if (!buf) {
        fclose(fp);
        return NULL;
    }
    size_t n = fread(buf, 1, (size_t)sz, fp);
    fclose(fp);
    buf[n] = '\0';
    if (out_len) {
        *out_len = n;
    }
    return buf;
}

static int run_python(int argc, const char *const *argv, char *out_stdout, unsigned out_stdout_sz,
                      char *out_stderr, unsigned out_stderr_sz) {
    xz_buf_init(&g_py_out);
    xz_buf_init(&g_py_err);

    static int py_inited = 0;
    if (!py_inited) {
        py_initialize();
        py_inited = 1;
    } else {
        py_resetvm();
    }
    py_Callbacks *cb = py_callbacks();
    cb->print = py_print_cb;
    cb->flush = py_flush_cb;

    int exit_code = 0;
    if (argc <= 1) {
        xz_buf_append(&g_py_out, "Python ");
        xz_buf_append(&g_py_out, PK_VERSION);
        xz_buf_append(&g_py_out, " (pocketpy, HarmonyOS native)\n");
        goto done;
    }

    /* rebuild argv for sys.argv */
    char **av = (char **)malloc(sizeof(char *) * (size_t)argc);
    if (!av) {
        xz_buf_append(&g_py_err, "python: out of memory\n");
        exit_code = 1;
        goto done;
    }
    for (int i = 0; i < argc; i++) {
        av[i] = (char *)argv[i];
    }

    if (strcmp(argv[1], "--version") == 0 || strcmp(argv[1], "-V") == 0) {
        xz_buf_append(&g_py_out, "Python ");
        xz_buf_append(&g_py_out, PK_VERSION);
        xz_buf_append(&g_py_out, " (pocketpy)\n");
        free(av);
        goto done;
    }

    if (strcmp(argv[1], "-c") == 0) {
        if (argc < 3) {
            xz_buf_append(&g_py_err, "python: -c requires an argument\n");
            exit_code = 2;
            free(av);
            goto done;
        }
        /* sys.argv = ['-c', ...rest] */
        py_sys_setargv(argc - 1, av + 1);
        if (!py_exec(argv[2], "<string>", EXEC_MODE, NULL)) {
            char *exc = py_formatexc();
            if (exc) {
                xz_buf_append(&g_py_err, exc);
                py_free(exc);
            }
            py_clearexc(NULL);
            exit_code = 1;
        }
        free(av);
        goto done;
    }

    if (strcmp(argv[1], "-h") == 0 || strcmp(argv[1], "--help") == 0) {
        xz_buf_append(&g_py_out,
                      "usage: python [file.py] | python -c code | python --version\n"
                      "循造内置 pocketpy（鸿蒙 ABI），非 CPython Linux 包。\n");
        free(av);
        goto done;
    }

    /* script file */
    const char *path = argv[1];
    size_t len = 0;
    char *src = read_file_all(path, &len);
    if (!src) {
        xz_buf_append(&g_py_err, "python: cannot open file '");
        xz_buf_append(&g_py_err, path);
        xz_buf_append(&g_py_err, "'\n");
        exit_code = 2;
        free(av);
        goto done;
    }
    py_sys_setargv(argc - 1, av + 1);
    if (!py_exec(src, path, EXEC_MODE, NULL)) {
        char *exc = py_formatexc();
        if (exc) {
            xz_buf_append(&g_py_err, exc);
            py_free(exc);
        }
        py_clearexc(NULL);
        exit_code = 1;
    }
    free(src);
    free(av);

done:
    xz_copy_out(out_stdout, out_stdout_sz, &g_py_out);
    xz_copy_out(out_stderr, out_stderr_sz, &g_py_err);
    xz_buf_free(&g_py_out);
    xz_buf_free(&g_py_err);
    return exit_code;
}

static XzBuf g_js_out;
static XzBuf g_js_err;

static JSValue js_print(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    for (int i = 0; i < argc; i++) {
        if (i > 0) {
            xz_buf_append(&g_js_out, " ");
        }
        const char *str = JS_ToCString(ctx, argv[i]);
        if (str) {
            xz_buf_append(&g_js_out, str);
            JS_FreeCString(ctx, str);
        }
    }
    xz_buf_append(&g_js_out, "\n");
    return JS_UNDEFINED;
}

static void js_dump_exception(JSContext *ctx) {
    JSValue exc = JS_GetException(ctx);
    const char *s = JS_ToCString(ctx, exc);
    if (s) {
        xz_buf_append(&g_js_err, s);
        xz_buf_append(&g_js_err, "\n");
        JS_FreeCString(ctx, s);
    }
    JS_FreeValue(ctx, exc);
}

static void js_install_console(JSContext *ctx) {
    JSValue global = JS_GetGlobalObject(ctx);
    JSValue console = JS_NewObject(ctx);
    JS_SetPropertyStr(ctx, console, "log", JS_NewCFunction(ctx, js_print, "log", 1));
    JS_SetPropertyStr(ctx, console, "info", JS_NewCFunction(ctx, js_print, "info", 1));
    JS_SetPropertyStr(ctx, console, "warn", JS_NewCFunction(ctx, js_print, "warn", 1));
    JS_SetPropertyStr(ctx, console, "error", JS_NewCFunction(ctx, js_print, "error", 1));
    JS_SetPropertyStr(ctx, global, "console", console);
    JS_SetPropertyStr(ctx, global, "print", JS_NewCFunction(ctx, js_print, "print", 1));
    JS_FreeValue(ctx, global);
}

static int run_node(int argc, const char *const *argv, char *out_stdout, unsigned out_stdout_sz,
                    char *out_stderr, unsigned out_stderr_sz) {
    xz_buf_init(&g_js_out);
    xz_buf_init(&g_js_err);
    int exit_code = 0;

    if (argc <= 1) {
        xz_buf_append(&g_js_out, "Welcome to Node.js (QuickJS on HarmonyOS)\n");
        xz_buf_append(&g_js_out, "usage: node file.js | node -e code | node --version\n");
        goto done;
    }
    if (strcmp(argv[1], "--version") == 0 || strcmp(argv[1], "-v") == 0) {
        xz_buf_append(&g_js_out, "v22.0.0-xunzao-quickjs\n");
        goto done;
    }
    if (strcmp(argv[1], "-h") == 0 || strcmp(argv[1], "--help") == 0) {
        xz_buf_append(&g_js_out,
                      "usage: node [file.js] | node -e code\n"
                      "循造内置 QuickJS（鸿蒙 ABI）。无 npm 原生插件；console.log 可用。\n");
        goto done;
    }

    const char *code = NULL;
    char *owned = NULL;
    const char *filename = "<eval>";

    if (strcmp(argv[1], "-e") == 0 || strcmp(argv[1], "--eval") == 0) {
        if (argc < 3) {
            xz_buf_append(&g_js_err, "node: -e requires an argument\n");
            exit_code = 2;
            goto done;
        }
        code = argv[2];
        filename = "<eval>";
    } else {
        filename = argv[1];
        size_t len = 0;
        owned = read_file_all(filename, &len);
        if (!owned) {
            xz_buf_append(&g_js_err, "node: cannot open file '");
            xz_buf_append(&g_js_err, filename);
            xz_buf_append(&g_js_err, "'\n");
            exit_code = 2;
            goto done;
        }
        code = owned;
    }

    JSRuntime *rt = JS_NewRuntime();
    if (!rt) {
        xz_buf_append(&g_js_err, "node: JS_NewRuntime failed\n");
        exit_code = 1;
        free(owned);
        goto done;
    }
    JSContext *ctx = JS_NewContext(rt);
    if (!ctx) {
        xz_buf_append(&g_js_err, "node: JS_NewContext failed\n");
        JS_FreeRuntime(rt);
        exit_code = 1;
        free(owned);
        goto done;
    }
    js_install_console(ctx);

    /* process.argv lite */
    {
        JSValue global = JS_GetGlobalObject(ctx);
        JSValue process = JS_NewObject(ctx);
        JSValue jargv = JS_NewArray(ctx);
        for (int i = 0; i < argc; i++) {
            JS_SetPropertyUint32(ctx, jargv, (uint32_t)i, JS_NewString(ctx, argv[i]));
        }
        JS_SetPropertyStr(ctx, process, "argv", jargv);
        JS_SetPropertyStr(ctx, process, "version", JS_NewString(ctx, "v22.0.0-xunzao-quickjs"));
        JS_SetPropertyStr(ctx, global, "process", process);
        JS_FreeValue(ctx, global);
    }

    JSValue result = JS_Eval(ctx, code, strlen(code), filename, JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(result)) {
        js_dump_exception(ctx);
        exit_code = 1;
    }
    JS_FreeValue(ctx, result);
    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    free(owned);

done:
    xz_copy_out(out_stdout, out_stdout_sz, &g_js_out);
    xz_copy_out(out_stderr, out_stderr_sz, &g_js_err);
    xz_buf_free(&g_js_out);
    xz_buf_free(&g_js_err);
    return exit_code;
}

const char *xunzao_runtime_banner(void) {
    return "内置运行时(鸿蒙 ABI): python(pocketpy) / node(QuickJS) / java(精简JVM)";
}

int xunzao_runtime_exec(const char *kind,
                        int argc,
                        const char *const *argv,
                        char *out_stdout,
                        unsigned out_stdout_sz,
                        char *out_stderr,
                        unsigned out_stderr_sz) {
    if (out_stdout && out_stdout_sz > 0) {
        out_stdout[0] = '\0';
    }
    if (out_stderr && out_stderr_sz > 0) {
        out_stderr[0] = '\0';
    }
    if (!kind) {
        if (out_stderr && out_stderr_sz > 0) {
            snprintf(out_stderr, out_stderr_sz, "runtime: missing kind\n");
        }
        return 2;
    }
    if (strcmp(kind, "python") == 0 || strcmp(kind, "python3") == 0) {
        return run_python(argc, argv, out_stdout, out_stdout_sz, out_stderr, out_stderr_sz);
    }
    if (strcmp(kind, "node") == 0 || strcmp(kind, "nodejs") == 0) {
        return run_node(argc, argv, out_stdout, out_stdout_sz, out_stderr, out_stderr_sz);
    }
    if (strcmp(kind, "java") == 0) {
        return xunzao_java_run(argc, argv, out_stdout, out_stdout_sz, out_stderr, out_stderr_sz);
    }
    if (strcmp(kind, "javac") == 0) {
        return xunzao_javac_run(argc, argv, out_stdout, out_stdout_sz, out_stderr, out_stderr_sz);
    }
    if (out_stderr && out_stderr_sz > 0) {
        snprintf(out_stderr, out_stderr_sz, "runtime: unknown kind '%s'\n", kind);
    }
    return 2;
}
