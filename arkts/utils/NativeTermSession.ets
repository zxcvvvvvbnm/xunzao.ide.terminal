/**
 * 自研终端会话：行编辑 + 调用 NativeShell。
 * Prompt 按终端列数 + CJK 双宽截断，避免路径莫名折行。
 */
import { NativeShell, NativeShellResult } from './NativeShell';
import { NativeTermCore, TermCompleteResult } from './NativeTermCore';
import { NativeProcessRunner } from './NativeProcessRunner';

export type NativeTermWriteFn = (text: string) => void;

export class NativeTermSession {
  readonly id: string;
  private shell: NativeShell = new NativeShell();
  private lineBuf: string = '';
  /** 光标在 lineBuf 中的位置（行业终端：支持左右键） */
  private cursor: number = 0;
  private writeOut: NativeTermWriteFn = NativeTermSession.noopWriter;
  private projectRoot: string = '';
  private filesDir: string = '';
  private started: boolean = false;
  private histIndex: number = -1;
  private histDraft: string = '';
  private cols: number = 80;
  private pendingRuns: string[] = [];
  /** 异步命令执行中（pkg / 外部进程） */
  private busy: boolean = false;
  private runGen: number = 0;

  private static noopWriter: NativeTermWriteFn = (_t: string): void => {
    // unbound
  };

  constructor(id: string) {
    this.id = id;
  }

  bindWriter(fn: NativeTermWriteFn): void {
    this.writeOut = fn;
    this.flushPendingRuns();
  }

  /** IDE「运行」：把命令打进可见会话（回车执行） */
  runVisibleCommand(command: string): void {
    const cmd = (command ?? '').trim();
    if (cmd.length === 0) {
      return;
    }
    if (!this.started || this.writeOut === NativeTermSession.noopWriter || this.busy) {
      // 去重：避免连续重复排队
      if (this.pendingRuns.length === 0 ||
        this.pendingRuns[this.pendingRuns.length - 1] !== cmd) {
        this.pendingRuns.push(cmd);
      }
      return;
    }
    // 丢弃未提交的半行输入
    if (this.lineBuf.length > 0) {
      this.writeOut('^C\r\n');
      this.lineBuf = '';
      this.cursor = 0;
      this.writeOut(this.getPrompt());
    }
    this.feedInput(cmd + '\r');
  }

  private flushPendingRuns(): void {
    if (!this.started || this.writeOut === NativeTermSession.noopWriter) {
      return;
    }
    if (this.pendingRuns.length === 0) {
      return;
    }
    const list = this.pendingRuns.slice();
    this.pendingRuns = [];
    for (let i = 0; i < list.length; i++) {
      this.runVisibleCommand(list[i]);
    }
  }

  setCols(cols: number): void {
    if (cols >= 20 && cols <= 500) {
      this.cols = cols;
    }
  }

  setRoots(projectRoot: string, filesDir: string): void {
    this.projectRoot = projectRoot ?? '';
    this.filesDir = filesDir ?? '';
    this.shell.setRoots(this.projectRoot, this.filesDir);
  }

  execLine(line: string): NativeShellResult {
    this.shell.setRoots(this.projectRoot, this.filesDir);
    return this.shell.exec(line);
  }

  getBootBanner(): string {
    return '\r\n欢迎使用 xunzao 终端。输入 help 查看命令。\r\n\r\n';
  }

  /**
   * 显示宽度：ASCII=1，CJK/全角≈2（与 xterm 东亚宽一致）。
   * 路径换行主因：按「字符数」截断，中文实际占两列，超出 cols 被 xterm 软换行。
   */
  private static dispWidth(s: string): number {
    let w = 0;
    for (let i = 0; i < s.length; i++) {
      const c = s.charCodeAt(i);
      if (c <= 0x1f || (c >= 0x7f && c <= 0x9f)) {
        continue;
      }
      // 粗略东亚宽
      if (c >= 0x1100 && (
        c <= 0x115f || c === 0x2329 || c === 0x232a ||
        (c >= 0x2e80 && c <= 0xa4cf) || (c >= 0xac00 && c <= 0xd7a3) ||
        (c >= 0xf900 && c <= 0xfaff) || (c >= 0xfe10 && c <= 0xfe6f) ||
        (c >= 0xff01 && c <= 0xff60) || (c >= 0xffe0 && c <= 0xffe6) ||
        (c >= 0x20000 && c <= 0x2fffd)
      )) {
        w += 2;
      } else {
        w += 1;
      }
    }
    return w;
  }

