#ifndef XUNZAO_TERM_CORE_H
#define XUNZAO_TERM_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

/** 终端核心版本（C 层，后续 builtin 逐步下沉到此） */
const char *xunzao_term_core_version(void);

/**
 * 按前缀补全内建命令名。
 * @param prefix 当前输入前缀
 * @param out 输出缓冲区
 * @param out_sz 缓冲区大小
 * @return 唯一匹配时写入命令名并返回 1；多匹配时写入以空格分隔的列表并返回 2；无匹配返回 0
 */
int xunzao_term_complete(const char *prefix, char *out, unsigned out_sz);

/**
 * 简易分词（空格分隔，支持 "..." / '...'）。
 * 结果写入 out，形如 JSON 数组：["a","b"]；失败返回 -1。
 * @return token 个数，失败 -1
 */
int xunzao_term_tokenize(const char *line, char *out, unsigned out_sz);

/**
 * echo 实现：拼接参数；argv[0] 可为 -n。
 * @param omit_nl 输出是否省略换行（1=省略）
 * @return 0 成功；-1 缓冲区不足
 */
int xunzao_term_echo(int argc, const char *const *argv, char *out, unsigned out_sz, int *omit_nl);

#ifdef __cplusplus
}
#endif

#endif /* XUNZAO_TERM_CORE_H */
