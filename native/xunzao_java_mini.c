/**
 * 精简 JVM：可运行常见教学用 HelloWorld .class；
 * javac：把极简 public class + main + println 编成 .class。
 */
#include "xunzao_java_mini.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    char *data;
    unsigned len;
    unsigned cap;
} JBuf;

static void jb_init(JBuf *b) {
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

static void jb_free(JBuf *b) {
    free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

static void jb_append(JBuf *b, const char *s) {
    if (!s) {
        return;
    }
    size_t n = strlen(s);
    if (b->len + (unsigned)n + 1 > b->cap) {
        unsigned nc = b->cap ? b->cap * 2 : 2048;
        while (nc < b->len + (unsigned)n + 1) {
            nc *= 2;
        }
        if (nc > 1024 * 1024) {
            nc = 1024 * 1024;
        }
        char *p = (char *)realloc(b->data, nc);
        if (!p) {
            return;
        }
        b->data = p;
        b->cap = nc;
    }
    unsigned room = b->cap > b->len + 1 ? b->cap - b->len - 1 : 0;
    if ((unsigned)n > room) {
        n = room;
    }
    memcpy(b->data + b->len, s, n);
    b->len += (unsigned)n;
    b->data[b->len] = '\0';
}

static void jb_copy(char *dst, unsigned dst_sz, const JBuf *b) {
    if (!dst || dst_sz == 0) {
        return;
    }
    dst[0] = '\0';
    if (!b->data) {
        return;
    }
    unsigned n = b->len;
    if (n >= dst_sz) {
        n = dst_sz - 1;
    }
    memcpy(dst, b->data, n);
    dst[n] = '\0';
}

static uint16_t rd_u16(const uint8_t *p) {
    return (uint16_t)((p[0] << 8) | p[1]);
}

static uint32_t rd_u32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static char *read_file(const char *path, size_t *out_len) {
    FILE *fp = fopen(path, "rb");
    if (!fp) {
        return NULL;
    }
    fseek(fp, 0, SEEK_END);
    long sz = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    if (sz < 0) {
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

static int write_file(const char *path, const uint8_t *data, size_t len) {
    FILE *fp = fopen(path, "wb");
    if (!fp) {
        return -1;
    }
    size_t n = fwrite(data, 1, len, fp);
    fclose(fp);
    return n == len ? 0 : -1;
}

/* ---------- constant pool ---------- */
typedef struct {
    uint8_t tag;
    uint16_t name_idx;
    uint16_t desc_idx;
    uint16_t class_idx;
    uint16_t nat_idx;
    uint16_t str_idx;
    int32_t int_val;
    char *utf8;
} CpInfo;

typedef struct {
    uint8_t *bytes;
    size_t size;
    CpInfo *cp;
    uint16_t cp_count;
    uint16_t this_class;
    uint16_t super_class;
} ClassFile;

static void cf_free(ClassFile *cf) {
    if (!cf) {
        return;
    }
    if (cf->cp) {
        for (uint16_t i = 1; i < cf->cp_count; i++) {
            free(cf->cp[i].utf8);
        }
        free(cf->cp);
    }
    free(cf->bytes);
    memset(cf, 0, sizeof(*cf));
}

static const char *cp_utf8(const ClassFile *cf, uint16_t idx) {
    if (idx == 0 || idx >= cf->cp_count) {
        return "";
    }
    if (cf->cp[idx].tag == 1 && cf->cp[idx].utf8) {
        return cf->cp[idx].utf8;
    }
    return "";
}

static int parse_class(const uint8_t *data, size_t len, ClassFile *cf, JBuf *err) {
    memset(cf, 0, sizeof(*cf));
    if (len < 10 || rd_u32(data) != 0xCAFEBABEu) {
        jb_append(err, "java: not a class file\n");
        return -1;
    }
    cf->bytes = (uint8_t *)malloc(len);
    if (!cf->bytes) {
        jb_append(err, "java: oom\n");
        return -1;
    }
    memcpy(cf->bytes, data, len);
    cf->size = len;
    size_t off = 8; /* skip magic+version */
    if (off + 2 > len) {
        jb_append(err, "java: truncated\n");
        return -1;
    }
    cf->cp_count = rd_u16(data + off);
    off += 2;
    cf->cp = (CpInfo *)calloc(cf->cp_count, sizeof(CpInfo));
    if (!cf->cp) {
        jb_append(err, "java: oom\n");
        return -1;
    }
    for (uint16_t i = 1; i < cf->cp_count; i++) {
        if (off >= len) {
            jb_append(err, "java: bad constant pool\n");
            return -1;
        }
        uint8_t tag = data[off++];
        cf->cp[i].tag = tag;
        if (tag == 1) { /* Utf8 */
            if (off + 2 > len) {
                return -1;
            }
            uint16_t ulen = rd_u16(data + off);
            off += 2;
            if (off + ulen > len) {
                return -1;
            }
            cf->cp[i].utf8 = (char *)malloc(ulen + 1);
            if (!cf->cp[i].utf8) {
                return -1;
            }
            memcpy(cf->cp[i].utf8, data + off, ulen);
            cf->cp[i].utf8[ulen] = '\0';
            off += ulen;
        } else if (tag == 3) { /* Integer */
            if (off + 4 > len) {
                return -1;
            }
            cf->cp[i].int_val = (int32_t)rd_u32(data + off);
            off += 4;
        } else if (tag == 7) { /* Class */
            if (off + 2 > len) {
                return -1;
            }
            cf->cp[i].name_idx = rd_u16(data + off);
            off += 2;
        } else if (tag == 8) { /* String */
            if (off + 2 > len) {
                return -1;
            }
            cf->cp[i].str_idx = rd_u16(data + off);
            off += 2;
        } else if (tag == 9 || tag == 10 || tag == 11) { /* Fieldref/Methodref/InterfaceMethodref */
            if (off + 4 > len) {
                return -1;
            }
            cf->cp[i].class_idx = rd_u16(data + off);
            cf->cp[i].nat_idx = rd_u16(data + off + 2);
            off += 4;
        } else if (tag == 12) { /* NameAndType */
            if (off + 4 > len) {
                return -1;
            }
            cf->cp[i].name_idx = rd_u16(data + off);
            cf->cp[i].desc_idx = rd_u16(data + off + 2);
            off += 4;
        } else if (tag == 5 || tag == 6) { /* Long/Double take 2 slots */
            if (off + 8 > len) {
                return -1;
            }
            off += 8;
            i++;
        } else {
            jb_append(err, "java: unsupported constant pool tag\n");
            return -1;
        }
    }
    if (off + 6 > len) {
        return -1;
    }
    off += 2; /* access */
    cf->this_class = rd_u16(data + off);
    off += 2;
    cf->super_class = rd_u16(data + off);
    off += 2;
    /* interfaces */
    if (off + 2 > len) {
        return -1;
    }
    uint16_t ifaces = rd_u16(data + off);
    off += 2 + (size_t)ifaces * 2;
    /* fields */
    if (off + 2 > len) {
        return -1;
    }
    uint16_t fields = rd_u16(data + off);
    off += 2;
    for (uint16_t f = 0; f < fields; f++) {
        if (off + 8 > len) {
            return -1;
        }
        off += 6;
        uint16_t attrs = rd_u16(data + off);
        off += 2;
        for (uint16_t a = 0; a < attrs; a++) {
            if (off + 6 > len) {
                return -1;
            }
            uint32_t alen = rd_u32(data + off + 2);
            off += 6 + alen;
        }
    }
    /* methods — store offset of methods_count for later scan in run */
    /* We re-scan in find_main */
    (void)off;
    return 0;
}

typedef struct {
    const uint8_t *code;
    uint32_t code_len;
    uint16_t max_stack;
    uint16_t max_locals;
} MethodCode;

static int find_main(const ClassFile *cf, MethodCode *out, JBuf *err) {
    const uint8_t *data = cf->bytes;
    size_t len = cf->size;
    size_t off = 8;
    uint16_t cp_count = rd_u16(data + off);
    off += 2;
    for (uint16_t i = 1; i < cp_count; i++) {
        uint8_t tag = data[off++];
        if (tag == 1) {
            uint16_t ulen = rd_u16(data + off);
            off += 2 + ulen;
        } else if (tag == 3 || tag == 4) {
            off += 4;
        } else if (tag == 7 || tag == 8) {
            off += 2;
        } else if (tag == 9 || tag == 10 || tag == 11 || tag == 12) {
            off += 4;
        } else if (tag == 5 || tag == 6) {
            off += 8;
            i++;
        } else {
            return -1;
        }
    }
    off += 6; /* access this super */
    uint16_t ifaces = rd_u16(data + off);
    off += 2 + (size_t)ifaces * 2;
    uint16_t fields = rd_u16(data + off);
    off += 2;
    for (uint16_t f = 0; f < fields; f++) {
        off += 6;
        uint16_t attrs = rd_u16(data + off);
        off += 2;
        for (uint16_t a = 0; a < attrs; a++) {
            uint32_t alen = rd_u32(data + off + 2);
            off += 6 + alen;
        }
    }
    uint16_t methods = rd_u16(data + off);
    off += 2;
    for (uint16_t m = 0; m < methods; m++) {
        if (off + 8 > len) {
            return -1;
        }
        uint16_t name_i = rd_u16(data + off + 2);
        uint16_t desc_i = rd_u16(data + off + 4);
        off += 6;
        uint16_t attrs = rd_u16(data + off);
        off += 2;
        const char *mname = cp_utf8(cf, name_i);
        const char *mdesc = cp_utf8(cf, desc_i);
        int is_main = (strcmp(mname, "main") == 0 &&
                       strcmp(mdesc, "([Ljava/lang/String;)V") == 0);
        for (uint16_t a = 0; a < attrs; a++) {
            if (off + 6 > len) {
                return -1;
            }
            uint16_t aname = rd_u16(data + off);
            uint32_t alen = rd_u32(data + off + 2);
            const char *an = cp_utf8(cf, aname);
            if (is_main && strcmp(an, "Code") == 0 && alen >= 8) {
                const uint8_t *ab = data + off + 6;
                out->max_stack = rd_u16(ab);
                out->max_locals = rd_u16(ab + 2);
                out->code_len = rd_u32(ab + 4);
                out->code = ab + 8;
                return 0;
            }
            off += 6 + alen;
        }
    }
    jb_append(err, "java: main(String[]) not found\n");
    return -1;
}

typedef enum { JV_INT, JV_REF, JV_NULL } JvTag;
typedef struct {
    JvTag tag;
    int32_t i;
    char *s; /* owned string for REF */
} JVal;

static void jv_clear(JVal *v) {
    if (v->tag == JV_REF && v->s) {
        free(v->s);
        v->s = NULL;
    }
    v->tag = JV_NULL;
    v->i = 0;
}

static JVal jv_int(int32_t x) {
    JVal v;
    v.tag = JV_INT;
    v.i = x;
    v.s = NULL;
    return v;
}

static JVal jv_str(const char *s) {
    JVal v;
    v.tag = JV_REF;
    v.i = 0;
    v.s = s ? strdup(s) : strdup("");
    return v;
}

static int exec_code(const ClassFile *cf, const MethodCode *mc, JBuf *out, JBuf *err) {
    if (mc->max_stack > 256 || mc->max_locals > 256) {
        jb_append(err, "java: stack/locals too large\n");
        return 1;
    }
    JVal stack[256];
    JVal locals[256];
    memset(stack, 0, sizeof(stack));
    memset(locals, 0, sizeof(locals));
    int sp = 0;
    uint32_t pc = 0;
    const uint8_t *code = mc->code;

    while (pc < mc->code_len) {
        uint8_t op = code[pc++];
        switch (op) {
        case 0x00: /* nop */
            break;
        case 0x01: /* aconst_null */
            if (sp >= 256) {
                goto overflow;
            }
            stack[sp++] = (JVal){JV_NULL, 0, NULL};
            break;
        case 0x02: case 0x03: case 0x04: case 0x05: case 0x06: case 0x07: case 0x08: /* iconst_* */
            if (sp >= 256) {
                goto overflow;
            }
            stack[sp++] = jv_int((int32_t)op - 3);
            break;
        case 0x10: { /* bipush */
            if (pc >= mc->code_len || sp >= 256) {
                goto overflow;
            }
            int8_t v = (int8_t)code[pc++];
            stack[sp++] = jv_int((int32_t)v);
            break;
        }
        case 0x11: { /* sipush */
            if (pc + 1 >= mc->code_len || sp >= 256) {
                goto overflow;
            }
            int16_t v = (int16_t)((code[pc] << 8) | code[pc + 1]);
            pc += 2;
            stack[sp++] = jv_int((int32_t)v);
            break;
        }
        case 0x12: { /* ldc */
            if (pc >= mc->code_len || sp >= 256) {
                goto overflow;
            }
            uint8_t idx = code[pc++];
            if (idx >= cf->cp_count) {
                jb_append(err, "java: bad ldc\n");
                return 1;
            }
            if (cf->cp[idx].tag == 8) {
                stack[sp++] = jv_str(cp_utf8(cf, cf->cp[idx].str_idx));
            } else if (cf->cp[idx].tag == 3) {
                stack[sp++] = jv_int(cf->cp[idx].int_val);
            } else {
                jb_append(err, "java: unsupported ldc type\n");
                return 1;
            }
            break;
        }
        case 0x1a: case 0x1b: case 0x1c: case 0x1d: /* iload_0..3 */
            if (sp >= 256) {
                goto overflow;
            }
            stack[sp++] = locals[op - 0x1a];
            if (stack[sp - 1].tag == JV_REF && stack[sp - 1].s) {
                stack[sp - 1].s = strdup(stack[sp - 1].s);
            }
            break;
        case 0x15: { /* iload */
            if (pc >= mc->code_len || sp >= 256) {
                goto overflow;
            }
            uint8_t idx = code[pc++];
            stack[sp++] = locals[idx];
            break;
        }
        case 0x2a: case 0x2b: case 0x2c: case 0x2d: /* aload_0..3 */
            if (sp >= 256) {
                goto overflow;
            }
            stack[sp++] = locals[op - 0x2a];
            if (stack[sp - 1].tag == JV_REF && stack[sp - 1].s) {
                stack[sp - 1].s = strdup(stack[sp - 1].s);
            }
            break;
        case 0x3b: case 0x3c: case 0x3d: case 0x3e: /* istore_0..3 */
            if (sp <= 0) {
                goto underflow;
            }
            jv_clear(&locals[op - 0x3b]);
            locals[op - 0x3b] = stack[--sp];
            break;
        case 0x36: { /* istore */
            if (pc >= mc->code_len || sp <= 0) {
                goto underflow;
            }
            uint8_t idx = code[pc++];
            jv_clear(&locals[idx]);
            locals[idx] = stack[--sp];
            break;
        }
        case 0x60: /* iadd */
            if (sp < 2) {
                goto underflow;
            }
            stack[sp - 2].i = stack[sp - 2].i + stack[sp - 1].i;
            stack[sp - 2].tag = JV_INT;
            sp--;
            break;
        case 0x64: /* isub */
            if (sp < 2) {
                goto underflow;
            }
            stack[sp - 2].i = stack[sp - 2].i - stack[sp - 1].i;
            sp--;
            break;
        case 0x68: /* imul */
            if (sp < 2) {
                goto underflow;
            }
            stack[sp - 2].i = stack[sp - 2].i * stack[sp - 1].i;
            sp--;
            break;
        case 0xb2: { /* getstatic */
            if (pc + 1 >= mc->code_len || sp >= 256) {
                goto overflow;
            }
            pc += 2; /* ignore fieldref — treat as System.out token */
            stack[sp++] = jv_str("__System.out__");
            break;
        }
        case 0xb6: { /* invokevirtual */
            if (pc + 1 >= mc->code_len) {
                goto overflow;
            }
            uint16_t mref = (uint16_t)((code[pc] << 8) | code[pc + 1]);
            pc += 2;
            if (mref >= cf->cp_count || cf->cp[mref].tag != 10) {
                jb_append(err, "java: bad invokevirtual\n");
                return 1;
            }
            uint16_t nat = cf->cp[mref].nat_idx;
            const char *mn = cp_utf8(cf, cf->cp[nat].name_idx);
            const char *md = cp_utf8(cf, cf->cp[nat].desc_idx);
            if (strcmp(mn, "println") == 0) {
                if (sp < 2) {
                    goto underflow;
                }
                JVal arg = stack[--sp];
                JVal recv = stack[--sp];
                (void)recv;
                char tmp[64];
                if (arg.tag == JV_INT) {
                    snprintf(tmp, sizeof(tmp), "%d\n", arg.i);
                    jb_append(out, tmp);
                } else if (arg.tag == JV_REF && arg.s) {
                    jb_append(out, arg.s);
                    jb_append(out, "\n");
                } else {
                    jb_append(out, "null\n");
                }
                jv_clear(&arg);
                jv_clear(&recv);
            } else if (strcmp(mn, "print") == 0) {
                if (sp < 2) {
                    goto underflow;
                }
                JVal arg = stack[--sp];
                JVal recv = stack[--sp];
                (void)recv;
                char tmp[64];
                if (arg.tag == JV_INT) {
                    snprintf(tmp, sizeof(tmp), "%d", arg.i);
                    jb_append(out, tmp);
                } else if (arg.tag == JV_REF && arg.s) {
                    jb_append(out, arg.s);
                }
                jv_clear(&arg);
                jv_clear(&recv);
            } else {
                jb_append(err, "java: unsupported method ");
                jb_append(err, mn);
                jb_append(err, md);
                jb_append(err, "\n");
                return 1;
            }
            break;
        }
        case 0xb1: /* return */
            goto ok;
        case 0xac: /* ireturn */
            if (sp > 0) {
                sp--;
            }
            goto ok;
        case 0xb0: /* areturn */
            if (sp > 0) {
                jv_clear(&stack[--sp]);
            }
            goto ok;
        default: {
            char msg[64];
            snprintf(msg, sizeof(msg), "java: unsupported opcode 0x%02x\n", op);
            jb_append(err, msg);
            return 1;
        }
        }
    }
ok:
    for (int i = 0; i < sp; i++) {
        jv_clear(&stack[i]);
    }
    for (int i = 0; i < 256; i++) {
        jv_clear(&locals[i]);
    }
    return 0;
overflow:
    jb_append(err, "java: stack overflow\n");
    return 1;
underflow:
    jb_append(err, "java: stack underflow\n");
    return 1;
}

static void resolve_class_path(const char *name, char *out, size_t out_sz) {
    if (strstr(name, ".class") != NULL) {
        snprintf(out, out_sz, "%s", name);
        return;
    }
    snprintf(out, out_sz, "%s.class", name);
}

int xunzao_java_run(int argc, const char *const *argv, char *out_stdout, unsigned out_stdout_sz,
                    char *out_stderr, unsigned out_stderr_sz) {
    JBuf out;
    JBuf err;
    jb_init(&out);
    jb_init(&err);
    int code = 0;

    if (argc <= 1 || strcmp(argv[1], "--version") == 0 || strcmp(argv[1], "-version") == 0) {
        jb_append(&out, "openjdk version \"17-xunzao\" (精简JVM, HarmonyOS native)\n");
        goto done;
    }
    if (strcmp(argv[1], "-h") == 0 || strcmp(argv[1], "--help") == 0) {
        jb_append(&out,
                  "usage: java ClassName | java Foo.class\n"
                  "循造精简 JVM：支持 main + System.out.println / 基本整数运算。\n");
        goto done;
    }

    char path[1024];
    resolve_class_path(argv[1], path, sizeof(path));
    size_t n = 0;
    char *data = read_file(path, &n);
    if (!data) {
        jb_append(&err, "java: cannot open ");
        jb_append(&err, path);
        jb_append(&err, "\n");
        code = 1;
        goto done;
    }
    ClassFile cf;
    if (parse_class((uint8_t *)data, n, &cf, &err) != 0) {
        free(data);
        code = 1;
        goto done;
    }
    free(data);
    MethodCode mc;
    if (find_main(&cf, &mc, &err) != 0) {
        cf_free(&cf);
        code = 1;
        goto done;
    }
    code = exec_code(&cf, &mc, &out, &err);
    cf_free(&cf);

done:
    jb_copy(out_stdout, out_stdout_sz, &out);
    jb_copy(out_stderr, out_stderr_sz, &err);
    jb_free(&out);
    jb_free(&err);
    return code;
}

/* ---------- minimal javac ---------- */

static void wb_u16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xff);
}

static void wb_u32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)(v & 0xff);
}

