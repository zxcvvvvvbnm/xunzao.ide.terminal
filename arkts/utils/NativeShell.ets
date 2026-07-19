/**
 * 自研鸿蒙原生终端：内建命令解释器（无外部进程、无 QEMU）。
 * 命令表与终端帮助共用 listBuiltinCommands()。
 */
import { FileUtils } from './FileUtils';
import { IdeTerminalBridge } from './IdeTerminalBridge';
import { NativeGit } from './NativeGit';
import { NativePkgManager } from './NativePkgManager';
import { NativeAdaptManager } from './NativeAdaptManager';
import { NativeProcessRunner } from './NativeProcessRunner';
import { NativeTermCore } from './NativeTermCore';
import { fileIo as fs } from '@kit.CoreFileKit';
import { FileNode } from '../common/FileNode';

export interface NativeShellResult {
  stdout: string;
  stderr: string;
  exitCode: number;
  clearScreen: boolean;
}

/** Tab 补全结果：kind 0 无；1 唯一/可扩展前缀；2 列出候选 */
export interface NativeCompleteResult {
  kind: number;
  text: string;
}

/** 内建命令说明（供 help / 终端帮助弹窗） */
export interface NativeBuiltinCommand {
  name: string;
  usage: string;
  title: string;
}

export class NativeShell {
  private cwd: string = '';
  private projectRoot: string = '';
  private filesDir: string = '';
  private readonly fileUtils: FileUtils = FileUtils.getInstance();
  private readonly env: Map<string, string> = new Map();
  private readonly history: string[] = [];
  private readonly dirStack: string[] = [];
  private readonly git: NativeGit = new NativeGit();
  private static readonly HISTORY_MAX: number = 200;
  private static readonly FIND_MAX: number = 2000;
  private static readonly GREP_MAX_HITS: number = 500;

  /** 当前已实现的全部内建命令（与能力对齐；无外部进程） */
  static listBuiltinCommands(): NativeBuiltinCommand[] {
    return [
      { name: 'help', usage: 'help', title: '显示命令帮助' },
      { name: 'clear', usage: 'clear', title: '清屏' },
      { name: 'pwd', usage: 'pwd', title: '显示当前目录' },
      { name: 'cd', usage: 'cd [目录]', title: '切换目录' },
      { name: 'root', usage: 'root', title: '回到工程根目录' },
      { name: 'pushd', usage: 'pushd 目录', title: '压栈并切换目录' },
      { name: 'popd', usage: 'popd', title: '弹栈恢复目录' },
      { name: 'ls', usage: 'ls [-a|-l] [路径]', title: '列举目录或文件' },
      { name: 'tree', usage: 'tree [-L 深] [路径]', title: '树形列举目录' },
      { name: 'open', usage: 'open [路径]', title: '在编辑器中打开' },
      { name: 'reveal', usage: 'reveal [路径]', title: '在文件树中定位' },
      { name: 'mkdir', usage: 'mkdir [-p] 目录', title: '创建文件夹' },
      { name: 'rmdir', usage: 'rmdir 目录', title: '删除空目录' },
      { name: 'touch', usage: 'touch 文件', title: '创建空文件' },
      { name: 'rm', usage: 'rm [-r] 路径', title: '删除文件或目录' },
      { name: 'mv', usage: 'mv 源 目标', title: '移动或重命名' },
      { name: 'cp', usage: 'cp [-r] 源 目标', title: '复制' },
      { name: 'cat', usage: 'cat 文件…', title: '查看文件内容' },
      { name: 'head', usage: 'head [-n N] 文件', title: '查看文件开头' },
      { name: 'tail', usage: 'tail [-n N] 文件', title: '查看文件末尾' },
      { name: 'wc', usage: 'wc [-l|-w|-c] 文件', title: '统计行数词数字节' },
      { name: 'grep', usage: 'grep [-n|-i|-r] 模式 路径', title: '搜索文本' },
      { name: 'find', usage: 'find [路径] [-name 模式] [-type f|d]', title: '查找文件' },
      { name: 'stat', usage: 'stat 路径', title: '显示文件信息' },
      { name: 'file', usage: 'file 路径', title: '显示路径类型' },
      { name: 'du', usage: 'du [路径]', title: '估算占用空间' },
      { name: 'basename', usage: 'basename 路径', title: '取文件名' },
      { name: 'dirname', usage: 'dirname 路径', title: '取父目录' },
      { name: 'realpath', usage: 'realpath 路径', title: '显示绝对路径' },
      { name: 'echo', usage: 'echo [-n] 文本', title: '打印文本' },
      { name: 'printf', usage: 'printf 格式 参数…', title: '格式化打印' },
      { name: 'env', usage: 'env', title: '显示环境变量' },
      { name: 'export', usage: 'export 名=值', title: '设置环境变量' },
      { name: 'printenv', usage: 'printenv [名]', title: '打印环境变量' },
      { name: 'unset', usage: 'unset 名', title: '删除环境变量' },
      { name: 'test', usage: 'test 表达式 / [ 表达式 ]', title: '条件判断' },
      { name: 'which', usage: 'which 命令', title: '查找命令位置' },
      { name: 'type', usage: 'type 命令', title: '显示命令类型' },
      { name: 'history', usage: 'history', title: '显示命令历史' },
      { name: 'git', usage: 'git <子命令>', title: 'Git 版本控制' },
      { name: 'pkg', usage: 'pkg install|update|list|link …', title: '安装与管理工具包' },
      { name: 'apk', usage: 'apk …', title: '请使用 pkg 管理软件包' },
      { name: 'adapt', usage: 'adapt inspect|apply|list …', title: '下载包实用适配（非 ELF 魔改）' },
      { name: 'python', usage: 'python [file.py] | -c code', title: 'CPython（pkg install）/ pocketpy' },
      { name: 'node', usage: 'node [file.js] | -e code', title: '内置 QuickJS（鸿蒙）' },
      { name: 'java', usage: 'java ClassName', title: '内置精简 JVM（鸿蒙）' },
      { name: 'javac', usage: 'javac File.java', title: '内置精简 javac（鸿蒙）' },
      { name: 'tar', usage: 'tar -xzf 归档 [-C 目录]', title: '解压 tar / tar.gz' },
      { name: 'run', usage: 'run 文件', title: '运行当前文件' },
      { name: 'whoami', usage: 'whoami', title: '显示当前用户' },
      { name: 'date', usage: 'date', title: '显示日期时间' },
      { name: 'uname', usage: 'uname [-a]', title: '显示系统信息' },
      { name: 'true', usage: 'true', title: '返回成功' },
      { name: 'false', usage: 'false', title: '返回失败' },
      { name: 'exit', usage: 'exit', title: '关闭当前终端' }
    ];
  }

  setRoots(projectRoot: string, filesDir: string): void {
    this.projectRoot = projectRoot ?? '';
    this.filesDir = filesDir ?? '';
    NativePkgManager.getInstance().setFilesDir(this.filesDir);
    NativeAdaptManager.getInstance().setFilesDir(this.filesDir);
    if (this.cwd.length === 0) {
      this.cwd = this.defaultRoot();
    } else {
      if (!this.pathExists(this.cwd) || !this.isDirectory(this.cwd)) {
        this.cwd = this.defaultRoot();
      }
    }
    if (!this.env.has('HOME')) {
      this.env.set('HOME', this.defaultRoot());
    }
    if (!this.env.has('USER')) {
      this.env.set('USER', 'xunzao');
    }
    if (!this.env.has('SHELL')) {
      this.env.set('SHELL', 'xunzao-native');
    }
  }

  /** 是否需要异步（pkg install / 外部二进制） */
  needsAsync(line: string): boolean {
    const parts = this.tokenize(NativeShell.stripZeroWidth((line ?? '').trim()));
    if (parts.length === 0) {
      return false;
    }
    const cmd = parts[0].toLowerCase();
    if (cmd === 'pkg' || cmd === 'apk' || cmd === 'adapt') {
      return true;
    }
    const extBins = ['python', 'python3', 'pip', 'pip3', 'node', 'npm', 'npx', 'java', 'javac', 'jar', 'gradle'];
    for (let i = 0; i < extBins.length; i++) {
      if (cmd === extBins[i]) {
        return true;
      }
    }
    // 已通过 pkg 登记的任意命令
    if (NativePkgManager.getInstance().resolveBin(cmd).length > 0) {
      return true;
    }
    return false;
  }

