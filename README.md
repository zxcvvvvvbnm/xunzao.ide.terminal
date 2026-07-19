# 循造终端后端（xunzao.ide.terminal）

开源仓库：<https://gitee.com/mencaje/xunzao.ide.terminal>

本仓库只包含 **循造 IDE 终端模块的后端**（C/NAPI + ArkTS 解释器层）。  
**不包含**：IDE 前端壳（xterm WebView）、AI Agent、聊天面板、QEMU/HiSH 虚拟机。

宿主应用可自行接任意前端（xterm.js、自绘等）。后端通过 NAPI + ArkTS API 提供能力，**不绑死 Agent**。

## 目录结构

```
native/          # HarmonyOS NDK：libxunzaoterm.so
  napi_init.cpp  # 仅导出 term* API（无 startVM 等）
  xunzao_*.c/h   # 终端核心 / spawn / 解压 / 运行时 / ELF 探测
  third_party/   # pocketpy (MIT) + QuickJS (MIT)
  CMakeLists.txt
  types/         # NAPI 类型声明
arkts/           # 终端解释器与会话（无 Agent）
  utils/NativeShell.ets
  utils/NativeTermSession.ets
  utils/NativeTermCore.ets
  utils/NativePkg*.ets / NativeAdapt*.ets / NativeGit.ets ...
  utils/IdeTerminalBridge.ets   # 可选宿主桥（AppStorage），非 Agent
  utils/FileUtils.ets           # 文件读写依赖
  common/...
```

## 已实现

### 交互与行编辑
- 行缓冲输入、历史上下键、Tab 补全（C 核心 + ArkTS 回退）
- Ctrl+C 中断正在 `spawn` 的子进程
- `help` / `clear` / `exit` / `history`

### 文件系统类内建命令
`pwd` `cd` `root` `pushd` `popd` `ls` `tree`  
`mkdir` `rmdir` `touch` `rm` `mv` `cp`  
`cat` `head` `tail` `wc` `grep` `find`  
`stat` `file` `du` `basename` `dirname` `realpath`  
`echo` `printf` `env` `export` `printenv` `unset` `test`/`[`  
`which` `type` `whoami` `date` `uname` `true` `false`

### 包与适配
- `pkg install|update|list|link`（`apk` 提示改用 `pkg`）
- `adapt inspect|apply|list`：识别脚本/归档；**拒绝伪装转换 Linux ELF**
- C 层解压 `.tar` / `.tar.gz` / `.tgz`；zip 走系统/ArkTS

### 内置运行时（编译进 so）
| 命令 | 实现 |
|------|------|
| `python` | 默认 pocketpy；完整 CPython 可通过 `pkg install python` |
| `node` | QuickJS（轻量，非完整 Node ABI） |
| `java` / `javac` | 精简教学用 JVM（不支持 jar） |
| `run` | 按后缀调用上述运行时或打开宿主编辑器 |

### 进程
- `termCoreSpawn`：同步执行鸿蒙 ABI 原生二进制并捕获 stdout/stderr
- 可中断：`termCoreSpawnInterrupt`

### Git（本地子集，无网络）
- 支持：`init`、`status`、`branch`、`rev-parse`、`log`、`remote -v` 等读本地 `.git`
- **不支持**：`clone` / `pull` / `push` / `fetch` / `add` / `commit` / `diff` / `checkout`（明确失败提示）

### 宿主桥（可选）
`IdeTerminalBridge` 仅通过 AppStorage 通知宿主「打开路径 / 在可见终端跑一行命令」，**不含 Agent 协议**。宿主可不接或自行替换。

## 明确未实现 / 限制

| 项目 | 说明 |
|------|------|
| 管道 / 重定向 / `;` 串联 | 不支持，会报错提示 |
| 完整 POSIX shell | 不是 bash/zsh；是内建命令表 + spawn |
| QEMU / Linux 用户态 | 本仓库不含；旧 HiSH 路径已剥离 |
| 完整 Node / 完整 JDK | 仅嵌入式轻量实现；完整 Python 靠 pkg |
| Git 网络与写操作全套 | 见上 |
| zip 解压进 C 层 | 仍靠系统侧 |
| AI Agent / 工具调用 | **故意不在本仓库** |

## 接入宿主（简述）

1. 用 `native/CMakeLists.txt` 编出 `libxunzaoterm.so`，挂到 entry 模块。  
2. 将 `arkts/` 拷入或做成 HAR，保证 `import` 路径可用。  
3. `NativeTermCore.ets` 默认 `import napi from 'libxunzaoterm.so'`，与 CMake 产物名一致。  
4. UI 自行接：创建 `NativeTermSession`，把按键喂给 session，把输出刷到你的终端控件。  
5. **不要**把 Agent 业务代码放进本模块；Agent 若要用终端，应在宿主侧调用 `NativeShell` / `NativeTermSession`。

## 许可证

- 本仓库自有代码：见 [LICENSE](./LICENSE)（MIT）
- third_party：pocketpy (MIT)、QuickJS (MIT) — 见各自目录

## 与循造 IDE 的关系

循造 IDE 产品中的底部终端 **UI**（xterm WebView 等）属于产品壳，不开源在此。  
本仓库是可复用的终端后端；后续终端能力开发优先合入本仓库，再同步到 IDE。
