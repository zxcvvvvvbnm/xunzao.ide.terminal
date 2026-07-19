/**
 * 终端 C 核心桥（libxunzaoterm.so / 宿主也可映射为 libentry.so）。
 * 失败时静默回退到 ArkTS 侧逻辑，不影响使用。
 *
 * 接入说明：在宿主工程中将原生模块名与本 import 对齐，例如：
 *   import napi from 'libxunzaoterm.so';
 * 或在 oh-package 中把编译产物命名为与 import 一致。
 */
import napi from 'libxunzaoterm.so';

export interface TermCompleteResult {
  kind: number;
  text: string;
}

export interface TermEchoResult {
  ok: boolean;
  text: string;
  omitNewline: boolean;
}

export interface TermSpawnResult {
  stdout: string;
  stderr: string;
  exitCode: number;
}

export interface TermExtractResult {
  ok: boolean;
  code: number;
  error: string;
}

export interface TermElfInspectResult {
  ok: boolean;
  json: string;
  error: string;
}

export class NativeTermCore {
  static version(): string {
    try {
      const v = napi.termCoreVersion();
      return v ?? '';
    } catch (_e) {
      return '';
    }
  }

  static complete(prefix: string): TermCompleteResult {
    try {
      const r = napi.termCoreComplete(prefix ?? '');
      if (r && typeof r.kind === 'number') {
        return { kind: r.kind, text: r.text ?? '' };
      }
    } catch (_e) {
      // fallthrough
    }
    return NativeTermCore.completeArkTs(prefix ?? '');
  }

  static tokenize(line: string): string[] {
    try {
      const r = napi.termCoreTokenize(line ?? '');
      if (r && typeof r.json === 'string' && r.count >= 0) {
        const arr = JSON.parse(r.json) as string[];
        if (arr && arr.length >= 0) {
          return arr;
        }
      }
    } catch (_e) {
      // fallthrough
    }
    return NativeTermCore.tokenizeArkTs(line ?? '');
  }

  static echo(args: string[]): TermEchoResult {
    try {
      const r = napi.termCoreEcho(args ?? []);
      if (r && r.ok === true) {
        return { ok: true, text: r.text ?? '', omitNewline: r.omitNewline === true };
      }
    } catch (_e) {
      // fallthrough
    }
    return NativeTermCore.echoArkTs(args ?? []);
  }

  static spawn(binPath: string, args: string[], envPairs?: string[]): TermSpawnResult {
    try {
      const r = napi.termCoreSpawn(binPath ?? '', args ?? [], envPairs ?? []);
      if (r) {
        return {
          stdout: r.stdout ?? '',
          stderr: r.stderr ?? '',
          exitCode: typeof r.exitCode === 'number' ? r.exitCode : 1
        };
      }
    } catch (e) {
      return {
        stdout: '',
        stderr: `spawn 调用失败: ${JSON.stringify(e)}\n`,
        exitCode: 126
      };
    }
    return {
      stdout: '',
      stderr: '当前运行时未提供外部进程执行能力。\n',
      exitCode: 126
    };
  }

  static chmodExec(path: string): boolean {
    try {
      return napi.termChmodExec(path ?? '') === true;
    } catch (_e) {
      return false;
    }
  }

  static spawnInterrupt(): boolean {
    try {
      return napi.termCoreSpawnInterrupt() === true;
    } catch (_e) {
      return false;
    }
  }

  static spawnIsRunning(): boolean {
    try {
      return napi.termCoreSpawnIsRunning() === true;
    } catch (_e) {
      return false;
    }
  }

  /** 解压 .tar.gz / .tgz / .tar；zip 返回 ok=false 由上层走系统解压 */
  static extract(archivePath: string, destDir: string): TermExtractResult {
    try {
      const r = napi.termCoreExtract(archivePath ?? '', destDir ?? '');
      if (r) {
        return {
          ok: r.ok === true,
          code: typeof r.code === 'number' ? r.code : -1,
          error: r.error ?? ''
        };
      }
    } catch (e) {
      return { ok: false, code: -1, error: `extract 调用失败: ${JSON.stringify(e)}` };
    }
    return { ok: false, code: -1, error: '当前运行时未提供解压能力' };
  }

