#include "xunzao_archive.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#define XZ_TAR_BLOCK 512

static void set_err(char *err, unsigned err_sz, const char *msg) {
    if (!err || err_sz == 0) {
        return;
    }
    if (!msg) {
        err[0] = '\0';
        return;
    }
    strncpy(err, msg, err_sz - 1);
    err[err_sz - 1] = '\0';
}

static int ends_with_ci(const char *s, const char *suf) {
    size_t n = strlen(s);
    size_t m = strlen(suf);
    if (n < m) {
        return 0;
    }
    for (size_t i = 0; i < m; ++i) {
        char a = s[n - m + i];
        char b = suf[i];
        if (a >= 'A' && a <= 'Z') {
            a = (char)(a - 'A' + 'a');
        }
        if (b >= 'A' && b <= 'Z') {
            b = (char)(b - 'A' + 'a');
        }
        if (a != b) {
            return 0;
        }
    }
    return 1;
}

static int ensure_dir(const char *path) {
    if (!path || path[0] == '\0') {
        return -1;
    }
    char tmp[1024];
    size_t len = strlen(path);
    if (len >= sizeof(tmp)) {
        return -1;
    }
    memcpy(tmp, path, len + 1);
    for (size_t i = 1; i < len; ++i) {
        if (tmp[i] == '/' || tmp[i] == '\\') {
            char c = tmp[i];
            tmp[i] = '\0';
            if (mkdir(tmp, 0755) != 0 && errno != EEXIST) {
                tmp[i] = c;
                return -1;
            }
            tmp[i] = c;
        }
    }
    if (mkdir(tmp, 0755) != 0 && errno != EEXIST) {
        return -1;
    }
    return 0;
}

static int path_has_dotdot(const char *rel) {
    const char *p = rel;
    while (*p) {
        if ((p[0] == '.' && p[1] == '.' && (p[2] == '/' || p[2] == '\\' || p[2] == '\0')) &&
            (p == rel || p[-1] == '/' || p[-1] == '\\')) {
            return 1;
        }
        ++p;
    }
    return 0;
}

static int join_path(char *out, size_t out_sz, const char *base, const char *rel) {
    if (!out || out_sz < 4 || !base || !rel) {
        return -1;
    }
    if (rel[0] == '/' || rel[0] == '\\' || path_has_dotdot(rel)) {
        return -1;
    }
    size_t bl = strlen(base);
    size_t rl = strlen(rel);
    if (bl + 1 + rl + 1 > out_sz) {
        return -1;
    }
    memcpy(out, base, bl);
    if (bl > 0 && base[bl - 1] != '/' && base[bl - 1] != '\\') {
        out[bl++] = '/';
    }
    memcpy(out + bl, rel, rl + 1);
    return 0;
}

static unsigned long long octal_field(const char *p, size_t n) {
    unsigned long long v = 0;
    size_t i = 0;
    while (i < n && (p[i] == ' ' || p[i] == '\0')) {
        ++i;
    }
    for (; i < n && p[i] >= '0' && p[i] <= '7'; ++i) {
        v = (v << 3) + (unsigned)(p[i] - '0');
    }
    return v;
}