  private static ellipsizeLeft(s: string, maxW: number): string {
    if (maxW < 4) {
      return '…';
    }
    if (NativeTermSession.dispWidth(s) <= maxW) {
      return s;
    }
    const ell = '…';
    const budget = maxW - NativeTermSession.dispWidth(ell);
    let out = '';
    let w = 0;
    for (let i = s.length - 1; i >= 0; i--) {
      const ch = s.charAt(i);
      const cw = NativeTermSession.dispWidth(ch);
      if (w + cw > budget) {
        break;
      }
      out = ch + out;
      w += cw;
    }
    return ell + out;
  }

  getPrompt(): string {
    const cwd = this.shell.getCwd();
    let short = cwd;
    const root = this.projectRoot.length > 0 ? this.projectRoot : this.filesDir;
    if (root.length > 0) {
      let rootFs = root.replace(/\\/g, '/');
      let cwdN = cwd.replace(/\\/g, '/');
      // 去掉常见 URI 前缀，便于匹配工程根
      const stripUri = (p: string): string => {
        let s = p;
        if (s.indexOf('file://docs') === 0) {
          s = s.substring('file://docs'.length);
        } else if (s.indexOf('file://') === 0) {
          s = s.substring('file://'.length);
        }
        return s;
      };
      rootFs = stripUri(rootFs);
      cwdN = stripUri(cwdN);
      while (rootFs.endsWith('/') && rootFs.length > 1) {
        rootFs = rootFs.substring(0, rootFs.length - 1);
      }
      while (cwdN.endsWith('/') && cwdN.length > 1) {
        cwdN = cwdN.substring(0, cwdN.length - 1);
      }
      if (cwdN === rootFs || cwdN.indexOf(rootFs + '/') === 0) {
        const rel = cwdN.substring(rootFs.length);
        short = '~' + (rel.length > 0 ? rel : '');
      } else {
        // 非工程内：只保留末两级，避免整段绝对路径铺满一行
        const parts = cwdN.split('/');
        if (parts.length > 2) {
          short = '…/' + parts[parts.length - 2] + '/' + parts[parts.length - 1];
        }
      }
    }
    const prefix = 'xunzao:';
    const suffix = '$ ';
    const maxPath = Math.max(8, this.cols - NativeTermSession.dispWidth(prefix) -
      NativeTermSession.dispWidth(suffix) - 1);
    short = NativeTermSession.ellipsizeLeft(short, maxPath);
    return `${prefix}${short}${suffix}`;
  }

  bootOrReset(clearFirst: boolean): void {
    this.shell.setRoots(this.projectRoot, this.filesDir);
    this.lineBuf = '';
    this.cursor = 0;
    this.histIndex = -1;
    this.histDraft = '';
    this.busy = false;
    this.runGen++;
    if (clearFirst) {
      this.writeOut('\x1b[2J\x1b[H');
    }
    this.writeOut(this.getBootBanner());
    this.writeOut(this.getPrompt());
    this.started = true;
    this.flushPendingRuns();
  }

  ensureStarted(): void {
    if (!this.started) {
      this.bootOrReset(false);
    }
  }

  feedInput(data: string): void {
    this.ensureStarted();
    if (!data || data.length === 0) {
      return;
    }
    for (let i = 0; i < data.length; i++) {
      const ch = data.charAt(i);
      const code = data.charCodeAt(i);

      // 执行中：仅响应 Ctrl+C
      if (this.busy) {
        if (code === 3) {
          this.interruptRunning();
        }
        continue;
      }

      if (ch === '\r' || ch === '\n') {
        this.submitLine();
        continue;
      }
      // Tab 补全
      if (code === 9) {
        this.doTabComplete();
        continue;
      }
      if (code === 127 || code === 8) {
        this.backspaceAtCursor();
        continue;
      }
      if (code === 3) {
        this.writeOut('^C\r\n');
        this.lineBuf = '';
        this.cursor = 0;
        this.histIndex = -1;
        this.histDraft = '';
        this.writeOut(this.getPrompt());
        continue;
      }
      if (code === 12) {
        this.writeOut('\x1b[2J\x1b[H');
        this.writeOut(this.getPrompt());
        this.writeOut(this.lineBuf);
        this.cursor = this.lineBuf.length;
        continue;
      }
      if (code === 27) {
        let j = i + 1;
        if (j < data.length && data.charAt(j) === '[') {
          j++;
          let seq = '';
          while (j < data.length) {
            const c = data.charCodeAt(j);
            seq += data.charAt(j);
            if ((c >= 0x40 && c <= 0x7e) || c === 27) {
              break;
            }
            j++;
          }
          i = j;
          if (seq === 'A') {
            this.historyUp();
          } else if (seq === 'B') {
            this.historyDown();
          } else if (seq === 'C') {
            this.moveCursor(1);
          } else if (seq === 'D') {
            this.moveCursor(-1);
          } else if (seq === 'H' || seq === '1~') {
            this.moveCursorTo(0);
          } else if (seq === 'F' || seq === '4~') {
            this.moveCursorTo(this.lineBuf.length);
          }
          continue;
        }
        continue;
      }
      if (code < 32) {
        continue;
      }
      if (this.histIndex >= 0) {
        this.histIndex = -1;
        this.histDraft = '';
      }
      this.insertAtCursor(ch);
    }
  }