  async execAsync(line: string): Promise<NativeShellResult> {
    let raw = (line ?? '').trim();
    if (raw.length > 0 && raw.charCodeAt(0) === 0xFEFF) {
      raw = raw.substring(1).trim();
    }
    raw = NativeShell.stripZeroWidth(raw);
    if (raw.length === 0) {
      return this.emptyOk();
    }
    this.pushHistory(raw);
    if (this.hasUnsupportedShellSyntax(raw)) {
      return this.fail('暂不支持管道、重定向或多命令串联（引号内的 ; > < ` 等不受影响）。\n');
    }
    const parts = this.tokenize(raw);
    if (parts.length === 0) {
      return this.emptyOk();
    }
    for (let i = 0; i < parts.length; i++) {
      parts[i] = this.expandVars(parts[i]);
    }
    const cmd = parts[0].toLowerCase();
    const args = parts.slice(1);

    if (cmd === 'pkg') {
      NativePkgManager.getInstance().setFilesDir(this.filesDir);
      const r = await NativePkgManager.getInstance().run(args);
      return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode, clearScreen: false };
    }
    if (cmd === 'adapt') {
      NativeAdaptManager.getInstance().setFilesDir(this.filesDir);
      const adaptArgs = args.slice();
      if (adaptArgs.length >= 2) {
        const sub = adaptArgs[0].toLowerCase();
        if (sub === 'inspect' || sub === 'apply') {
          adaptArgs[1] = this.resolvePath(adaptArgs[1]);
        }
      }
      const r = await NativeAdaptManager.getInstance().run(adaptArgs);
      return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode, clearScreen: false };
    }
    if (cmd === 'apk') {
      return this.fail('请使用 pkg 管理软件包。输入 pkg help 查看用法。\n');
    }

    // 内置运行时优先；完整 CPython（pkg install python）优先于 pocketpy
    const builtinKind = this.builtinRuntimeKind(cmd);
    const linked = NativePkgManager.getInstance().resolveBin(cmd);
    if (builtinKind.length > 0) {
      if (cmd === 'pip' || cmd === 'pip3') {
        if (linked.length > 0) {
          const env = this.buildRuntimeEnv(cmd, linked);
          const r = await NativeProcessRunner.run(linked, args, this.getCwd(), 120000, env);
          return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode, clearScreen: false };
        }
        return this.fail(
          'pip: 请先 pkg install python（完整 CPython 自带 pip）。轻量 pocketpy 不含 pip。\n'
        );
      }
      if (cmd === 'npm' || cmd === 'npx') {
        return this.fail(
          `${cmd}: 内置为 QuickJS，无 npm 仓库。请直接 node script.js，或 pkg link node <本机 Node>。\n`
        );
      }
      const preferLinked =
        linked.length > 0 &&
        (this.isUsableLinkedBinary(linked) ||
          NativePkgManager.getInstance().isOhosNativeLinked(cmd) ||
          cmd === 'python' ||
          cmd === 'python3');
      if (preferLinked) {
        const env = this.buildRuntimeEnv(cmd, linked);
        const r = await NativeProcessRunner.run(linked, args, this.getCwd(), 120000, env);
        if (!this.looksLikeExecFailure(r.exitCode, r.stderr)) {
          return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode, clearScreen: false };
        }
        // exec 失败则回退内置（例如误装了 Linux 包）
      }
      const argv: string[] = this.buildRuntimeArgv(cmd, args);
      const r = NativeTermCore.runtimeExec(builtinKind, argv);
      let stderr = r.stderr;
      if (linked.length > 0) {
        stderr =
          `注意: 已登记的 ${cmd} 无法在鸿蒙上执行，已回退内置轻量运行时。` +
          `完整 Python 请: pkg remove python && pkg install python\n` +
          stderr;
      } else if (cmd === 'python' || cmd === 'python3') {
        const showTip =
          args.length === 0 ||
          (args.length === 1 &&
            (args[0] === '--version' ||
              args[0] === '-V' ||
              args[0] === '-h' ||
              args[0] === '--help'));
        if (showTip) {
          stderr =
            '提示: 当前为轻量 pocketpy。完整标准库 CPython: pkg install python\n' + stderr;
        }
      }
      return { stdout: r.stdout, stderr: stderr, exitCode: r.exitCode, clearScreen: false };
    }
    if (linked.length > 0) {
      const env = this.buildRuntimeEnv(cmd, linked);
      const r = await NativeProcessRunner.run(linked, args, this.getCwd(), 120000, env);
      return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode, clearScreen: false };
    }

    const hint = this.suggestClosest(cmd);
    return this.fail(
      `未找到命令: ${parts[0]}\n` +
        (hint.length > 0 ? `您是不是想输入：${hint}？\n` : '') +
        '输入 help 查看可用命令。\n',
      127
    );
  }

  /**
   * 引号外的管道/重定向/串联才拦截。
   * 修复：python -c "a;b"、node -e "() => 1" 等被误杀。
   */
  private hasUnsupportedShellSyntax(line: string): boolean {
    let quote: string = '';
    let escape = false;
    for (let i = 0; i < line.length; i++) {
      const ch = line.charAt(i);
      if (escape) {
        escape = false;
        continue;
      }
      if (quote.length > 0) {
        if (ch === '\\' && quote === '"') {
          escape = true;
          continue;
        }
        if (ch === quote) {
          quote = '';
        }
        continue;
      }
      if (ch === '"' || ch === "'") {
        quote = ch;
        continue;
      }
      if (ch === '`' || ch === ';' || ch === '|' || ch === '<' || ch === '>') {
        return true;
      }
      if (ch === '&' && i + 1 < line.length && line.charAt(i + 1) === '&') {
        return true;
      }
    }
    return false;
  }

  /** pkg link 的路径若是 Linux ELF，则不可用（避免盖住内置 pocketpy/QuickJS） */
  private isUsableLinkedBinary(binPath: string): boolean {
    if (!binPath || binPath.length === 0) {
      return false;
    }
    const fsPath = this.fileUtils.getFsPath(binPath);
    const info = NativeTermCore.elfInspect(fsPath);
    if (!info.ok || info.json.length === 0) {
      return false;
    }
    try {
      const obj = JSON.parse(info.json) as Record<string, Object>;
      const kind = `${obj['kind'] ?? ''}`;
      if (kind === 'missing' || kind === 'error') {
        return false;
      }
      if (kind === 'elf') {
        const linux = obj['isLinuxLikely'];
        if (linux === true || `${linux}` === 'true') {
          return false;
        }
      }
      return true;
    } catch (_e) {
      return false;
    }
  }

  /** 子进程未能真正 exec（权限/ABI），而非脚本运行错误 */
  private looksLikeExecFailure(exitCode: number, stderr: string): boolean {
    if (exitCode !== 126 && exitCode !== 127) {
      return false;
    }
    const s = stderr ?? '';
    return (
      s.indexOf('exec 失败') >= 0 ||
      s.indexOf('无法执行') >= 0 ||
      s.indexOf('Permission denied') >= 0 ||
      s.indexOf('Exec format error') >= 0 ||
      s.indexOf('无法启动外部进程') >= 0
    );
  }

  /** 完整 CPython 需要 PYTHONHOME / LD_LIBRARY_PATH（可重定位安装） */
  private buildRuntimeEnv(cmd: string, binPath: string): string[] {
    const env: string[] = [];
    if (cmd !== 'python' && cmd !== 'python3' && cmd !== 'pip' && cmd !== 'pip3') {
      return env;
    }
    let home = NativePkgManager.getInstance().resolveRuntimeHome(cmd);
    if (home.length === 0 && binPath.length > 0) {
      const binDir = this.fileUtils.getParentPath(binPath);
      if (this.fileUtils.getFileName(binDir).toLowerCase() === 'bin') {
        home = this.fileUtils.getParentPath(binDir);
      }
    }
    if (home.length === 0) {
      return env;
    }
    const fsHome = this.fileUtils.getFsPath(home);
    const fsLib = this.fileUtils.getFsPath(this.fileUtils.joinPath(home, 'lib'));
    env.push(`PYTHONHOME=${fsHome}`);
    env.push(`PYTHONPATH=${fsHome}/lib`);
    env.push(`LD_LIBRARY_PATH=${fsLib}`);
    return env;
  }

  /** python/node/java → 内置 kind；空串表示非内置 */
  private builtinRuntimeKind(cmd: string): string {
    if (cmd === 'python' || cmd === 'python3') {
      return 'python';
    }
    if (cmd === 'node') {
      return 'node';
    }
    if (cmd === 'java') {
      return 'java';
    }
    if (cmd === 'javac') {
      return 'javac';
    }
    if (cmd === 'pip' || cmd === 'pip3' || cmd === 'npm' || cmd === 'npx') {
      return cmd;
    }
    return '';
  }

  /** 把脚本/类路径解析成沙箱绝对路径，供 C 层 fopen */
  private buildRuntimeArgv(cmd: string, args: string[]): string[] {
    const argv: string[] = [cmd];
    let takeRawNext = false;
    for (let i = 0; i < args.length; i++) {
      const a = args[i];
      if (takeRawNext) {
        argv.push(a);
        takeRawNext = false;
        continue;
      }
      if (a === '-c' || a === '-e' || a === '--eval') {
        argv.push(a);
        takeRawNext = true;
        continue;
      }
      if (a.startsWith('-')) {
        argv.push(a);
        continue;
      }
      if (cmd === 'java') {
        const withClass = a.toLowerCase().endsWith('.class') ? a : `${a}.class`;
        const resolved = this.resolvePath(withClass);
        if (this.pathExists(resolved)) {
          argv.push(this.fileUtils.getFsPath(resolved));
        } else {
          argv.push(a);
        }
        continue;
      }
      const resolved = this.resolvePath(a);
      if (this.pathExists(resolved) && !this.isDirectory(resolved)) {
        argv.push(this.fileUtils.getFsPath(resolved));
      } else {
        argv.push(a);
      }
    }
    return argv;
  }

  /**
   * 路径参数 Tab 补全。
   * kind: 0 无匹配；1 唯一/可扩展前缀；2 多候选列表
   */
  completePath(token: string): NativeCompleteResult {
    const empty: NativeCompleteResult = { kind: 0, text: '' };
    let raw = token ?? '';
    if ((raw.startsWith('"') && raw.endsWith('"')) || (raw.startsWith("'") && raw.endsWith("'"))) {
      raw = raw.substring(1, raw.length - 1);
    }
    let dirHint = '';
    let namePrefix = raw;
    const slash = Math.max(raw.lastIndexOf('/'), raw.lastIndexOf('\\'));
    if (slash >= 0) {
      dirHint = raw.substring(0, slash + 1);
      namePrefix = raw.substring(slash + 1);
    }
    let dirPath = this.getCwd();
    try {
      if (dirHint === '~/' || dirHint === '~\\') {
        dirPath = this.defaultRoot();
      } else if (dirHint === './' || dirHint === '.\\') {
        dirPath = this.getCwd();
      } else if (dirHint.length > 0) {
        const trimmed = dirHint.substring(0, dirHint.length - 1);
        dirPath = trimmed.length === 0 ? '/' : this.resolvePath(trimmed);
      }
    } catch (_e) {
      return empty;
    }
    if (!this.pathExists(dirPath) || !this.isDirectory(dirPath)) {
      return empty;
    }
    let nodes: FileNode[] = [];
    try {
      nodes = this.fileUtils.listDir(dirPath);
    } catch (_e) {
      return empty;
    }
    const matches: string[] = [];
    const isDirs: boolean[] = [];
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      if (n.name.indexOf(namePrefix) === 0) {
        matches.push(n.name);
        isDirs.push(n.isDirectory);
      }
    }
    if (matches.length === 0) {
      return empty;
    }
    if (matches.length === 1) {
      return { kind: 1, text: dirHint + matches[0] + (isDirs[0] ? '/' : '') };
    }
    let common = matches[0];
    for (let i = 1; i < matches.length; i++) {
      let j = 0;
      while (j < common.length && j < matches[i].length && common.charAt(j) === matches[i].charAt(j)) {
        j++;
      }
      common = common.substring(0, j);
    }
    if (common.length > namePrefix.length) {
      return { kind: 1, text: dirHint + common };
    }
    const labels: string[] = [];
    for (let i = 0; i < matches.length; i++) {
      labels.push(matches[i] + (isDirs[i] ? '/' : ''));
    }
    return { kind: 2, text: labels.join('  ') };
  }

  getCwd(): string {
    if (this.cwd.length === 0) {
      this.cwd = this.defaultRoot();
    }
    return this.cwd;
  }

  getHistory(): string[] {
    return this.history.slice();
  }

  private defaultRoot(): string {
    if (this.projectRoot.length > 0) {
      return this.fileUtils.getFsPath(this.projectRoot);
    }
    return this.filesDir.length > 0 ? this.filesDir : '/';
  }

  private emptyOk(): NativeShellResult {
    return { stdout: '', stderr: '', exitCode: 0, clearScreen: false };
  }

  private fail(msg: string, code: number = 1): NativeShellResult {
    return { stdout: '', stderr: msg.endsWith('\n') ? msg : msg + '\n', exitCode: code, clearScreen: false };
  }

  private ok(stdout: string): NativeShellResult {
    return {
      stdout: stdout.length > 0 && !stdout.endsWith('\n') ? stdout + '\n' : stdout,
      stderr: '',
      exitCode: 0,
      clearScreen: false
    };
  }

  exec(line: string): NativeShellResult {
    let raw = (line ?? '').trim();
    if (raw.length > 0 && raw.charCodeAt(0) === 0xFEFF) {
      raw = raw.substring(1).trim();
    }
    raw = NativeShell.stripZeroWidth(raw);
    if (raw.length === 0) {
      return this.emptyOk();
    }
    this.pushHistory(raw);
    if (this.hasUnsupportedShellSyntax(raw)) {
      return this.fail('暂不支持管道、重定向或多命令串联（引号内的 ; > < ` 等不受影响）。\n');
    }

    const parts = this.tokenize(raw);
    if (parts.length === 0) {
      return this.emptyOk();
    }
    for (let i = 0; i < parts.length; i++) {
      parts[i] = this.expandVars(parts[i]);
    }

    const cmd = parts[0].toLowerCase();
    const args = parts.slice(1);

    if (cmd === 'help' || cmd === '?' || cmd === 'h') {
      return this.cmdHelp();
    }
    if (cmd === 'clear' || cmd === 'cls') {
      return { stdout: '', stderr: '', exitCode: 0, clearScreen: true };
    }
    if (cmd === 'echo') {
      return this.cmdEcho(args);
    }
    if (cmd === 'printf') {
      return this.cmdPrintf(args);
    }
    if (cmd === 'pwd') {
      return this.ok(this.getCwd());
    }
    if (cmd === 'cd') {
      return this.cmdCd(args);
    }
    if (cmd === 'root') {
      return this.cmdCd([]);
    }
    if (cmd === 'pushd') {
      return this.cmdPushd(args);
    }
    if (cmd === 'popd') {
      return this.cmdPopd();
    }
    if (cmd === 'open') {
      return this.cmdOpen(args, 'open');
    }
    if (cmd === 'reveal') {
      return this.cmdOpen(args, 'reveal');
    }
    if (cmd === 'ls') {
      return this.cmdLs(args);
    }
    if (cmd === 'tree') {
      return this.cmdTree(args);
    }
    if (cmd === 'cat') {
      return this.cmdCat(args);
    }
    if (cmd === 'head') {
      return this.cmdHeadTail(args, true);
    }
    if (cmd === 'tail') {
      return this.cmdHeadTail(args, false);
    }
    if (cmd === 'wc') {
      return this.cmdWc(args);
    }
    if (cmd === 'grep') {
      return this.cmdGrep(args);
    }
    if (cmd === 'find') {
      return this.cmdFind(args);
    }
    if (cmd === 'stat') {
      return this.cmdStat(args);
    }
    if (cmd === 'file') {
      return this.cmdFile(args);
    }
    if (cmd === 'du') {
      return this.cmdDu(args);
    }
    if (cmd === 'basename') {
      if (args.length === 0) {
        return this.fail('basename: 缺少路径\n');
      }
      return this.ok(this.baseName(this.resolvePath(args[0])));
    }
    if (cmd === 'dirname') {
      if (args.length === 0) {
        return this.fail('dirname: 缺少路径\n');
      }
      return this.ok(this.fileUtils.getParentPath(this.resolvePath(args[0])));
    }
    if (cmd === 'realpath') {
      if (args.length === 0) {
        return this.fail('realpath: 缺少路径\n');
      }
      return this.ok(this.resolvePath(args[0]));
    }
    if (cmd === 'mkdir') {
      return this.cmdMkdir(args);
    }
    if (cmd === 'rmdir') {
      return this.cmdRmdir(args);
    }
    if (cmd === 'touch') {
      return this.cmdTouch(args);
    }
    if (cmd === 'rm') {
      return this.cmdRm(args);
    }
    if (cmd === 'mv') {
      return this.cmdMv(args);
    }
    if (cmd === 'cp') {
      return this.cmdCp(args);
    }
    if (cmd === 'git') {
      return this.cmdGit(args);
    }
    if (cmd === 'tar') {
      return this.cmdTar(args);
    }
    if (cmd === 'run') {
      return this.cmdRun(args);
    }
    if (cmd === 'sort') {
      return this.cmdSort(args);
    }
    if (cmd === 'uniq') {
      return this.cmdUniq(args);
    }
    if (cmd === 'seq') {
      return this.cmdSeq(args);
    }
    if (cmd === 'test' || cmd === '[') {
      return this.cmdTest(args, cmd === '[');
    }
    if (cmd === 'which') {
      return this.cmdWhich(args);
    }
    if (cmd === 'type') {
      return this.cmdType(args);
    }
    if (cmd === 'env') {
      return this.cmdEnv();
    }
    if (cmd === 'printenv') {
      return this.cmdPrintenv(args);
    }
    if (cmd === 'export') {
      return this.cmdExport(args);
    }
    if (cmd === 'unset') {
      return this.cmdUnset(args);
    }
    if (cmd === 'history') {
      return this.cmdHistory();
    }
    if (cmd === 'whoami') {
      return this.ok(this.env.get('USER') ?? 'xunzao');
    }
    if (cmd === 'hostname') {
      return this.ok('xunzao-device');
    }
    if (cmd === 'id') {
      return this.ok('uid=0(xunzao) gid=0(xunzao) groups=0(xunzao)');
    }
    if (cmd === 'date') {
      return this.ok(new Date().toString());
    }
    if (cmd === 'uname') {
      if (args.length > 0 && (args[0] === '-a' || args[0] === '-A')) {
        return this.ok('xunzao 1.0');
      }
      return this.ok('xunzao');
    }
    if (cmd === 'true') {
      return this.emptyOk();
    }
    if (cmd === 'false') {
      return { stdout: '', stderr: '', exitCode: 1, clearScreen: false };
    }
    if (cmd === 'exit') {
      return this.ok('请关闭当前终端标签以退出。');
    }
    const hint = this.suggestClosest(cmd);
    return this.fail(
      `未找到命令: ${parts[0]}\n` +
        (hint.length > 0 ? `您是不是想输入：${hint}？\n` : '') +
        '输入 help 查看可用命令。\n',
      127
    );
  }

  private pushHistory(line: string): void {
    if (this.history.length > 0 && this.history[this.history.length - 1] === line) {
      return;
    }
    this.history.push(line);
    while (this.history.length > NativeShell.HISTORY_MAX) {
      this.history.shift();
    }
  }

  private suggestClosest(cmd: string): string {
    const cmds = NativeShell.listBuiltinCommands();
    let best = '';
    let bestDist = 99;
    for (let i = 0; i < cmds.length; i++) {
      const name = cmds[i].name;
      const d = NativeShell.editDistance(cmd, name);
      if (d < bestDist) {
        bestDist = d;
        best = name;
      }
    }
    if (bestDist > 0 && bestDist <= 2) {
      return best;
    }
    return '';
  }

  private static editDistance(a: string, b: string): number {
    const m = a.length;
    const n = b.length;
    if (Math.abs(m - n) > 2) {
      return 99;
    }
    const prev: number[] = [];
    const cur: number[] = [];
    for (let j = 0; j <= n; j++) {
      prev.push(j);
      cur.push(0);
    }
    for (let i = 1; i <= m; i++) {
      cur[0] = i;
      for (let j = 1; j <= n; j++) {
        const cost = a.charAt(i - 1) === b.charAt(j - 1) ? 0 : 1;
        const del = prev[j] + 1;
        const ins = cur[j - 1] + 1;
        const sub = prev[j - 1] + cost;
        cur[j] = Math.min(del, Math.min(ins, sub));
      }
      for (let j = 0; j <= n; j++) {
        prev[j] = cur[j];
      }
    }
    return prev[n];
  }

  private tokenize(line: string): string[] {
    return NativeTermCore.tokenize(line ?? '');
  }

  private expandVars(token: string): string {
    if (token.indexOf('$') < 0) {
      return token;
    }
    let out = '';
    let i = 0;
    while (i < token.length) {
      const ch = token.charAt(i);
      if (ch !== '$') {
        out += ch;
        i++;
        continue;
      }
      if (i + 1 < token.length && token.charAt(i + 1) === '{') {
        const end = token.indexOf('}', i + 2);
        if (end < 0) {
          out += ch;
          i++;
          continue;
        }
        const name = token.substring(i + 2, end);
        out += this.lookupVar(name);
        i = end + 1;
        continue;
      }
      let j = i + 1;
      while (j < token.length) {
        const c = token.charAt(j);
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c === '_') {
          j++;
          continue;
        }
        break;
      }
      if (j === i + 1) {
        out += '$';
        i++;
        continue;
      }
      out += this.lookupVar(token.substring(i + 1, j));
      i = j;
    }
    return out;
  }

  private lookupVar(name: string): string {
    if (name === 'PWD') {
      return this.getCwd();
    }
    if (name === 'HOME') {
      return this.env.get('HOME') ?? this.defaultRoot();
    }
    return this.env.get(name) ?? '';
  }

  private static stripZeroWidth(s: string): string {
    let out = '';
    for (let i = 0; i < s.length; i++) {
      const c = s.charCodeAt(i);
      if (c === 0x200B || c === 0x200C || c === 0x200D || c === 0xFEFF) {
        continue;
      }
      out += s.charAt(i);
    }
    return out;
  }

  private static padRight(s: string, width: number): string {
    if (s.length >= width) {
      return s;
    }
    let pad = '';
    for (let i = s.length; i < width; i++) {
      pad += ' ';
    }
    return s + pad;
  }

  private cmdHelp(): NativeShellResult {
    const cmds = NativeShell.listBuiltinCommands();
    const lines: string[] = ['命令帮助', ''];
    for (let i = 0; i < cmds.length; i++) {
      const c = cmds[i];
      lines.push(`  ${NativeShell.padRight(c.usage, 36)} ${c.title}`);
    }
    lines.push('');
    return this.ok(lines.join('\n'));
  }

  private cmdEcho(args: string[]): NativeShellResult {
    const er = NativeTermCore.echo(args);
    if (er.omitNewline) {
      return { stdout: er.text, stderr: '', exitCode: 0, clearScreen: false };
    }
    return this.ok(er.text);
  }

  private cmdPrintf(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.emptyOk();
    }
    let fmt = args[0];
    fmt = fmt.replace(/\\n/g, '\n').replace(/\\t/g, '\t').replace(/\\r/g, '\r');
    let out = '';
    let ai = 1;
    for (let i = 0; i < fmt.length; i++) {
      const ch = fmt.charAt(i);
      if (ch === '%' && i + 1 < fmt.length) {
        const n = fmt.charAt(i + 1);
        if (n === '%' ) {
          out += '%';
          i++;
          continue;
        }
        if (n === 's' || n === 'd' || n === 'i') {
          out += ai < args.length ? args[ai] : '';
          ai++;
          i++;
          continue;
        }
      }
      out += ch;
    }
    return { stdout: out, stderr: '', exitCode: 0, clearScreen: false };
  }

  private cmdCd(args: string[]): NativeShellResult {
    const target = args.length > 0 ? args[0] : this.defaultRoot();
    const resolved = this.resolvePath(target);
    if (!this.pathExists(resolved)) {
      return this.fail(`cd: 无此目录: ${target}\n`);
    }
    if (!this.isDirectory(resolved)) {
      return this.fail(`cd: 不是目录: ${target}\n`);
    }
    this.cwd = resolved;
    this.env.set('PWD', this.cwd);
    return this.emptyOk();
  }

  private cmdPushd(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('pushd: 缺少目录\n');
    }
    this.dirStack.push(this.getCwd());
    const r = this.cmdCd(args);
    if (r.exitCode !== 0) {
      this.dirStack.pop();
      return r;
    }
    return this.ok(this.getCwd());
  }

  private cmdPopd(): NativeShellResult {
    if (this.dirStack.length === 0) {
      return this.fail('popd: 目录栈为空\n');
    }
    const prev = this.dirStack.pop() as string;
    return this.cmdCd([prev]);
  }

  private cmdOpen(args: string[], mode: string): NativeShellResult {
    const target = args.length > 0 ? this.resolvePath(args[0]) : this.getCwd();
    if (!this.pathExists(target)) {
      return this.fail(`${mode}: 无此路径\n`);
    }
    // 尽量传工程相对路径，便于 IDE resolveInProject
    let hint = target;
    const rootN = this.defaultRoot().replace(/\\/g, '/');
    const targN = this.fileUtils.getFsPath(target).replace(/\\/g, '/');
    if (rootN.length > 0 && (targN === rootN || targN.indexOf(rootN + '/') === 0)) {
      const rel = targN.substring(rootN.length);
      hint = rel.length === 0 ? '.' : (rel.startsWith('/') ? rel.substring(1) : rel);
    }
    IdeTerminalBridge.requestOpen(hint, mode);
    if (this.isDirectory(target)) {
      return this.ok(`已请求在文件树展开: ${hint}`);
    }
    return this.ok(`已请求在编辑器打开: ${hint}`);
  }

  private cmdRmdir(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('rmdir: 缺少目录\n');
    }
    const full = this.resolvePath(args[0]);
    if (!this.pathExists(full)) {
      return this.fail(`rmdir: 无此路径: ${args[0]}\n`);
    }
    if (!this.isDirectory(full)) {
      return this.fail(`rmdir: 不是目录: ${args[0]}\n`);
    }
    try {
      const nodes = this.fileUtils.listDir(full);
      if (nodes.length > 0) {
        return this.fail('rmdir: 目录非空，请用 rm -r\n');
      }
    } catch (_e) {
      // continue try delete
    }
    if (!this.fileUtils.delete(full)) {
      return this.fail(`rmdir: 删除失败: ${args[0]}\n`);
    }
    return this.emptyOk();
  }

  private cmdGit(args: string[]): NativeShellResult {
    const r = this.git.run(this.getCwd(), args);
    return {
      stdout: r.stdout,
      stderr: r.stderr,
      exitCode: r.exitCode,
      clearScreen: false
    };
  }

  /** tar -xzf archive.tgz [-C dir] ；仅解压（内置 gzip+ustar） */
  private cmdTar(args: string[]): NativeShellResult {
    let archive = '';
    let dest = this.getCwd();
    let wantExtract = false;
    let gzip = false;
    for (let i = 0; i < args.length; i++) {
      const a = args[i];
      if (a === '-C' && i + 1 < args.length) {
        dest = this.resolvePath(args[i + 1]);
        i++;
        continue;
      }
      if (a.startsWith('-') && a.length > 1) {
        if (a.indexOf('x') >= 0) {
          wantExtract = true;
        }
        if (a.indexOf('z') >= 0) {
          gzip = true;
        }
        // -xzf file 合并写法：最后一个 f 后跟文件名
        if (a.indexOf('f') >= 0 && i + 1 < args.length && !args[i + 1].startsWith('-')) {
          archive = this.resolvePath(args[i + 1]);
          i++;
        }
        continue;
      }
      if (archive.length === 0) {
        archive = this.resolvePath(a);
      }
    }
    if (!wantExtract) {
      return this.fail('tar: 目前仅支持解压。示例：tar -xzf pkg.tgz -C 目录\n');
    }
    if (archive.length === 0) {
      return this.fail('tar: 缺少归档文件。示例：tar -xzf archive.tar.gz\n');
    }
    if (!this.pathExists(archive) || this.isDirectory(archive)) {
      return this.fail(`tar: 无此文件: ${archive}\n`);
    }
    const lower = archive.toLowerCase();
    if (lower.endsWith('.zip')) {
      return this.fail('tar: zip 请用 pkg install 或系统解压；本命令支持 .tar / .tar.gz / .tgz\n');
    }
    if (!lower.endsWith('.tar') && !lower.endsWith('.tar.gz') && !lower.endsWith('.tgz') && gzip) {
      // 仍尝试（可能无扩展名）
    }
    this.fileUtils.ensureDirExists(dest);
    const er = NativeTermCore.extract(
      this.fileUtils.getFsPath(archive),
      this.fileUtils.getFsPath(dest)
    );
    if (!er.ok) {
      return this.fail(`tar: 解压失败: ${er.error}\n`);
    }
    return this.ok(`已解压到 ${dest}\n`);
  }

  private cmdRun(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('run: 用法 run 文件\n');
    }
    const target = this.resolvePath(args[0]);
    if (!this.pathExists(target) || this.isDirectory(target)) {
      return this.fail(`run: 无此文件: ${args[0]}\n`);
    }
    const name = this.baseName(target).toLowerCase();
    if (name.endsWith('.html') || name.endsWith('.htm')) {
      IdeTerminalBridge.requestOpen(target, 'open');
      return this.ok('已打开，可使用预览查看效果。');
    }
    if (name.endsWith('.js') || name.endsWith('.mjs') || name.endsWith('.cjs')) {
      const r = NativeTermCore.runtimeExec('node', ['node', this.fileUtils.getFsPath(target)]);
      return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode, clearScreen: false };
    }
    if (name.endsWith('.ts') || name.endsWith('.ets')) {
      IdeTerminalBridge.requestOpen(target, 'open');
      return this.ok('已在编辑器中打开。TypeScript/ets 请用编辑器预览；JS 可用 node。');
    }
    if (name.endsWith('.py') || name.endsWith('.pyw')) {
      const r = NativeTermCore.runtimeExec('python', ['python', this.fileUtils.getFsPath(target)]);
      return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode, clearScreen: false };
    }
    if (name.endsWith('.class')) {
      const r = NativeTermCore.runtimeExec('java', ['java', this.fileUtils.getFsPath(target)]);
      return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode, clearScreen: false };
    }
    if (name.endsWith('.java')) {
      const abs = this.fileUtils.getFsPath(target);
      const jc = NativeTermCore.runtimeExec('javac', ['javac', abs]);
      if (jc.exitCode !== 0) {
        return { stdout: jc.stdout, stderr: jc.stderr, exitCode: jc.exitCode, clearScreen: false };
      }
      const classPath = abs.substring(0, abs.length - 5) + '.class';
      const r = NativeTermCore.runtimeExec('java', ['java', classPath]);
      return {
        stdout: jc.stdout + r.stdout,
        stderr: jc.stderr + r.stderr,
        exitCode: r.exitCode,
        clearScreen: false
      };
    }
    if (name.endsWith('.jar')) {
      return this.fail('run: 精简 JVM 暂不支持 jar，请用 .java/.class 或 pkg link 完整 JDK。\n');
    }
    IdeTerminalBridge.requestOpen(target, 'open');
    return this.ok('已在编辑器中打开。');
  }

  private cmdLs(args: string[]): NativeShellResult {
    let showAll = false;
    let longFmt = false;
    let pathArg = '';
    for (let i = 0; i < args.length; i++) {
      const a = args[i];
      if (a.startsWith('-') && a.length > 1) {
        if (a.indexOf('a') >= 0) {
          showAll = true;
        }
        if (a.indexOf('l') >= 0) {
          longFmt = true;
        }
        continue;
      }
      pathArg = a;
      break;
    }
    const target = pathArg.length > 0 ? this.resolvePath(pathArg) : this.getCwd();
    if (!this.pathExists(target)) {
      return this.fail(`ls: 无此路径: ${pathArg.length > 0 ? pathArg : target}\n`);
    }
    if (!this.isDirectory(target)) {
      return this.ok(longFmt ? `file  ${this.baseName(target)}` : this.baseName(target));
    }
    try {
      const nodes = this.fileUtils.listDir(target);
      const lines: string[] = [];
      for (let i = 0; i < nodes.length; i++) {
        const n = nodes[i];
        if (!showAll && n.name.startsWith('.')) {
          continue;
        }
        if (longFmt) {
          const kind = n.isDirectory ? 'dir ' : 'file';
          const size = this.safeSize(this.fileUtils.joinPath(target, n.name));
          lines.push(`${kind}  ${NativeShell.padRight(`${size}`, 10)} ${n.isDirectory ? n.name + '/' : n.name}`);
        } else {
          lines.push(n.isDirectory ? n.name + '/' : n.name);
        }
      }
      lines.sort();
      return this.ok(lines.length > 0 ? lines.join('\n') + '\n' : '');
    } catch (_e) {
      return this.fail('ls: 无法读取目录\n');
    }
  }

  private cmdTree(args: string[]): NativeShellResult {
    let depth = 3;
    let pathArg = '';
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-L' && i + 1 < args.length) {
        const v = parseInt(args[i + 1], 10);
        if (!isNaN(v) && v > 0) {
          depth = Math.min(v, 8);
        }
        i++;
        continue;
      }
      if (!args[i].startsWith('-')) {
        pathArg = args[i];
        break;
      }
    }
    const root = pathArg.length > 0 ? this.resolvePath(pathArg) : this.getCwd();
    if (!this.pathExists(root) || !this.isDirectory(root)) {
      return this.fail(`tree: 不是目录: ${pathArg.length > 0 ? pathArg : root}\n`);
    }
    const lines: string[] = [this.baseName(root)];
    this.walkTree(root, '', depth, 1, lines);
    return this.ok(lines.join('\n') + '\n');
  }

  private walkTree(dir: string, prefix: string, maxDepth: number, level: number, lines: string[]): void {
    if (level > maxDepth) {
      return;
    }
    let nodes: FileNode[] = this.fileUtils.listDir(dir);
    const visible: FileNode[] = [];
    for (let i = 0; i < nodes.length; i++) {
      if (!nodes[i].name.startsWith('.')) {
        visible.push(nodes[i]);
      }
    }
    visible.sort((a: FileNode, b: FileNode): number => a.name.localeCompare(b.name));
    for (let i = 0; i < visible.length; i++) {
      const last = i === visible.length - 1;
      const branch = last ? '└── ' : '├── ';
      const name = visible[i].isDirectory ? visible[i].name + '/' : visible[i].name;
      lines.push(prefix + branch + name);
      if (visible[i].isDirectory) {
        const nextPrefix = prefix + (last ? '    ' : '│   ');
        this.walkTree(this.fileUtils.joinPath(dir, visible[i].name), nextPrefix, maxDepth, level + 1, lines);
      }
    }
  }

  private cmdCat(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('cat: 缺少文件路径\n');
    }
    let out = '';
    for (let i = 0; i < args.length; i++) {
      const target = this.resolvePath(args[i]);
      if (!this.pathExists(target)) {
        return this.fail(`cat: 无此文件: ${args[i]}\n`);
      }
      if (this.isDirectory(target)) {
        return this.fail(`cat: 是目录: ${args[i]}\n`);
      }
      try {
        out += this.fileUtils.readFile(target);
      } catch (_e) {
        return this.fail(`cat: 读取失败: ${args[i]}\n`);
      }
    }
    return { stdout: out, stderr: '', exitCode: 0, clearScreen: false };
  }

  private cmdHeadTail(args: string[], isHead: boolean): NativeShellResult {
    let n = 10;
    let pathArg = '';
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-n' && i + 1 < args.length) {
        const v = parseInt(args[i + 1], 10);
        if (!isNaN(v) && v > 0) {
          n = v;
        }
        i++;
        continue;
      }
      if (args[i].startsWith('-n') && args[i].length > 2) {
        const v = parseInt(args[i].substring(2), 10);
        if (!isNaN(v) && v > 0) {
          n = v;
        }
        continue;
      }
      if (!args[i].startsWith('-')) {
        pathArg = args[i];
        break;
      }
    }
    if (pathArg.length === 0) {
      return this.fail(`${isHead ? 'head' : 'tail'}: 缺少文件路径\n`);
    }
    const target = this.resolvePath(pathArg);
    if (!this.pathExists(target) || this.isDirectory(target)) {
      return this.fail(`${isHead ? 'head' : 'tail'}: 无法读取: ${pathArg}\n`);
    }
    try {
      const content = this.fileUtils.readFile(target);
      const lines = content.split('\n');
      if (lines.length > 0 && lines[lines.length - 1].length === 0) {
        lines.pop();
      }
      const slice = isHead
        ? lines.slice(0, n)
        : lines.slice(Math.max(0, lines.length - n));
      return this.ok(slice.join('\n') + (slice.length > 0 ? '\n' : ''));
    } catch (_e) {
      return this.fail(`${isHead ? 'head' : 'tail'}: 读取失败\n`);
    }
  }

  private cmdWc(args: string[]): NativeShellResult {
    let mode = 'all';
    let pathArg = '';
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-l') {
        mode = 'l';
        continue;
      }
      if (args[i] === '-w') {
        mode = 'w';
        continue;
      }
      if (args[i] === '-c') {
        mode = 'c';
        continue;
      }
      if (!args[i].startsWith('-')) {
        pathArg = args[i];
        break;
      }
    }
    if (pathArg.length === 0) {
      return this.fail('wc: 缺少文件路径\n');
    }
    const target = this.resolvePath(pathArg);
    if (!this.pathExists(target) || this.isDirectory(target)) {
      return this.fail(`wc: 无法读取: ${pathArg}\n`);
    }
    try {
      const content = this.fileUtils.readFile(target);
      let lines = content.split('\n');
      if (lines.length > 0 && lines[lines.length - 1].length === 0) {
        lines.pop();
      }
      const lineCount = lines.length;
      let wordCount = 0;
      for (let i = 0; i < lines.length; i++) {
        wordCount += NativeShell.countWords(lines[i]);
      }
      const byteCount = content.length;
      if (mode === 'l') {
        return this.ok(`${lineCount} ${this.baseName(target)}`);
      }
      if (mode === 'w') {
        return this.ok(`${wordCount} ${this.baseName(target)}`);
      }
      if (mode === 'c') {
        return this.ok(`${byteCount} ${this.baseName(target)}`);
      }
      return this.ok(`${lineCount} ${wordCount} ${byteCount} ${this.baseName(target)}`);
    } catch (_e) {
      return this.fail('wc: 读取失败\n');
    }
  }

  private cmdGrep(args: string[]): NativeShellResult {
    let showLine = false;
    let ignoreCase = false;
    let recursive = false;
    const rest: string[] = [];
    for (let i = 0; i < args.length; i++) {
      const a = args[i];
      if (a.startsWith('-') && a.length > 1 && a !== '-') {
        if (a.indexOf('n') >= 0) {
          showLine = true;
        }
        if (a.indexOf('i') >= 0) {
          ignoreCase = true;
        }
        if (a.indexOf('r') >= 0 || a.indexOf('R') >= 0) {
          recursive = true;
        }
        continue;
      }
      rest.push(a);
    }
    if (rest.length < 2) {
      return this.fail('grep: 用法 grep [-n|-i|-r] 模式 路径\n');
    }
    const pattern = rest[0];
    const target = this.resolvePath(rest[1]);
    if (!this.pathExists(target)) {
      return this.fail(`grep: 无此路径: ${rest[1]}\n`);
    }
    const needle = ignoreCase ? pattern.toLowerCase() : pattern;
    const hits: string[] = [];
    if (this.isDirectory(target)) {
      if (!recursive) {
        return this.fail('grep: 目标是目录，请加 -r\n');
      }
      this.grepWalk(target, needle, ignoreCase, showLine, hits);
    } else {
      this.grepFile(target, '', needle, ignoreCase, showLine, hits);
    }
    if (hits.length === 0) {
      return { stdout: '', stderr: '', exitCode: 1, clearScreen: false };
    }
    return this.ok(hits.join('\n') + '\n');
  }

  private grepWalk(dir: string, needle: string, ignoreCase: boolean, showLine: boolean, hits: string[]): void {
    if (hits.length >= NativeShell.GREP_MAX_HITS) {
      return;
    }
    const nodes = this.fileUtils.listDir(dir);
    for (let i = 0; i < nodes.length; i++) {
      if (hits.length >= NativeShell.GREP_MAX_HITS) {
        return;
      }
      const full = this.fileUtils.joinPath(dir, nodes[i].name);
      if (nodes[i].isDirectory) {
        this.grepWalk(full, needle, ignoreCase, showLine, hits);
      } else {
        this.grepFile(full, full, needle, ignoreCase, showLine, hits);
      }
    }
  }

  private grepFile(path: string, prefix: string, needle: string, ignoreCase: boolean, showLine: boolean,
    hits: string[]): void {
    try {
      const content = this.fileUtils.readFile(path);
      const lines = content.split('\n');
      for (let i = 0; i < lines.length; i++) {
        if (hits.length >= NativeShell.GREP_MAX_HITS) {
          return;
        }
        const line = lines[i];
        const hay = ignoreCase ? line.toLowerCase() : line;
        if (hay.indexOf(needle) < 0) {
          continue;
        }
        let row = '';
        if (prefix.length > 0) {
          row += prefix + ':';
        }
        if (showLine) {
          row += `${i + 1}:`;
        }
        row += line;
        hits.push(row);
      }
    } catch (_e) {
      // skip unreadable
    }
  }

  private cmdFind(args: string[]): NativeShellResult {
    let start = this.getCwd();
    let namePat = '';
    let typeFilter = '';
    let i = 0;
    if (args.length > 0 && !args[0].startsWith('-')) {
      start = this.resolvePath(args[0]);
      i = 1;
    }
    for (; i < args.length; i++) {
      if (args[i] === '-name' && i + 1 < args.length) {
        namePat = args[i + 1];
        i++;
        continue;
      }
      if (args[i] === '-type' && i + 1 < args.length) {
        typeFilter = args[i + 1];
        i++;
        continue;
      }
    }
    if (!this.pathExists(start)) {
      return this.fail(`find: 无此路径\n`);
    }
    const out: string[] = [];
    this.findWalk(start, namePat, typeFilter, out);
    return this.ok(out.length > 0 ? out.join('\n') + '\n' : '');
  }

  private findWalk(path: string, namePat: string, typeFilter: string, out: string[]): void {
    if (out.length >= NativeShell.FIND_MAX) {
      return;
    }
    const name = this.baseName(path);
    const isDir = this.isDirectory(path);
    const typeOk = typeFilter.length === 0 ||
      (typeFilter === 'd' && isDir) ||
      (typeFilter === 'f' && !isDir);
    const nameOk = namePat.length === 0 || NativeShell.matchGlob(name, namePat);
    if (typeOk && nameOk) {
      out.push(path);
    }
    if (!isDir) {
      return;
    }
    try {
      const nodes = this.fileUtils.listDir(path);
      for (let i = 0; i < nodes.length; i++) {
        if (out.length >= NativeShell.FIND_MAX) {
          return;
        }
        this.findWalk(this.fileUtils.joinPath(path, nodes[i].name), namePat, typeFilter, out);
      }
    } catch (_e) {
      // skip
    }
  }

  private static countWords(line: string): number {
    let n = 0;
    let inWord = false;
    for (let i = 0; i < line.length; i++) {
      const ch = line.charAt(i);
      const space = ch === ' ' || ch === '\t';
      if (space) {
        inWord = false;
      } else if (!inWord) {
        inWord = true;
        n++;
      }
    }
    return n;
  }

  private static matchGlob(name: string, pattern: string): boolean {
    // 简易 * ? 通配
    let ni = 0;
    let pi = 0;
    let starNi = -1;
    let starPi = -1;
    while (ni < name.length) {
      if (pi < pattern.length && (pattern.charAt(pi) === '?' || pattern.charAt(pi) === name.charAt(ni))) {
        ni++;
        pi++;
        continue;
      }
      if (pi < pattern.length && pattern.charAt(pi) === '*') {
        starPi = pi;
        starNi = ni;
        pi++;
        continue;
      }
      if (starPi >= 0) {
        pi = starPi + 1;
        starNi++;
        ni = starNi;
        continue;
      }
      return false;
    }
    while (pi < pattern.length && pattern.charAt(pi) === '*') {
      pi++;
    }
    return pi === pattern.length;
  }

  private cmdStat(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('stat: 缺少路径\n');
    }
    const target = this.resolvePath(args[0]);
    if (!this.pathExists(target)) {
      return this.fail(`stat: 无此路径: ${args[0]}\n`);
    }
    try {
      const fsPath = this.fileUtils.getFsPath(target);
      const st = fs.statSync(fsPath);
      const kind = st.isDirectory() ? 'directory' : 'file';
      const lines = [
        `  File: ${fsPath}`,
        `  Type: ${kind}`,
        `  Size: ${st.size}`
      ];
      return this.ok(lines.join('\n') + '\n');
    } catch (_e) {
      return this.fail('stat: 读取失败\n');
    }
  }

  private cmdFile(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('file: 缺少路径\n');
    }
    const target = this.resolvePath(args[0]);
    if (!this.pathExists(target)) {
      return this.fail(`file: 无此路径: ${args[0]}\n`);
    }
    if (this.isDirectory(target)) {
      return this.ok(`${args[0]}: directory`);
    }
    const name = this.baseName(target).toLowerCase();
    let kind = 'text';
    if (name.endsWith('.png') || name.endsWith('.jpg') || name.endsWith('.jpeg') || name.endsWith('.gif') ||
      name.endsWith('.webp') || name.endsWith('.ico')) {
      kind = 'image data';
    } else if (name.endsWith('.zip') || name.endsWith('.hap') || name.endsWith('.so')) {
      kind = 'binary data';
    } else if (name.endsWith('.ets') || name.endsWith('.ts') || name.endsWith('.js')) {
      kind = 'source code';
    } else if (name.endsWith('.json')) {
      kind = 'JSON text';
    }
    return this.ok(`${args[0]}: ${kind}`);
  }

  private cmdDu(args: string[]): NativeShellResult {
    let pathArg = '';
    for (let i = 0; i < args.length; i++) {
      if (args[i].startsWith('-')) {
        continue;
      }
      pathArg = args[i];
      break;
    }
    const target = pathArg.length > 0 ? this.resolvePath(pathArg) : this.getCwd();
    if (!this.pathExists(target)) {
      return this.fail(`du: 无此路径\n`);
    }
    const size = this.calcSize(target, 0);
    return this.ok(`${size}\t${target}`);
  }

  private calcSize(path: string, depth: number): number {
    if (depth > 12) {
      return 0;
    }
    if (!this.isDirectory(path)) {
      return this.safeSize(path);
    }
    let total = 0;
    try {
      const nodes = this.fileUtils.listDir(path);
      for (let i = 0; i < nodes.length; i++) {
        total += this.calcSize(this.fileUtils.joinPath(path, nodes[i].name), depth + 1);
      }
    } catch (_e) {
      return total;
    }
    return total;
  }

  private safeSize(path: string): number {
    try {
      return fs.statSync(this.fileUtils.getFsPath(path)).size;
    } catch (_e) {
      return 0;
    }
  }

  private cmdMkdir(args: string[]): NativeShellResult {
    let parents = false;
    const names: string[] = [];
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-p') {
        parents = true;
        continue;
      }
      if (args[i].startsWith('-')) {
        continue;
      }
      names.push(args[i]);
    }
    if (names.length === 0) {
      return this.fail('mkdir: 缺少目录名\n');
    }
    for (let i = 0; i < names.length; i++) {
      const full = this.resolvePath(names[i]);
      if (this.pathExists(full)) {
        if (parents && this.isDirectory(full)) {
          continue;
        }
        return this.fail(`mkdir: 已存在: ${names[i]}\n`);
      }
      const parent = this.fileUtils.getParentPath(full);
      const base = this.baseName(full);
      if (parents) {
        if (!this.fileUtils.ensureDirExists(full)) {
          return this.fail(`mkdir: 创建失败: ${names[i]}\n`);
        }
        continue;
      }
      if (!this.pathExists(parent)) {
        return this.fail(`mkdir: 父目录不存在: ${names[i]}\n`);
      }
      if (!this.fileUtils.createDir(parent, base)) {
        return this.fail(`mkdir: 创建失败: ${names[i]}\n`);
      }
    }
    return this.emptyOk();
  }

  private cmdTouch(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('touch: 缺少文件名\n');
    }
    const full = this.resolvePath(args[0]);
    if (this.pathExists(full)) {
      return this.emptyOk();
    }
    const parent = this.fileUtils.getParentPath(full);
    const base = this.baseName(full);
    if (!this.pathExists(parent)) {
      return this.fail(`touch: 父目录不存在: ${args[0]}\n`);
    }
    if (!this.fileUtils.createFile(parent, base)) {
      return this.fail(`touch: 创建失败: ${args[0]}\n`);
    }
    return this.emptyOk();
  }

  private cmdRm(args: string[]): NativeShellResult {
    let recursive = false;
    const paths: string[] = [];
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-r' || args[i] === '-rf' || args[i] === '-fr') {
        recursive = true;
        continue;
      }
      if (args[i].startsWith('-')) {
        if (args[i].indexOf('r') >= 0) {
          recursive = true;
        }
        continue;
      }
      paths.push(args[i]);
    }
    if (paths.length === 0) {
      return this.fail('rm: 缺少路径\n');
    }
    for (let i = 0; i < paths.length; i++) {
      const full = this.resolvePath(paths[i]);
      if (!this.pathExists(full)) {
        return this.fail(`rm: 无此路径: ${paths[i]}\n`);
      }
      if (this.isDirectory(full) && !recursive) {
        return this.fail(`rm: 是目录，请使用 rm -r: ${paths[i]}\n`);
      }
      if (!this.fileUtils.delete(full)) {
        return this.fail(`rm: 删除失败: ${paths[i]}\n`);
      }
    }
    return this.emptyOk();
  }

  private cmdMv(args: string[]): NativeShellResult {
    if (args.length < 2) {
      return this.fail('mv: 用法 mv 源 目标\n');
    }
    const src = this.resolvePath(args[0]);
    if (!this.pathExists(src)) {
      return this.fail(`mv: 无此路径: ${args[0]}\n`);
    }
    const dest = this.resolvePath(args[1]);
    if (this.pathExists(dest) && this.isDirectory(dest)) {
      if (!this.fileUtils.moveFile(src, dest)) {
        return this.fail(`mv: 移动失败: ${args[0]} -> ${args[1]}\n`);
      }
      return this.emptyOk();
    }
    const destParent = this.fileUtils.getParentPath(dest);
    const destName = this.baseName(dest);
    if (!this.pathExists(destParent)) {
      return this.fail(`mv: 目标父目录不存在: ${args[1]}\n`);
    }
    if (!this.fileUtils.moveFileWithName(src, destParent, destName)) {
      return this.fail(`mv: 失败: ${args[0]} -> ${args[1]}\n`);
    }
    return this.emptyOk();
  }

  private cmdCp(args: string[]): NativeShellResult {
    let recursive = false;
    const paths: string[] = [];
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-r' || args[i] === '-R' || args[i] === '-a') {
        recursive = true;
        continue;
      }
      if (args[i].startsWith('-')) {
        if (args[i].indexOf('r') >= 0 || args[i].indexOf('R') >= 0) {
          recursive = true;
        }
        continue;
      }
      paths.push(args[i]);
    }
    if (paths.length < 2) {
      return this.fail('cp: 用法 cp [-r] 源 目标\n');
    }
    const src = this.resolvePath(paths[0]);
    const dest = this.resolvePath(paths[1]);
    if (!this.pathExists(src)) {
      return this.fail(`cp: 无此路径: ${paths[0]}\n`);
    }
    if (this.isDirectory(src) && !recursive) {
      return this.fail('cp: 源是目录，请使用 cp -r\n');
    }
    if (this.pathExists(dest) && this.isDirectory(dest)) {
      if (!this.fileUtils.copyFile(src, dest)) {
        return this.fail('cp: 复制失败\n');
      }
      return this.emptyOk();
    }
    const destParent = this.fileUtils.getParentPath(dest);
    const destName = this.baseName(dest);
    if (!this.pathExists(destParent)) {
      return this.fail(`cp: 目标父目录不存在: ${paths[1]}\n`);
    }
    if (!this.fileUtils.copyFileWithName(src, destParent, destName)) {
      return this.fail('cp: 复制失败\n');
    }
    return this.emptyOk();
  }

  private cmdSort(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('sort: 缺少文件路径\n');
    }
    const target = this.resolvePath(args[0]);
    if (!this.pathExists(target) || this.isDirectory(target)) {
      return this.fail(`sort: 无法读取: ${args[0]}\n`);
    }
    try {
      const content = this.fileUtils.readFile(target);
      let lines = content.split('\n');
      if (lines.length > 0 && lines[lines.length - 1].length === 0) {
        lines.pop();
      }
      lines.sort();
      return this.ok(lines.join('\n') + (lines.length > 0 ? '\n' : ''));
    } catch (_e) {
      return this.fail('sort: 读取失败\n');
    }
  }

  private cmdUniq(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('uniq: 缺少文件路径\n');
    }
    const target = this.resolvePath(args[0]);
    if (!this.pathExists(target) || this.isDirectory(target)) {
      return this.fail(`uniq: 无法读取: ${args[0]}\n`);
    }
    try {
      const content = this.fileUtils.readFile(target);
      let lines = content.split('\n');
      if (lines.length > 0 && lines[lines.length - 1].length === 0) {
        lines.pop();
      }
      const out: string[] = [];
      for (let i = 0; i < lines.length; i++) {
        if (i > 0 && lines[i] === lines[i - 1]) {
          continue;
        }
        out.push(lines[i]);
      }
      return this.ok(out.join('\n') + (out.length > 0 ? '\n' : ''));
    } catch (_e) {
      return this.fail('uniq: 读取失败\n');
    }
  }

  private cmdSeq(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('seq: 用法 seq [首] 末\n');
    }
    let start = 1;
    let end = 1;
    if (args.length === 1) {
      end = parseInt(args[0], 10);
    } else {
      start = parseInt(args[0], 10);
      end = parseInt(args[1], 10);
    }
    if (isNaN(start) || isNaN(end)) {
      return this.fail('seq: 参数须为整数\n');
    }
    if (Math.abs(end - start) > 10000) {
      return this.fail('seq: 范围过大\n');
    }
    const lines: string[] = [];
    if (start <= end) {
      for (let i = start; i <= end; i++) {
        lines.push(`${i}`);
      }
    } else {
      for (let i = start; i >= end; i--) {
        lines.push(`${i}`);
      }
    }
    return this.ok(lines.join('\n') + '\n');
  }

  private cmdTest(args: string[], bracket: boolean): NativeShellResult {
    let a = args.slice();
    if (bracket) {
      if (a.length === 0 || a[a.length - 1] !== ']') {
        return this.fail('[: 缺少 ]\n');
      }
      a = a.slice(0, a.length - 1);
    }
    const pass = this.evalTest(a);
    return { stdout: '', stderr: '', exitCode: pass ? 0 : 1, clearScreen: false };
  }

  private evalTest(a: string[]): boolean {
    if (a.length === 0) {
      return false;
    }
    if (a.length === 1) {
      return a[0].length > 0;
    }
    if (a[0] === '-e' && a.length >= 2) {
      return this.pathExists(this.resolvePath(a[1]));
    }
    if (a[0] === '-f' && a.length >= 2) {
      const p = this.resolvePath(a[1]);
      return this.pathExists(p) && !this.isDirectory(p);
    }
    if (a[0] === '-d' && a.length >= 2) {
      const p = this.resolvePath(a[1]);
      return this.pathExists(p) && this.isDirectory(p);
    }
    if (a[0] === '-z' && a.length >= 2) {
      return a[1].length === 0;
    }
    if (a[0] === '-n' && a.length >= 2) {
      return a[1].length > 0;
    }
    if (a.length >= 3) {
      const left = a[0];
      const op = a[1];
      const right = a[2];
      if (op === '=' || op === '==') {
        return left === right;
      }
      if (op === '!=') {
        return left !== right;
      }
    }
    return false;
  }

  private cmdWhich(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('which: 缺少命令名\n');
    }
    const name = args[0].toLowerCase();
    if (this.isBuiltinName(name)) {
      return this.ok(`builtin: ${name}`);
    }
    return { stdout: '', stderr: `which: 未找到 ${args[0]}\n`, exitCode: 1, clearScreen: false };
  }

  private cmdType(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('type: 缺少命令名\n');
    }
    const name = args[0].toLowerCase();
    if (this.isBuiltinName(name)) {
      return this.ok(`${args[0]} 是 shell 内建命令`);
    }
    return this.fail(`type: ${args[0]}: 未找到\n`);
  }

  private isBuiltinName(name: string): boolean {
    if (name === '?' || name === 'h' || name === 'cls' || name === '[') {
      return true;
    }
    const cmds = NativeShell.listBuiltinCommands();
    for (let i = 0; i < cmds.length; i++) {
      if (cmds[i].name === name) {
        return true;
      }
    }
    return false;
  }

  private cmdEnv(): NativeShellResult {
    this.env.set('PWD', this.getCwd());
    const keys: string[] = [];
    this.env.forEach((_v: string, k: string): void => {
      keys.push(k);
    });
    keys.sort();
    const lines: string[] = [];
    for (let i = 0; i < keys.length; i++) {
      lines.push(`${keys[i]}=${this.env.get(keys[i])}`);
    }
    return this.ok(lines.join('\n') + (lines.length > 0 ? '\n' : ''));
  }

  private cmdPrintenv(args: string[]): NativeShellResult {
    this.env.set('PWD', this.getCwd());
    if (args.length === 0) {
      return this.cmdEnv();
    }
    const v = this.lookupVar(args[0]);
    if (v.length === 0 && !this.env.has(args[0]) && args[0] !== 'PWD' && args[0] !== 'HOME') {
      return { stdout: '', stderr: '', exitCode: 1, clearScreen: false };
    }
    return this.ok(v);
  }

  private cmdExport(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.cmdEnv();
    }
    for (let i = 0; i < args.length; i++) {
      const s = args[i];
      const eq = s.indexOf('=');
      if (eq <= 0) {
        return this.fail(`export: 用法 export 名=值\n`);
      }
      const key = s.substring(0, eq);
      const val = s.substring(eq + 1);
      this.env.set(key, val);
    }
    return this.emptyOk();
  }

  private cmdUnset(args: string[]): NativeShellResult {
    if (args.length === 0) {
      return this.fail('unset: 缺少变量名\n');
    }
    for (let i = 0; i < args.length; i++) {
      this.env.delete(args[i]);
    }
    return this.emptyOk();
  }

  private cmdHistory(): NativeShellResult {
    const lines: string[] = [];
    for (let i = 0; i < this.history.length; i++) {
      lines.push(`  ${i + 1}  ${this.history[i]}`);
    }
    return this.ok(lines.length > 0 ? lines.join('\n') + '\n' : '');
  }

  private resolvePath(input: string): string {
    const p = (input ?? '').trim();
    if (p.length === 0 || p === '~') {
      return this.defaultRoot();
    }
    if (p.startsWith('~/')) {
      return this.fileUtils.joinPath(this.defaultRoot(), p.substring(2));
    }
    if (p.startsWith('/') || p.indexOf(':') >= 0 || p.startsWith('file://')) {
      return this.fileUtils.getFsPath(p);
    }
    return this.fileUtils.joinPath(this.getCwd(), p);
  }

  private pathExists(path: string): boolean {
    try {
      return this.fileUtils.exists(path);
    } catch (_e) {
      return false;
    }
  }

  private isDirectory(path: string): boolean {
    try {
      return this.fileUtils.isDirectory(path);
    } catch (_e) {
      return false;
    }
  }

  private baseName(path: string): string {
    return this.fileUtils.getFileName(path);
  }
}