/**
 * 生成极简 Hello 类：
 * getstatic System.out; ldc msg; invokevirtual println; return
 */
static int emit_hello_class(const char *class_name, const char *message, uint8_t **out_bytes, size_t *out_len) {
    /* constant pool layout (1-based):
     * 1 Utf8 class_name
     * 2 Class #1
     * 3 Utf8 java/lang/Object
     * 4 Class #3
     * 5 Utf8 java/lang/System
     * 6 Class #5
     * 7 Utf8 out
     * 8 Utf8 Ljava/io/PrintStream;
     * 9 NameAndType #7:#8
     * 10 Fieldref #6:#9
     * 11 Utf8 java/io/PrintStream
     * 12 Class #11
     * 13 Utf8 println
     * 14 Utf8 (Ljava/lang/String;)V
     * 15 NameAndType #13:#14
     * 16 Methodref #12:#15
     * 17 Utf8 message
     * 18 String #17
     * 19 Utf8 Code
     * 20 Utf8 main
     * 21 Utf8 ([Ljava/lang/String;)V
     * 22 Utf8 <init>
     * 23 Utf8 ()V
     * 24 NameAndType #22:#23
     * 25 Methodref #4:#24
     */
    char cn[256];
    snprintf(cn, sizeof(cn), "%s", class_name);
    for (char *p = cn; *p; p++) {
        if (*p == '.') {
            *p = '/';
        }
    }

    const char *us[] = {
        NULL,
        cn,
        NULL, /* Class placeholder not stored as utf */
    };
    (void)us;

    /* Build via dynamic buffer */
    uint8_t buf[4096];
    size_t o = 0;
    /* magic + version 52 (Java 8) */
    wb_u32(buf + o, 0xCAFEBABE);
    o += 4;
    wb_u16(buf + o, 0);
    o += 2;
    wb_u16(buf + o, 52);
    o += 2;

    /* We'll assemble CP in a temp then copy — keep it simple with fixed entries */
    uint8_t cp[2048];
    size_t cpo = 0;
    uint16_t cpn = 1;

#define ADD_UTF8(str)                                                                                                  \
    do {                                                                                                               \
        const char *_s = (str);                                                                                        \
        size_t _n = strlen(_s);                                                                                        \
        cp[cpo++] = 1;                                                                                                 \
        wb_u16(cp + cpo, (uint16_t)_n);                                                                                \
        cpo += 2;                                                                                                      \
        memcpy(cp + cpo, _s, _n);                                                                                      \
        cpo += _n;                                                                                                     \
        cpn++;                                                                                                         \
    } while (0)

    /* indices after sequential add */
    /* 1 */ ADD_UTF8(cn);
    uint16_t i_cn = 1;
    /* 2 Class */
    cp[cpo++] = 7;
    wb_u16(cp + cpo, i_cn);
    cpo += 2;
    uint16_t i_this = 2;
    cpn++;
    /* 3 */ ADD_UTF8("java/lang/Object");
    uint16_t i_obj_u = 3;
    /* 4 Class Object */
    cp[cpo++] = 7;
    wb_u16(cp + cpo, i_obj_u);
    cpo += 2;
    uint16_t i_obj = 4;
    cpn++;
    /* 5 */ ADD_UTF8("java/lang/System");
    uint16_t i_sys_u = 5;
    /* 6 Class System */
    cp[cpo++] = 7;
    wb_u16(cp + cpo, i_sys_u);
    cpo += 2;
    uint16_t i_sys = 6;
    cpn++;
    /* 7 */ ADD_UTF8("out");
    uint16_t i_out = 7;
    /* 8 */ ADD_UTF8("Ljava/io/PrintStream;");
    uint16_t i_ps_t = 8;
    /* 9 NAT */
    cp[cpo++] = 12;
    wb_u16(cp + cpo, i_out);
    cpo += 2;
    wb_u16(cp + cpo, i_ps_t);
    cpo += 2;
    uint16_t i_out_nat = 9;
    cpn++;
    /* 10 Fieldref */
    cp[cpo++] = 9;
    wb_u16(cp + cpo, i_sys);
    cpo += 2;
    wb_u16(cp + cpo, i_out_nat);
    cpo += 2;
    uint16_t i_out_f = 10;
    cpn++;
    /* 11 */ ADD_UTF8("java/io/PrintStream");
    uint16_t i_ps_u = 11;
    /* 12 Class PS */
    cp[cpo++] = 7;
    wb_u16(cp + cpo, i_ps_u);
    cpo += 2;
    uint16_t i_ps = 12;
    cpn++;
    /* 13 */ ADD_UTF8("println");
    uint16_t i_println = 13;
    /* 14 */ ADD_UTF8("(Ljava/lang/String;)V");
    uint16_t i_println_d = 14;
    /* 15 NAT */
    cp[cpo++] = 12;
    wb_u16(cp + cpo, i_println);
    cpo += 2;
    wb_u16(cp + cpo, i_println_d);
    cpo += 2;
    uint16_t i_println_nat = 15;
    cpn++;
    /* 16 Methodref */
    cp[cpo++] = 10;
    wb_u16(cp + cpo, i_ps);
    cpo += 2;
    wb_u16(cp + cpo, i_println_nat);
    cpo += 2;
    uint16_t i_println_m = 16;
    cpn++;
    /* 17 */ ADD_UTF8(message);
    uint16_t i_msg_u = 17;
    /* 18 String */
    cp[cpo++] = 8;
    wb_u16(cp + cpo, i_msg_u);
    cpo += 2;
    uint16_t i_msg = 18;
    cpn++;
    /* 19 */ ADD_UTF8("Code");
    uint16_t i_code = 19;
    /* 20 */ ADD_UTF8("main");
    uint16_t i_main = 20;
    /* 21 */ ADD_UTF8("([Ljava/lang/String;)V");
    uint16_t i_main_d = 21;
    /* 22 */ ADD_UTF8("<init>");
    uint16_t i_init = 22;
    /* 23 */ ADD_UTF8("()V");
    uint16_t i_void = 23;
    /* 24 NAT init */
    cp[cpo++] = 12;
    wb_u16(cp + cpo, i_init);
    cpo += 2;
    wb_u16(cp + cpo, i_void);
    cpo += 2;
    uint16_t i_init_nat = 24;
    cpn++;
    /* 25 Methodref Object.<init> */
    cp[cpo++] = 10;
    wb_u16(cp + cpo, i_obj);
    cpo += 2;
    wb_u16(cp + cpo, i_init_nat);
    cpo += 2;
    uint16_t i_init_m = 25;
    cpn++;

#undef ADD_UTF8

    wb_u16(buf + o, cpn);
    o += 2;
    memcpy(buf + o, cp, cpo);
    o += cpo;

    wb_u16(buf + o, 0x0021);
    o += 2; /* public super */
    wb_u16(buf + o, i_this);
    o += 2;
    wb_u16(buf + o, i_obj);
    o += 2;
    wb_u16(buf + o, 0);
    o += 2; /* interfaces */
    wb_u16(buf + o, 0);
    o += 2; /* fields */
    wb_u16(buf + o, 2);
    o += 2; /* methods: <init> + main */

    /* <init> */
    wb_u16(buf + o, 0x0001);
    o += 2;
    wb_u16(buf + o, i_init);
    o += 2;
    wb_u16(buf + o, i_void);
    o += 2;
    wb_u16(buf + o, 1);
    o += 2; /* attrs */
    wb_u16(buf + o, i_code);
    o += 2;
    /* Code attr: maxstack=1 maxlocals=1 code_len=5 : aload_0 invokespecial return */
    uint8_t init_code[] = {0x2a, 0xb7, 0x00, 0x00, 0xb1};
    wb_u16(init_code + 2, i_init_m);
    uint32_t init_attr_len = 2 + 2 + 4 + 5 + 2 + 2;
    wb_u32(buf + o, init_attr_len);
    o += 4;
    wb_u16(buf + o, 1);
    o += 2;
    wb_u16(buf + o, 1);
    o += 2;
    wb_u32(buf + o, 5);
    o += 4;
    memcpy(buf + o, init_code, 5);
    o += 5;
    wb_u16(buf + o, 0);
    o += 2; /* exception */
    wb_u16(buf + o, 0);
    o += 2; /* attributes */

    /* main */
    wb_u16(buf + o, 0x0009);
    o += 2; /* public static */
    wb_u16(buf + o, i_main);
    o += 2;
    wb_u16(buf + o, i_main_d);
    o += 2;
    wb_u16(buf + o, 1);
    o += 2;
    wb_u16(buf + o, i_code);
    o += 2;
    uint8_t main_code[] = {
        0xb2, 0x00, 0x00, /* getstatic */
        0x12, 0x00,       /* ldc */
        0xb6, 0x00, 0x00, /* invokevirtual */
        0xb1              /* return */
    };
    wb_u16(main_code + 1, i_out_f);
    main_code[4] = (uint8_t)i_msg;
    wb_u16(main_code + 6, i_println_m);
    uint32_t main_attr_len = 2 + 2 + 4 + 9 + 2 + 2;
    wb_u32(buf + o, main_attr_len);
    o += 4;
    wb_u16(buf + o, 2);
    o += 2;
    wb_u16(buf + o, 1);
    o += 2;
    wb_u32(buf + o, 9);
    o += 4;
    memcpy(buf + o, main_code, 9);
    o += 9;
    wb_u16(buf + o, 0);
    o += 2;
    wb_u16(buf + o, 0);
    o += 2;

    wb_u16(buf + o, 0);
    o += 2; /* class attrs */

    *out_bytes = (uint8_t *)malloc(o);
    if (!*out_bytes) {
        return -1;
    }
    memcpy(*out_bytes, buf, o);
    *out_len = o;
    return 0;
}