  private insertAtCursor(ch: string): void {
    if (this.cursor >= this.lineBuf.length) {
      this.lineBuf += ch;
      this.cursor = this.lineBuf.length;
      this.writeOut(ch);
      return;
    }
    this.lineBuf = this.lineBuf.substring(0, this.cursor) + ch + this.lineBuf.substring(this.cursor);
    this.cursor += 1;
    // 重绘光标后内容
    const rest = this.lineBuf.substring(this.cursor - 1);
    this.writeOut(rest);
    // 把光标移回插入点之后
    const back = rest.length - 1;
    for (let k = 0; k < back; k++) {
      this.writeOut('\x1b[D');
    }
  }

  private backspaceAtCursor(): void {
    if (this.cursor <= 0) {
      return;
    }
    if (this.cursor >= this.lineBuf.length) {
      this.lineBuf = this.lineBuf.substring(0, this.lineBuf.length - 1);
      this.cursor = this.lineBuf.length;
      this.writeOut('\b \b');
      return;
    }
    this.lineBuf = this.lineBuf.substring(0, this.cursor - 1) + this.lineBuf.substring(this.cursor);
    this.cursor -= 1;
    this.writeOut('\x1b[D');
    const rest = this.lineBuf.substring(this.cursor);
    this.writeOut(rest + ' ');
    for (let k = 0; k < rest.length + 1; k++) {
      this.writeOut('\x1b[D');
    }
  }

  private moveCursor(delta: number): void {
    const next = this.cursor + delta;
    if (next < 0 || next > this.lineBuf.length) {
      return;
    }
    if (delta < 0) {
      for (let k = 0; k < -delta; k++) {
        this.writeOut('\x1b[D');
      }
    } else {
      for (let k = 0; k < delta; k++) {
        this.writeOut('\x1b[C');
      }
    }
    this.cursor = next;
  }

  private moveCursorTo(pos: number): void {
    const p = pos < 0 ? 0 : (pos > this.lineBuf.length ? this.lineBuf.length : pos);
    this.moveCursor(p - this.cursor);
  }

  private doTabComplete(): void {
    // 取光标前最后一个 token
    const before = this.lineBuf.substring(0, this.cursor);
    let start = before.lastIndexOf(' ');
    start = start < 0 ? 0 : start + 1;
    const prefix = before.substring(start);
    const isFirst = start === 0;

    let r: TermCompleteResult = { kind: 0, text: '' };
    if (isFirst) {
      r = NativeTermCore.complete(prefix);
    }
    // 非首词，或首词无命令匹配时：尝试路径补全
    if (!isFirst || r.kind === 0) {
      const pr = this.shell.completePath(prefix);
      if (pr.kind !== 0) {
        r = { kind: pr.kind, text: pr.text };
      }
    }
    if (r.kind === 0 || r.text.length === 0) {
      return;
    }
    if (r.kind === 2) {
      this.writeOut('\r\n' + r.text + '\r\n');
      this.writeOut(this.getPrompt());
      this.writeOut(this.lineBuf);
      this.cursor = this.lineBuf.length;
      return;
    }
    // kind 1：替换当前 token；命令名后自动补空格（路径目录已带 /）
    const completed = r.text;
    const suffix = this.lineBuf.substring(this.cursor);
    const addSpace = isFirst && !completed.endsWith('/') && suffix.length === 0;
    const newLine = this.lineBuf.substring(0, start) + completed + (addSpace ? ' ' : '') + suffix;
    const newCursor = start + completed.length + (addSpace ? 1 : 0);
    this.redrawLineAfterComplete(newLine, newCursor);
  }

