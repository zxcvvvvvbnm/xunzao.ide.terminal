#include "xunzao_elf_inspect.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdarg.h>
#include <sys/stat.h>

static void set_err(char *err, unsigned err_sz, const char *msg) {
    if (!err || err_sz == 0) {
        return;
    }
    snprintf(err, err_sz, "%s", msg ? msg : "error");
}

static const char *machine_name(uint16_t m) {
    switch (m) {
    case 3:
        return "x86";
    case 62:
        return "x86_64";
    case 40:
        return "arm";
    case 183:
        return "aarch64";
    case 243:
        return "riscv";
    default:
        return "unknown";
    }
}

static const char *elf_type_name(uint16_t t) {
    switch (t) {
    case 1:
        return "REL";
    case 2:
        return "EXEC";
    case 3:
        return "DYN";
    case 4:
        return "CORE";
    default:
        return "OTHER";
    }
}

static int read_fully(FILE *fp, void *buf, size_t n) {
    return fread(buf, 1, n, fp) == n ? 0 : -1;
}

static int json_escape_append(char *out, unsigned out_sz, unsigned *pos, const char *s) {
    if (!s) {
        s = "";
    }
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        char tmp[8];
        const char *chunk;
        if (*p == '"' || *p == '\\') {
            tmp[0] = '\\';
            tmp[1] = (char)*p;
            tmp[2] = '\0';
            chunk = tmp;
        } else if (*p < 0x20) {
            snprintf(tmp, sizeof(tmp), "\\u%04x", *p);
            chunk = tmp;
        } else {
            tmp[0] = (char)*p;
            tmp[1] = '\0';
            chunk = tmp;
        }
        size_t cl = strlen(chunk);
        if (*pos + cl + 1 >= out_sz) {
            return -1;
        }
        memcpy(out + *pos, chunk, cl);
        *pos += (unsigned)cl;
    }
    out[*pos] = '\0';
    return 0;
}

static int append_fmt(char *out, unsigned out_sz, unsigned *pos, const char *fmt, ...) {
    char tmp[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);
    size_t n = strlen(tmp);
    if (*pos + n + 1 >= out_sz) {
        return -1;
    }
    memcpy(out + *pos, tmp, n);
    *pos += (unsigned)n;
    out[*pos] = '\0';
    return 0;
}

/* Need stdarg for append_fmt — already included at top */