  /**
   * 鸿蒙内置运行时：python / node / java / javac（编入 libentry.so，非 Linux 包）。
   * argv[0] 应为命令名。
   */
  static runtimeExec(kind: string, argv: string[]): TermSpawnResult {
    try {
      const r: TermSpawnResult = napi.termRuntimeExec(kind ?? '', argv ?? []);
      if (r) {
        const out: TermSpawnResult = {
          stdout: r.stdout ?? '',
          stderr: r.stderr ?? '',
          exitCode: typeof r.exitCode === 'number' ? r.exitCode : 1
        };
        return out;
      }
    } catch (_e) {
      const fail: TermSpawnResult = {
        stdout: '',
        stderr: 'runtime 调用失败\n',
        exitCode: 126
      };
      return fail;
    }
    const missing: TermSpawnResult = {
      stdout: '',
      stderr: '当前运行时未提供内置解释器。\n',
      exitCode: 126
    };
    return missing;
  }

  /** ELF/归档/脚本探测（adapt inspect） */
  static elfInspect(path: string): TermElfInspectResult {
    try {
      const r: TermElfInspectResult = napi.termElfInspect(path ?? '');
      if (r) {
        const out: TermElfInspectResult = {
          ok: r.ok === true,
          json: r.json ?? '',
          error: r.error ?? ''
        };
        return out;
      }
    } catch (_e) {
      const fail: TermElfInspectResult = { ok: false, json: '', error: 'elfInspect 调用失败' };
      return fail;
    }
    const missing: TermElfInspectResult = { ok: false, json: '', error: '当前运行时未提供文件探测' };
    return missing;
  }

  /** ArkTS 回退补全（与 C 表保持一致方向） */
  private static completeArkTs(prefix: string): TermCompleteResult {
    const names: string[] = [
      'help', 'clear', 'pwd', 'cd', 'root', 'pushd', 'popd',
      'ls', 'tree', 'open', 'reveal', 'mkdir', 'rmdir', 'touch',
      'rm', 'mv', 'cp', 'cat', 'head', 'tail', 'wc', 'grep', 'find',
      'stat', 'file', 'du', 'basename', 'dirname', 'realpath',
      'echo', 'printf', 'env', 'export', 'printenv', 'unset',
      'test', 'which', 'type', 'history', 'git', 'pkg', 'apk', 'tar', 'run',
      'python', 'python3', 'node', 'java', 'javac', 'adapt',
      'whoami', 'date', 'uname', 'true', 'false', 'exit'
    ];
    const matches: string[] = [];
    for (let i = 0; i < names.length; i++) {
      if (names[i].indexOf(prefix) === 0) {
        matches.push(names[i]);
      }
    }
    if (matches.length === 0) {
      return { kind: 0, text: '' };
    }
    if (matches.length === 1) {
      return { kind: 1, text: matches[0] };
    }
    let common = matches[0];
    for (let i = 1; i < matches.length; i++) {
      let j = 0;
      while (j < common.length && j < matches[i].length && common.charAt(j) === matches[i].charAt(j)) {
        j++;
      }
      common = common.substring(0, j);
    }
    if (common.length > prefix.length) {
      return { kind: 1, text: common };
    }
    return { kind: 2, text: matches.join(' ') };
  }

  private static tokenizeArkTs(line: string): string[] {
    const out: string[] = [];
    let i = 0;
    const s = line ?? '';
    while (i < s.length) {
      while (i < s.length && (s.charAt(i) === ' ' || s.charAt(i) === '\t')) {
        i++;
      }
      if (i >= s.length) {
        break;
      }
      const q = s.charAt(i);
      if (q === '"' || q === "'") {
        i++;
        let tok = '';
        while (i < s.length && s.charAt(i) !== q) {
          tok += s.charAt(i);
          i++;
        }
        if (i < s.length) {
          i++;
        }
        out.push(tok);
      } else {
        let tok = '';
        while (i < s.length && s.charAt(i) !== ' ' && s.charAt(i) !== '\t') {
          tok += s.charAt(i);
          i++;
        }
        out.push(tok);
      }
    }
    return out;
  }

  private static echoArkTs(args: string[]): TermEchoResult {
    let omit = false;
    let start = 0;
    if (args.length > 0 && args[0] === '-n') {
      omit = true;
      start = 1;
    }
    const texts: string[] = [];
    for (let i = start; i < args.length; i++) {
      texts.push(args[i]);
    }
    return { ok: true, text: texts.join(' '), omitNewline: omit };
  }
}
