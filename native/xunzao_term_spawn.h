#ifndef XUNZAO_TERM_SPAWN_H
#define XUNZAO_TERM_SPAWN_H

#ifdef __cplusplus
extern "C" {
#endif

/**
 * 执行外部程序并捕获 stdout/stderr（同步，有输出上限）。
 * @param path 可执行文件绝对路径
 * @param argv 参数列表（argv[0] 通常为 path）；以 NULL 结尾
 * @param env_pairs 可选环境变量，每项 "KEY=VALUE"；NULL 表示沿用当前进程环境并仅追加无
 * @param env_n env_pairs 条数
 * @param out_stdout / out_stderr 输出缓冲
 * @param out_sz 缓冲大小
 * @param exit_code 子进程退出码（中断时为 130）
 * @return 0 成功启动并等待结束；-1 启动失败（错误写入 stderr）
 */
int xunzao_term_spawn(const char *path, char *const argv[],
                      const char *const *env_pairs, int env_n,
                      char *out_stdout, unsigned out_sz_stdout,
                      char *out_stderr, unsigned out_sz_stderr,
                      int *exit_code);

/** 向当前活跃子进程发送 SIGTERM；无则返回 0 */
int xunzao_term_spawn_interrupt(void);

/** 是否有活跃子进程 */
int xunzao_term_spawn_is_running(void);

/** 为 path 增加可执行位（解压后的二进制常用） */
int xunzao_chmod_exec(const char *path);

#ifdef __cplusplus
}
#endif

#endif /* XUNZAO_TERM_SPAWN_H */
