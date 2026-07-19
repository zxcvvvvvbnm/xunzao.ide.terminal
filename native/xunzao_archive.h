#ifndef XUNZAO_ARCHIVE_H
#define XUNZAO_ARCHIVE_H

#ifdef __cplusplus
extern "C" {
#endif

/**
 * 解压归档到目标目录。
 * 支持：.tar.gz / .tgz / .tar；.zip 请继续走系统/ArkTS 接口或后续 libarchive。
 * @return 0 成功；非 0 失败（err 写入可读说明）
 */
int xunzao_archive_extract(const char *archive_path, const char *dest_dir,
                           char *err, unsigned err_sz);

#ifdef __cplusplus
}
#endif

#endif /* XUNZAO_ARCHIVE_H */