int xunzao_elf_inspect(const char *path, char *out, unsigned out_sz, char *err, unsigned err_sz) {
    if (err && err_sz > 0) {
        err[0] = '\0';
    }
    if (!path || !out || out_sz < 32) {
        set_err(err, err_sz, "bad args");
        return -1;
    }
    out[0] = '\0';

    struct stat st;
    if (stat(path, &st) != 0) {
        set_err(err, err_sz, "file not found");
        unsigned pos = 0;
        append_fmt(out, out_sz, &pos, "{\"kind\":\"missing\",\"exists\":false,\"path\":\"");
        json_escape_append(out, out_sz, &pos, path);
        append_fmt(out, out_sz, &pos, "\"}");
        return 0;
    }

    FILE *fp = fopen(path, "rb");
    if (!fp) {
        set_err(err, err_sz, "cannot open");
        return -1;
    }

    unsigned char hdr[64];
    memset(hdr, 0, sizeof(hdr));
    size_t nread = fread(hdr, 1, sizeof(hdr), fp);

    unsigned pos = 0;
    int64_t fsize = (int64_t)st.st_size;

    /* shebang script */
    if (nread >= 2 && hdr[0] == '#' && hdr[1] == '!') {
        char line[256];
        size_t i = 0;
        fseek(fp, 0, SEEK_SET);
        if (fgets(line, sizeof(line), fp)) {
            /* trim */
            size_t L = strlen(line);
            while (L > 0 && (line[L - 1] == '\n' || line[L - 1] == '\r')) {
                line[--L] = '\0';
            }
            append_fmt(out, out_sz, &pos, "{\"kind\":\"script\",\"exists\":true,\"size\":%lld,\"shebang\":\"",
                       (long long)fsize);
            json_escape_append(out, out_sz, &pos, line);
            append_fmt(out, out_sz, &pos,
                       "\",\"isLinuxLikely\":false,\"note\":\"脚本可用内置解释器或系统壳尝试运行\"}");
            fclose(fp);
            return 0;
        }
    }

    /* ZIP */
    if (nread >= 4 && hdr[0] == 'P' && hdr[1] == 'K') {
        append_fmt(out, out_sz, &pos,
                   "{\"kind\":\"zip\",\"exists\":true,\"size\":%lld,\"isLinuxLikely\":false,"
                   "\"note\":\"zip 归档：请 adapt apply 解压后分类适配\"}",
                   (long long)fsize);
        fclose(fp);
        return 0;
    }

    /* gzip / tar.gz */
    if (nread >= 2 && hdr[0] == 0x1f && hdr[1] == 0x8b) {
        append_fmt(out, out_sz, &pos,
                   "{\"kind\":\"gzip\",\"exists\":true,\"size\":%lld,\"isLinuxLikely\":false,"
                   "\"note\":\"gzip/tar.gz 归档：请 adapt apply 解压后分类适配\"}",
                   (long long)fsize);
        fclose(fp);
        return 0;
    }

    /* ustar tar */
    if (nread >= 264) {
        char magic[6];
        fseek(fp, 257, SEEK_SET);
        if (read_fully(fp, magic, 5) == 0) {
            magic[5] = '\0';
            if (strcmp(magic, "ustar") == 0) {
                append_fmt(out, out_sz, &pos,
                           "{\"kind\":\"tar\",\"exists\":true,\"size\":%lld,\"isLinuxLikely\":false,"
                           "\"note\":\"tar 归档：请 adapt apply 解压后分类适配\"}",
                           (long long)fsize);
                fclose(fp);
                return 0;
            }
        }
    }

    /* ELF */
    if (nread >= 16 && hdr[0] == 0x7f && hdr[1] == 'E' && hdr[2] == 'L' && hdr[3] == 'F') {
        uint8_t ei_class = hdr[4]; /* 1=32 2=64 */
        uint8_t ei_data = hdr[5];  /* 1=LSB 2=MSB */
        uint16_t e_type = 0;
        uint16_t e_machine = 0;
        if (ei_data == 1) {
            e_type = (uint16_t)(hdr[16] | (hdr[17] << 8));
            e_machine = (uint16_t)(hdr[18] | (hdr[19] << 8));
        } else {
            e_type = (uint16_t)((hdr[16] << 8) | hdr[17]);
            e_machine = (uint16_t)((hdr[18] << 8) | hdr[19]);
        }

        char interp[256];
        interp[0] = '\0';
        int is_linux = 0;

        /* PT_INTERP */
        uint64_t e_phoff = 0;
        uint16_t e_phentsize = 0;
        uint16_t e_phnum = 0;
        if (ei_class == 2 && nread >= 64) {
            if (ei_data == 1) {
                e_phoff = (uint64_t)hdr[32] | ((uint64_t)hdr[33] << 8) | ((uint64_t)hdr[34] << 16) |
                          ((uint64_t)hdr[35] << 24) | ((uint64_t)hdr[36] << 32) | ((uint64_t)hdr[37] << 40) |
                          ((uint64_t)hdr[38] << 48) | ((uint64_t)hdr[39] << 56);
                e_phentsize = (uint16_t)(hdr[54] | (hdr[55] << 8));
                e_phnum = (uint16_t)(hdr[56] | (hdr[57] << 8));
            }
        } else if (ei_class == 1 && nread >= 52) {
            if (ei_data == 1) {
                e_phoff = (uint64_t)(hdr[28] | (hdr[29] << 8) | (hdr[30] << 16) | (hdr[31] << 24));
                e_phentsize = (uint16_t)(hdr[42] | (hdr[43] << 8));
                e_phnum = (uint16_t)(hdr[44] | (hdr[45] << 8));
            }
        }

        if (e_phoff > 0 && e_phentsize >= 32 && e_phnum > 0 && e_phnum < 512) {
            for (uint16_t i = 0; i < e_phnum; i++) {
                unsigned char ph[56];
                memset(ph, 0, sizeof(ph));
                if (fseek(fp, (long)(e_phoff + (uint64_t)i * e_phentsize), SEEK_SET) != 0) {
                    break;
                }
                size_t need = e_phentsize > sizeof(ph) ? sizeof(ph) : e_phentsize;
                if (fread(ph, 1, need, fp) < need) {
                    break;
                }
                uint32_t p_type = 0;
                uint64_t p_offset = 0;
                uint64_t p_filesz = 0;
                if (ei_class == 2 && ei_data == 1) {
                    p_type = (uint32_t)(ph[0] | (ph[1] << 8) | (ph[2] << 16) | (ph[3] << 24));
                    p_offset = (uint64_t)ph[8] | ((uint64_t)ph[9] << 8) | ((uint64_t)ph[10] << 16) |
                               ((uint64_t)ph[11] << 24) | ((uint64_t)ph[12] << 32) | ((uint64_t)ph[13] << 40) |
                               ((uint64_t)ph[14] << 48) | ((uint64_t)ph[15] << 56);
                    p_filesz = (uint64_t)ph[32] | ((uint64_t)ph[33] << 8) | ((uint64_t)ph[34] << 16) |
                               ((uint64_t)ph[35] << 24) | ((uint64_t)ph[36] << 32) | ((uint64_t)ph[37] << 40) |
                               ((uint64_t)ph[38] << 48) | ((uint64_t)ph[39] << 56);
                } else if (ei_class == 1 && ei_data == 1) {
                    p_type = (uint32_t)(ph[0] | (ph[1] << 8) | (ph[2] << 16) | (ph[3] << 24));
                    p_offset = (uint64_t)(ph[4] | (ph[5] << 8) | (ph[6] << 16) | (ph[7] << 24));
                    p_filesz = (uint64_t)(ph[16] | (ph[17] << 8) | (ph[18] << 16) | (ph[19] << 24));
                }
                if (p_type == 3 && p_filesz > 0 && p_filesz < sizeof(interp)) { /* PT_INTERP */
                    if (fseek(fp, (long)p_offset, SEEK_SET) == 0) {
                        size_t rn = fread(interp, 1, (size_t)p_filesz, fp);
                        if (rn > 0) {
                            interp[rn < sizeof(interp) ? rn : sizeof(interp) - 1] = '\0';
                            if (rn > 0 && interp[rn - 1] != '\0') {
                                interp[sizeof(interp) - 1] = '\0';
                            }
                        }
                    }
                    break;
                }
            }
        }

        if (interp[0] != '\0') {
            if (strstr(interp, "linux") || strstr(interp, "ld-linux") || strstr(interp, "ld-musl") ||
                strstr(interp, "/lib/ld") || strstr(interp, "/lib64/ld")) {
                is_linux = 1;
            }
        } else {
            /* 无 INTERP 的静态 ELF：鸿蒙上仍极可能是 Linux 工具链产物 */
            is_linux = 1;
        }

        const char *note = is_linux
                               ? "Linux ELF：无法自动转成鸿蒙可执行。请用内置 python/node/java，或 pkg link 本机程序。"
                               : "ELF 二进制：请确认是否为鸿蒙 ABI；不确定时勿直接 exec。";

        append_fmt(out, out_sz, &pos,
                   "{\"kind\":\"elf\",\"exists\":true,\"size\":%lld,\"elfClass\":%u,\"elfType\":\"%s\","
                   "\"machine\":%u,\"machineName\":\"%s\",\"isLinuxLikely\":%s,\"interpreter\":\"",
                   (long long)fsize, (unsigned)ei_class, elf_type_name(e_type), (unsigned)e_machine,
                   machine_name(e_machine), is_linux ? "true" : "false");
        json_escape_append(out, out_sz, &pos, interp);
        append_fmt(out, out_sz, &pos, "\",\"note\":\"");
        json_escape_append(out, out_sz, &pos, note);
        append_fmt(out, out_sz, &pos, "\"}");
        fclose(fp);
        return 0;
    }

    /* extension hints from path */
    const char *dot = strrchr(path, '.');
    const char *ext = dot ? dot + 1 : "";
    const char *kind = "data";
    const char *note = "普通数据文件";
    int linux_likely = 0;
    if (strcmp(ext, "py") == 0 || strcmp(ext, "pyw") == 0) {
        kind = "python";
        note = "Python 脚本：可用内置 python 运行";
    } else if (strcmp(ext, "js") == 0 || strcmp(ext, "mjs") == 0 || strcmp(ext, "cjs") == 0) {
        kind = "javascript";
        note = "JavaScript：可用内置 node 运行";
    } else if (strcmp(ext, "java") == 0) {
        kind = "java_src";
        note = "Java 源码：可用内置 javac/java（精简）";
    } else if (strcmp(ext, "class") == 0) {
        kind = "java_class";
        note = "Java 字节码：可用内置 java";
    } else if (strcmp(ext, "jar") == 0) {
        kind = "jar";
        note = "JAR：精简 JVM 支持有限，完整 JDK 请 pkg link";
    }

    append_fmt(out, out_sz, &pos,
               "{\"kind\":\"%s\",\"exists\":true,\"size\":%lld,\"isLinuxLikely\":%s,\"note\":\"", kind,
               (long long)fsize, linux_likely ? "true" : "false");
    json_escape_append(out, out_sz, &pos, note);
    append_fmt(out, out_sz, &pos, "\"}");
    fclose(fp);
    return 0;
}