  private redrawLineAfterComplete(newLine: string, newCursor: number): void {
    // 回到行首（相对 prompt 后）：用 \r + prompt + 新内容
    this.writeOut('\r');
    this.writeOut(this.getPrompt());
    this.writeOut(newLine);
    // 若有多余旧字符，用空格清掉（简化：整行重绘）
    this.lineBuf = newLine;
    this.cursor = newCursor <= newLine.length ? newCursor : newLine.length;
    // 移到目标光标
    const back = newLine.length - this.cursor;
    for (let k = 0; k < back; k++) {
      this.writeOut('\x1b[D');
    }
  }

  private historyUp(): void {
    const hist = this.shell.getHistory();
    if (hist.length === 0) {
      return;
    }
    if (this.histIndex < 0) {
      this.histDraft = this.lineBuf;
      this.histIndex = hist.length - 1;
    } else if (this.histIndex > 0) {
      this.histIndex--;
    } else {
      return;
    }
    this.replaceLine(hist[this.histIndex]);
  }

  private historyDown(): void {
    const hist = this.shell.getHistory();
    if (this.histIndex < 0) {
      return;
    }
    if (this.histIndex < hist.length - 1) {
      this.histIndex++;
      this.replaceLine(hist[this.histIndex]);
      return;
    }
    this.histIndex = -1;
    this.replaceLine(this.histDraft);
    this.histDraft = '';
  }

  private replaceLine(text: string): void {
    // 回到行首重绘
    this.writeOut('\r');
    this.writeOut(this.getPrompt());
    // 清掉可能更长的旧行：先写空格再回车重绘（简化用 ANSI 清到行尾）
    this.writeOut('\x1b[K');
    this.lineBuf = text;
    this.cursor = text.length;
    if (text.length > 0) {
      this.writeOut(text);
    }
  }

  private submitLine(): void {
    const line = this.lineBuf;
    this.lineBuf = '';
    this.cursor = 0;
    this.histIndex = -1;
    this.histDraft = '';
    this.writeOut('\r\n');
    if (this.shell.needsAsync(line)) {
      this.busy = true;
      const gen = ++this.runGen;
      this.shell.execAsync(line).then((result: NativeShellResult) => {
        if (gen !== this.runGen) {
          return;
        }
        this.busy = false;
        this.writeResult(result);
        this.writeOut(this.getPrompt());
        this.flushPendingRuns();
      }).catch((e: Error) => {
        if (gen !== this.runGen) {
          return;
        }
        this.busy = false;
        this.writeOut(`错误: ${e.message}\r\n`);
        this.writeOut(this.getPrompt());
        this.flushPendingRuns();
      });
      return;
    }
    const result = this.shell.exec(line);
    this.writeResult(result);
    this.writeOut(this.getPrompt());
  }

  /** 中断当前异步命令（Ctrl+C / IDE 停止） */
  interruptRunning(): void {
    if (!this.busy) {
      return;
    }
    this.runGen++;
    NativeProcessRunner.interrupt();
    this.busy = false;
    this.writeOut('^C\r\n');
    this.writeOut(this.getPrompt());
  }

  isBusy(): boolean {
    return this.busy;
  }

  private writeResult(result: NativeShellResult): void {
    if (result.clearScreen) {
      this.writeOut('\x1b[2J\x1b[H');
    }
    if (result.stdout.length > 0) {
      this.writeOut(result.stdout.replace(/\n/g, '\r\n'));
      if (!result.stdout.endsWith('\n')) {
        this.writeOut('\r\n');
      }
    }
    if (result.stderr.length > 0) {
      this.writeOut(result.stderr.replace(/\n/g, '\r\n'));
      if (!result.stderr.endsWith('\n')) {
        this.writeOut('\r\n');
      }
    }
  }
}

export class NativeTermSessionStore {
  private static map: Map<string, NativeTermSession> = new Map();

  static getOrCreate(id: string): NativeTermSession {
    let s = NativeTermSessionStore.map.get(id);
    if (!s) {
      s = new NativeTermSession(id);
      NativeTermSessionStore.map.set(id, s);
    }
    return s;
  }

  static remove(id: string): void {
    NativeTermSessionStore.map.delete(id);
  }

  static reset(id: string, projectRoot: string, filesDir: string, writeOut: NativeTermWriteFn): void {
    const s = NativeTermSessionStore.getOrCreate(id);
    s.bindWriter(writeOut);
    s.setRoots(projectRoot, filesDir);
    s.bootOrReset(true);
  }

  static interruptActive(): void {
    NativeTermSessionStore.map.forEach((s: NativeTermSession) => {
      if (s.isBusy()) {
        s.interruptRunning();
      }
    });
  }
}
