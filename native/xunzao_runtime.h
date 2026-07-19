/**
 * 循造内置运行时（鸿蒙 NDK 编入 libentry.so，非 Linux ABI）。
 * python = pocketpy；node = QuickJS；java/javac = 精简 JVM。
 */
#ifndef XUNZAO_RUNTIME_H
#define XUNZAO_RUNTIME_H

#ifdef __cplusplus
extern "C" {
#endif

/**
 * 执行内置运行时。
 * @param kind "python" | "node" | "java" | "javac"
 * @param argc argv 个数（含 argv[0] 命令名）
 * @param argv 参数（UTF-8）
 * @param out_stdout / out_stderr 输出缓冲（NUL 结尾）
 * @return 进程退出码（0 成功）
 */
int xunzao_runtime_exec(const char *kind,
                        int argc,
                        const char *const *argv,
                        char *out_stdout,
                        unsigned out_stdout_sz,
                        char *out_stderr,
                        unsigned out_stderr_sz);

/** 简短能力说明（help / pkg list） */
const char *xunzao_runtime_banner(void);

#ifdef __cplusplus
}
#endif

#endif /* XUNZAO_RUNTIME_H */