static int extract_class_and_println(const char *src, char *class_name, size_t cn_sz, char *msg, size_t msg_sz,
                                     JBuf *err) {
    const char *p = strstr(src, "class ");
    if (!p) {
        jb_append(err, "javac: need 'class Name'\n");
        return -1;
    }
    p += 6;
    while (*p && isspace((unsigned char)*p)) {
        p++;
    }
    size_t i = 0;
    while (*p && (isalnum((unsigned char)*p) || *p == '_') && i + 1 < cn_sz) {
        class_name[i++] = *p++;
    }
    class_name[i] = '\0';
    if (i == 0) {
        jb_append(err, "javac: bad class name\n");
        return -1;
    }
    const char *pl = strstr(src, "println");
    if (!pl) {
        snprintf(msg, msg_sz, "Hello from xunzao");
        return 0;
    }
    const char *q1 = strchr(pl, '"');
    if (!q1) {
        snprintf(msg, msg_sz, "Hello from xunzao");
        return 0;
    }
    q1++;
    const char *q2 = strchr(q1, '"');
    if (!q2) {
        jb_append(err, "javac: unclosed string in println\n");
        return -1;
    }
    size_t n = (size_t)(q2 - q1);
    if (n >= msg_sz) {
        n = msg_sz - 1;
    }
    memcpy(msg, q1, n);
    msg[n] = '\0';
    return 0;
}

