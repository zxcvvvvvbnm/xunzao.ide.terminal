# Third-party runtimes (HarmonyOS NDK / libentry.so)

| Component | Path | License | Role |
|-----------|------|---------|------|
| pocketpy 2.x | `pocketpy/` | MIT | 轻量 Python 回退（未 pkg install 时） |
| Harmonybrew CPython 3.14 | 经 `pkg install python` 下载 | PSF | 完整鸿蒙 ABI CPython |
| QuickJS (quickjs-ng) | `quickjs/` | MIT | Embedded JS (`node`) |
| xunzao_java_mini | `../xunzao_java_mini.c` | Project | Minimal JVM / javac |

These are compiled into `libentry.so` with the OHOS NDK (not Linux ELF packages).