static int gunzip_to_file(const char *gz_path, const char *out_path, char *err, unsigned err_sz) {
    FILE *in = fopen(gz_path, "rb");
    if (!in) {
        set_err(err, err_sz, "无法打开 gzip 文件");
        return -1;
    }
    FILE *out = fopen(out_path, "wb");
    if (!out) {
        fclose(in);
        set_err(err, err_sz, "无法创建临时 tar 文件");
        return -1;
    }
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    /* 15+16：gzip 包装 */
    if (inflateInit2(&strm, 15 + 16) != Z_OK) {
        fclose(in);
        fclose(out);
        set_err(err, err_sz, "zlib inflateInit 失败");
        return -1;
    }
    unsigned char inbuf[32 * 1024];
    unsigned char outbuf[32 * 1024];
    int ret = Z_OK;
    while (ret != Z_STREAM_END) {
        size_t n = fread(inbuf, 1, sizeof(inbuf), in);
        if (n == 0 && ferror(in)) {
            inflateEnd(&strm);
            fclose(in);
            fclose(out);
            set_err(err, err_sz, "读取 gzip 失败");
            return -1;
        }
        strm.next_in = inbuf;
        strm.avail_in = (uInt)n;
        do {
            strm.next_out = outbuf;
            strm.avail_out = sizeof(outbuf);
            ret = inflate(&strm, n ? Z_NO_FLUSH : Z_FINISH);
            if (ret != Z_OK && ret != Z_STREAM_END && ret != Z_BUF_ERROR) {
                inflateEnd(&strm);
                fclose(in);
                fclose(out);
                set_err(err, err_sz, "gzip 解压失败");
                return -1;
            }
            size_t have = sizeof(outbuf) - strm.avail_out;
            if (have > 0 && fwrite(outbuf, 1, have, out) != have) {
                inflateEnd(&strm);
                fclose(in);
                fclose(out);
                set_err(err, err_sz, "写入临时 tar 失败");
                return -1;
            }
        } while (strm.avail_out == 0);
        if (n == 0 && ret != Z_STREAM_END) {
            /* 无更多输入仍未结束 */
            break;
        }
    }
    inflateEnd(&strm);
    fclose(in);
    fclose(out);
    if (ret != Z_STREAM_END) {
        set_err(err, err_sz, "gzip 流不完整");
        return -1;
    }
    return 0;
}

static int extract_tar(const char *tar_path, const char *dest_dir, char *err, unsigned err_sz) {
    FILE *fp = fopen(tar_path, "rb");
    if (!fp) {
        set_err(err, err_sz, "无法打开 tar 文件");
        return -1;
    }
    if (ensure_dir(dest_dir) != 0) {
        fclose(fp);
        set_err(err, err_sz, "无法创建目标目录");
        return -1;
    }
    char block[XZ_TAR_BLOCK];
    char name[256];
    char prefix[156];
    char fullrel[400];
    char outpath[1400];
    for (;;) {
        size_t n = fread(block, 1, XZ_TAR_BLOCK, fp);
        if (n == 0) {
            break;
        }
        if (n != XZ_TAR_BLOCK) {
            fclose(fp);
            set_err(err, err_sz, "tar 块大小异常");
            return -1;
        }
        int all_zero = 1;
        for (int i = 0; i < XZ_TAR_BLOCK; ++i) {
            if (block[i] != 0) {
                all_zero = 0;
                break;
            }
        }
        if (all_zero) {
            break;
        }
        memcpy(name, block + 0, 100);
        name[100] = '\0';
        memcpy(prefix, block + 345, 155);
        prefix[155] = '\0';
        fullrel[0] = '\0';
        if (prefix[0] != '\0') {
            snprintf(fullrel, sizeof(fullrel), "%s/%s", prefix, name);
        } else {
            strncpy(fullrel, name, sizeof(fullrel) - 1);
            fullrel[sizeof(fullrel) - 1] = '\0';
        }
        /* 去掉末尾斜杠 */
        size_t fl = strlen(fullrel);
        while (fl > 0 && (fullrel[fl - 1] == '/' || fullrel[fl - 1] == '\\')) {
            fullrel[--fl] = '\0';
        }
        unsigned long long size = octal_field(block + 124, 12);
        char typeflag = block[156];
        if (join_path(outpath, sizeof(outpath), dest_dir, fullrel) != 0) {
            fclose(fp);
            set_err(err, err_sz, "拒绝不安全的 tar 路径");
            return -1;
        }

        int is_dir = (typeflag == '5');
        if (!is_dir && fl > 0 && (fullrel[fl - 1] == '/' || name[0] != '\0')) {
            size_t nl = strlen(name);
            if (nl > 0 && name[nl - 1] == '/') {
                is_dir = 1;
            }
        }

        if (is_dir) {
            if (ensure_dir(outpath) != 0) {
                fclose(fp);
                set_err(err, err_sz, "创建目录失败");
                return -1;
            }
            /* 目录通常 size=0，仍按块对齐跳过 */
            unsigned long long blocks = (size + XZ_TAR_BLOCK - 1) / XZ_TAR_BLOCK;
            for (unsigned long long b = 0; b < blocks; ++b) {
                if (fread(block, 1, XZ_TAR_BLOCK, fp) != XZ_TAR_BLOCK) {
                    fclose(fp);
                    set_err(err, err_sz, "读取目录填充块失败");
                    return -1;
                }
            }
        } else if (typeflag == '0' || typeflag == '\0' || typeflag == '7') {
            char parent[1400];
            strncpy(parent, outpath, sizeof(parent) - 1);
            parent[sizeof(parent) - 1] = '\0';
            char *slash = strrchr(parent, '/');
            if (!slash) {
                slash = strrchr(parent, '\\');
            }
            if (slash) {
                *slash = '\0';
                if (ensure_dir(parent) != 0) {
                    fclose(fp);
                    set_err(err, err_sz, "创建文件父目录失败");
                    return -1;
                }
            }
            FILE *out = fopen(outpath, "wb");
            if (!out) {
                fclose(fp);
                set_err(err, err_sz, "创建输出文件失败");
                return -1;
            }
            unsigned long long left = size;
            while (left > 0) {
                size_t chunk = left > XZ_TAR_BLOCK ? XZ_TAR_BLOCK : (size_t)left;
                size_t got = fread(block, 1, XZ_TAR_BLOCK, fp);
                if (got != XZ_TAR_BLOCK) {
                    fclose(out);
                    fclose(fp);
                    set_err(err, err_sz, "读取 tar 文件数据失败");
                    return -1;
                }
                if (fwrite(block, 1, chunk, out) != chunk) {
                    fclose(out);
                    fclose(fp);
                    set_err(err, err_sz, "写入解压文件失败");
                    return -1;
                }
                left -= chunk;
            }
            fclose(out);
        } else {
            unsigned long long blocks = (size + XZ_TAR_BLOCK - 1) / XZ_TAR_BLOCK;
            for (unsigned long long b = 0; b < blocks; ++b) {
                if (fread(block, 1, XZ_TAR_BLOCK, fp) != XZ_TAR_BLOCK) {
                    fclose(fp);
                    set_err(err, err_sz, "跳过 tar 条目失败");
                    return -1;
                }
            }
        }
    }
    fclose(fp);
    return 0;
}