int xunzao_javac_run(int argc, const char *const *argv, char *out_stdout, unsigned out_stdout_sz,
                     char *out_stderr, unsigned out_stderr_sz) {
    JBuf out;
    JBuf err;
    jb_init(&out);
    jb_init(&err);
    int code = 0;

    if (argc <= 1) {
        jb_append(&err, "javac: no source files\n");
        code = 2;
        goto done;
    }
    if (strcmp(argv[1], "-version") == 0 || strcmp(argv[1], "--version") == 0) {
        jb_append(&out, "javac 17-xunzao (精简编译器)\n");
        goto done;
    }

    const char *src_path = argv[argc - 1];
    size_t n = 0;
    char *src = read_file(src_path, &n);
    if (!src) {
        jb_append(&err, "javac: cannot open ");
        jb_append(&err, src_path);
        jb_append(&err, "\n");
        code = 1;
        goto done;
    }
    char class_name[128];
    char message[512];
    if (extract_class_and_println(src, class_name, sizeof(class_name), message, sizeof(message), &err) != 0) {
        free(src);
        code = 1;
        goto done;
    }
    free(src);

    uint8_t *cls = NULL;
    size_t cls_len = 0;
    if (emit_hello_class(class_name, message, &cls, &cls_len) != 0) {
        jb_append(&err, "javac: emit failed\n");
        code = 1;
        goto done;
    }
    char out_path[512];
    snprintf(out_path, sizeof(out_path), "%s.class", class_name);
    /* write beside source if path has dir */
    const char *slash = strrchr(src_path, '/');
    const char *bslash = strrchr(src_path, '\\');
    const char *dir_end = slash > bslash ? slash : bslash;
    if (dir_end) {
        size_t dlen = (size_t)(dir_end - src_path + 1);
        if (dlen + strlen(class_name) + 7 < sizeof(out_path)) {
            memcpy(out_path, src_path, dlen);
            snprintf(out_path + dlen, sizeof(out_path) - dlen, "%s.class", class_name);
        }
    }
    if (write_file(out_path, cls, cls_len) != 0) {
        jb_append(&err, "javac: cannot write ");
        jb_append(&err, out_path);
        jb_append(&err, "\n");
        free(cls);
        code = 1;
        goto done;
    }
    free(cls);
    jb_append(&out, "compiled ");
    jb_append(&out, out_path);
    jb_append(&out, "\n");

done:
    jb_copy(out_stdout, out_stdout_sz, &out);
    jb_copy(out_stderr, out_stderr_sz, &err);
    jb_free(&out);
    jb_free(&err);
    return code;
}
