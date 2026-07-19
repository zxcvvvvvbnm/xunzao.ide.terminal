/**
 * 文件/ELF 探测：供 adapt inspect 使用（不执行、不转换二进制）。
 */
#ifndef XUNZAO_ELF_INSPECT_H
#define XUNZAO_ELF_INSPECT_H

#ifdef __cplusplus
extern "C" {
#endif

/**
 * 探测 path，写入 JSON 到 out（NUL 结尾）。
 * 字段：kind, exists, size, elfClass, elfType, machine, machineName,
 *       isLinuxLikely, interpreter, note
 * @return 0 成功写出；-1 失败（err 有说明）
 */
int xunzao_elf_inspect(const char *path, char *out, unsigned out_sz, char *err, unsigned err_sz);

#ifdef __cplusplus
}
#endif

#endif /* XUNZAO_ELF_INSPECT_H */