int xunzao_archive_extract(const char *archive_path, const char *dest_dir,
                           char *err, unsigned err_sz) {
    if (!archive_path || !dest_dir) {
        set_err(err, err_sz, "参数无效");
        return -1;
    }
    if (ends_with_ci(archive_path, ".zip")) {
        set_err(err, err_sz, "zip 请使用系统解压接口");
        return -2;
    }
    if (ends_with_ci(archive_path, ".xz") || ends_with_ci(archive_path, ".7z") ||
        ends_with_ci(archive_path, ".bz2")) {
        set_err(err, err_sz, "暂不支持该压缩格式（可先转 zip/tar.gz）");
        return -3;
    }

    int is_tgz = ends_with_ci(archive_path, ".tar.gz") || ends_with_ci(archive_path, ".tgz");
    int is_tar = ends_with_ci(archive_path, ".tar");
    if (!is_tgz && !is_tar) {
        set_err(err, err_sz, "无法识别归档格式");
        return -4;
    }

    char tar_path[1024];
    int need_unlink = 0;
    if (is_tgz) {
        snprintf(tar_path, sizeof(tar_path), "%s/.xunzao_untar_%d.tar", dest_dir, (int)getpid());
        if (ensure_dir(dest_dir) != 0) {
            set_err(err, err_sz, "无法创建目标目录");
            return -1;
        }
        if (gunzip_to_file(archive_path, tar_path, err, err_sz) != 0) {
            return -5;
        }
        need_unlink = 1;
    } else {
        strncpy(tar_path, archive_path, sizeof(tar_path) - 1);
        tar_path[sizeof(tar_path) - 1] = '\0';
    }

    int rc = extract_tar(tar_path, dest_dir, err, err_sz);
    if (need_unlink) {
        unlink(tar_path);
    }
    return rc;
}
