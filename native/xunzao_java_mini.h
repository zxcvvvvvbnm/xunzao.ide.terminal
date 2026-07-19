#ifndef XUNZAO_JAVA_MINI_H
#define XUNZAO_JAVA_MINI_H

#ifdef __cplusplus
extern "C" {
#endif

/**
 * 精简 Java：解释 .class / 编译极简 .java → .class。
 * 覆盖教学用 HelloWorld、基本整数与 System.out.println。
 */
int xunzao_java_run(int argc,
                    const char *const *argv,
                    char *out_stdout,
                    unsigned out_stdout_sz,
                    char *out_stderr,
                    unsigned out_stderr_sz);

int xunzao_javac_run(int argc,
                     const char *const *argv,
                     char *out_stdout,
                     unsigned out_stdout_sz,
                     char *out_stderr,
                     unsigned out_stderr_sz);

#ifdef __cplusplus
}
#endif

#endif /* XUNZAO_JAVA_MINI_H */
