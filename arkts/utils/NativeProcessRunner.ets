/**
 * 尝试执行沙箱内已安装的外部二进制。
 * 当前 SDK 已移除 process.runCmd，改为 C/NAPI spawn。
 */
import { NativeTermCore, TermSpawnResult } from './NativeTermCore';

export interface ProcessRunResult {
  stdout: string;
  stderr: string;
  exitCode: number;
}

export class NativeProcessRunner {
  private static cancelRequested: boolean = false;

  /** Ctrl+C / 停止：请求中断当前子进程 */
  static interrupt(): boolean {
    NativeProcessRunner.cancelRequested = true;
    return NativeTermCore.spawnInterrupt();
  }

  static isRunning(): boolean {
    return NativeTermCore.spawnIsRunning();
  }

  static async run(
    binPath: string,
    args: string[],
    _cwd: string,
    _timeoutMs: number = 120000,
    envPairs: string[] = []
  ): Promise<ProcessRunResult> {
    if (!binPath || binPath.length === 0) {
      return { stdout: '', stderr: '无可执行路径\n', exitCode: 127 };
    }
    NativeProcessRunner.cancelRequested = false;
    try {
      const r: TermSpawnResult = NativeTermCore.spawn(binPath, args ?? [], envPairs);
      if (NativeProcessRunner.cancelRequested || r.exitCode === 130) {
        return {
          stdout: r.stdout,
          stderr: NativeProcessRunner.appendCancel(r.stderr),
          exitCode: 130
        };
      }
      return { stdout: r.stdout, stderr: r.stderr, exitCode: r.exitCode };
    } catch (e) {
      if (NativeProcessRunner.cancelRequested) {
        return { stdout: '', stderr: '^C\n', exitCode: 130 };
      }
      return {
        stdout: '',
        stderr:
          `无法启动外部进程: ${JSON.stringify(e)}\n` +
            `路径: ${binPath}\n` +
            '请使用 pkg link <包名> <可执行文件路径> 关联可用程序。\n',
        exitCode: 126
      };
    } finally {
      NativeProcessRunner.cancelRequested = false;
    }
  }

  private static appendCancel(stderr: string): string {
    if (stderr.indexOf('^C') >= 0) {
      return stderr;
    }
    if (stderr.length === 0 || stderr.endsWith('\n')) {
      return stderr + '^C\n';
    }
    return stderr + '\n^C\n';
  }
}
