/**
 * Linux/下载包实用适配器（方案 1）。
 * - inspect：识别 ELF/归档/脚本，不假装转换二进制
 * - apply：脚本/源码接到内置解释器；归档解压后分类；Linux ELF 明确拒绝
 * 不改动已内置的 pocketpy / QuickJS / 精简 JVM。
 */
import { zlib } from '@kit.BasicServicesKit';
import { FileNode } from '../common/FileNode';
import { FileUtils } from './FileUtils';
import { NativeTermCore } from './NativeTermCore';

export interface AdaptCmdResult {
  stdout: string;
  stderr: string;
  exitCode: number;
}

interface ElfInspectInfo {
  kind: string;
  exists?: boolean;
  size?: number;
  elfClass?: number;
  elfType?: string;
  machine?: number;
  machineName?: string;
  isLinuxLikely?: boolean;
  interpreter?: string;
  shebang?: string;
  note?: string;
  path?: string;
}

interface AdaptEntry {
  id: string;
  source: string;
  root: string;
  runnable: string[];
  skippedElf: string[];
  createdAt: number;
}

interface AdaptStore {
  entries: AdaptEntry[];
}

export class NativeAdaptManager {
  private static inst: NativeAdaptManager | null = null;
  private filesDir: string = '';
  private fileUtils = FileUtils.getInstance();
  private store: AdaptStore = { entries: [] };

  static getInstance(): NativeAdaptManager {
    if (!NativeAdaptManager.inst) {
      NativeAdaptManager.inst = new NativeAdaptManager();
    }
    return NativeAdaptManager.inst;
  }

  setFilesDir(dir: string): void {
    this.filesDir = dir ?? '';
    this.load();
  }

  async run(args: string[]): Promise<AdaptCmdResult> {
    if (args.length === 0) {
      return this.ok(this.helpText());
    }
    const sub = (args[0] ?? '').toLowerCase();
    const rest = args.slice(1);
    if (sub === 'help' || sub === '-h' || sub === '--help') {
      return this.ok(this.helpText());
    }
    if (sub === 'inspect') {
      return this.cmdInspect(rest);
    }
    if (sub === 'apply') {
      return await this.cmdApply(rest);
    }
    if (sub === 'list') {
      return this.cmdList();
    }
    if (sub === 'remove') {
      return this.cmdRemove(rest);
    }
    return this.fail(`adapt: 未知子命令 '${sub}'。输入 adapt help。\n`);
  }

  private helpText(): string {
    return [
      'adapt — 下载包实用适配（非 ELF 魔改）',
      '',
      '  adapt inspect <路径>     识别文件/ELF/归档类型',
      '  adapt apply <路径>      适配：脚本→内置解释器；归档解压分类；Linux ELF 拒绝',
      '  adapt list              已适配记录',
      '  adapt remove <id>       删除一条适配记录（不删源文件）',
      '',
      '说明：',
      '  · 不能把 Linux ELF 自动变成鸿蒙可执行（ABI 不同）。',
      '  · .py/.js/.java 等可直接用已内置的 python/node/java。',
      '  · 归档里的 Linux 二进制会跳过并写明原因。',
      ''
    ].join('\n');
  }

  private adaptRoot(): string {
    return this.fileUtils.joinPath(this.filesDir, 'xunzao-adapt');
  }

  private storePath(): string {
    return this.fileUtils.joinPath(this.adaptRoot(), 'adapt.json');
  }

  private load(): void {
    try {
      if (this.filesDir.length === 0) {
        return;
      }
      this.fileUtils.ensureDirExists(this.adaptRoot());
      const p = this.storePath();
      if (!this.fileUtils.exists(p)) {
        this.store = { entries: [] };
        return;
      }
      const raw = this.fileUtils.readFile(p);
      const obj = JSON.parse(raw) as AdaptStore;
      if (obj && obj.entries) {
        this.store = obj;
      } else {
        this.store = { entries: [] };
      }
    } catch (_e) {
      this.store = { entries: [] };
    }
  }

  private save(): void {
    try {
      this.fileUtils.ensureDirExists(this.adaptRoot());
      this.fileUtils.writeFile(this.storePath(), JSON.stringify(this.store, null, 2));
    } catch (_e) {
      // ignore
    }
  }

  private inspectFs(fsPath: string): ElfInspectInfo {
    const r = NativeTermCore.elfInspect(fsPath);
    if (!r.ok || !r.json || r.json.length === 0) {
      return { kind: 'error', note: r.error.length > 0 ? r.error : 'inspect failed', exists: false };
    }
    try {
      return JSON.parse(r.json) as ElfInspectInfo;
    } catch (_e) {
      return { kind: 'error', note: 'invalid inspect json', exists: false };
    }
  }

  private formatInspect(info: ElfInspectInfo, displayPath: string): string {
    const lines: string[] = [`路径: ${displayPath}`, `类型: ${info.kind ?? '?'}`];
    if (info.size !== undefined) {
      lines.push(`大小: ${info.size}`);
    }
    if (info.kind === 'elf') {
      lines.push(`ELF: class=${info.elfClass ?? '?'} type=${info.elfType ?? '?'} arch=${info.machineName ?? '?'}`);
      if (info.interpreter && info.interpreter.length > 0) {
        lines.push(`解释器: ${info.interpreter}`);
      }
      lines.push(`Linux 可能性: ${info.isLinuxLikely ? '高（勿直接 exec）' : '低/未知'}`);
    }
    if (info.shebang && info.shebang.length > 0) {
      lines.push(`Shebang: ${info.shebang}`);
    }
    if (info.note && info.note.length > 0) {
      lines.push(`说明: ${info.note}`);
    }
    lines.push('');
    return lines.join('\n');
  }

  private cmdInspect(args: string[]): AdaptCmdResult {
    if (args.length === 0) {
      return this.fail('adapt inspect: 缺少路径\n');
    }
    const display = args[0];
    const fsPath = this.fileUtils.getFsPath(display);
    const info = this.inspectFs(fsPath);
    if (info.kind === 'error' && info.exists === false && (!info.note || info.note.indexOf('not found') < 0)) {
      // still print
    }
    return this.ok(this.formatInspect(info, display));
  }

  private cmdList(): AdaptCmdResult {
    this.load();
    if (this.store.entries.length === 0) {
      return this.ok('(尚无适配记录)\n');
    }
    const lines: string[] = [];
    for (let i = 0; i < this.store.entries.length; i++) {
      const e = this.store.entries[i];
      lines.push(`${e.id}`);
      lines.push(`  源: ${e.source}`);
      lines.push(`  根: ${e.root}`);
      lines.push(`  可跑: ${e.runnable.length > 0 ? e.runnable.join(', ') : '(无)'}`);
      if (e.skippedElf.length > 0) {
        lines.push(`  跳过 ELF: ${e.skippedElf.length} 个`);
      }
    }
    lines.push('');
    return this.ok(lines.join('\n'));
  }

  private cmdRemove(args: string[]): AdaptCmdResult {
    if (args.length === 0) {
      return this.fail('adapt remove: 缺少 id\n');
    }
    this.load();
    const id = args[0];
    const next: AdaptEntry[] = [];
    let found = false;
    for (let i = 0; i < this.store.entries.length; i++) {
      if (this.store.entries[i].id === id) {
        found = true;
      } else {
        next.push(this.store.entries[i]);
      }
    }
    if (!found) {
      return this.fail(`adapt remove: 无此 id ${id}\n`);
    }
    this.store.entries = next;
    this.save();
    return this.ok(`已删除记录 ${id}（目录未自动删除）\n`);
  }

  private async cmdApply(args: string[]): Promise<AdaptCmdResult> {
    if (args.length === 0) {
      return this.fail('adapt apply: 缺少路径\n');
    }
    if (this.filesDir.length === 0) {
      return this.fail('adapt apply: 无法访问应用数据目录\n');
    }
    const display = args[0];
    const fsPath = this.fileUtils.getFsPath(display);
    const info = this.inspectFs(fsPath);
    const log: string[] = [];
    log.push(this.formatInspect(info, display).trimEnd());
    log.push('---- apply ----');

    if (info.kind === 'missing' || info.exists === false) {
      return this.fail(`adapt apply: 文件不存在: ${display}\n`);
    }

    if (info.kind === 'elf' && info.isLinuxLikely) {
      log.push('结果: 拒绝');
      log.push('原因: 这是 Linux ELF，鸿蒙 ABI 不兼容，无法自动转换成可执行文件。');
      log.push('建议:');
      log.push('  · 脚本类任务改用内置: python / node / java');
      log.push('  · 本机已有鸿蒙或兼容程序: pkg link <名> <路径>');
      log.push('');
      return { stdout: log.join('\n') + '\n', stderr: '', exitCode: 1 };
    }

    if (info.kind === 'python' || info.kind === 'javascript' || info.kind === 'java_src' ||
      info.kind === 'java_class' || info.kind === 'script') {
      const how = this.suggestRunCommand(info.kind, display);
      log.push('结果: 无需转换，直接用内置运行时');
      log.push(`请执行: ${how}`);
      log.push('');
      this.recordEntry(`file-${Date.now()}`, display, fsPath, [how], []);
      return this.ok(log.join('\n') + '\n');
    }

    if (info.kind === 'jar') {
      log.push('结果: JAR 完整支持有限');
      log.push('建议: pkg link jdk <本机 java>，或拆成 .java/.class 用内置精简 JVM。');
      log.push('');
      return { stdout: log.join('\n') + '\n', stderr: '', exitCode: 1 };
    }

    if (info.kind === 'zip' || info.kind === 'gzip' || info.kind === 'tar') {
      return await this.applyArchive(display, fsPath, info.kind, log);
    }

    log.push('结果: 未识别为可适配类型');
    log.push('可用 adapt inspect 查看详情。');
    log.push('');
    return { stdout: log.join('\n') + '\n', stderr: '', exitCode: 1 };
  }

  private suggestRunCommand(kind: string, path: string): string {
    if (kind === 'python') {
      return `python "${path}"`;
    }
    if (kind === 'javascript') {
      return `node "${path}"`;
    }
    if (kind === 'java_src') {
      return `javac "${path}" && java <类名>`;
    }
    if (kind === 'java_class') {
      return `java "${path}"`;
    }
    if (kind === 'script') {
      return `（按 shebang）或用 python/node 打开`;
    }
    return path;
  }

  private async applyArchive(display: string, fsPath: string, kind: string, log: string[]): Promise<AdaptCmdResult> {
    this.fileUtils.ensureDirExists(this.adaptRoot());
    const base = this.fileUtils.getFileName(display).replace(/\.(tar\.gz|tgz|tar|zip)$/i, '');
    const id = `arc-${base}-${Date.now()}`;
    const dest = this.fileUtils.joinPath(this.adaptRoot(), id);
    this.fileUtils.ensureDirExists(dest);
    log.push(`解压到: ${dest}`);

    try {
      if (kind === 'zip') {
        await zlib.decompressFile(fsPath, dest);
      } else {
        const er = NativeTermCore.extract(fsPath, this.fileUtils.getFsPath(dest));
        if (!er.ok) {
          return this.fail(`adapt apply: 解压失败: ${er.error}\n`);
        }
      }
    } catch (e) {
      return this.fail(`adapt apply: 解压异常: ${JSON.stringify(e)}\n`);
    }

    const runnable: string[] = [];
    const skippedElf: string[] = [];
    this.scanTree(dest, dest, runnable, skippedElf, 0);

    log.push(`可运行脚本/源码: ${runnable.length}`);
    for (let i = 0; i < runnable.length && i < 30; i++) {
      log.push(`  + ${runnable[i]}`);
    }
    if (runnable.length > 30) {
      log.push(`  … 另有 ${runnable.length - 30} 个`);
    }
    log.push(`跳过 Linux/可疑 ELF: ${skippedElf.length}`);
    for (let i = 0; i < skippedElf.length && i < 15; i++) {
      log.push(`  - ${skippedElf[i]}`);
    }
    if (skippedElf.length > 15) {
      log.push(`  … 另有 ${skippedElf.length - 15} 个`);
    }

    if (runnable.length === 0 && skippedElf.length > 0) {
      log.push('');
      log.push('结果: 归档主要是 Linux 二进制，无法自动转译。');
      log.push('建议改用内置 python/node/java，或 pkg link 本机程序。');
      this.recordEntry(id, display, dest, runnable, skippedElf);
      return { stdout: log.join('\n') + '\n', stderr: '', exitCode: 1 };
    }

    log.push('');
    log.push('结果: 已解压并分类。对可运行项使用内置解释器，例如:');
    if (runnable.length > 0) {
      const first = runnable[0];
      const lower = first.toLowerCase();
      if (lower.endsWith('.py')) {
        log.push(`  python "${first}"`);
      } else if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
        log.push(`  node "${first}"`);
      } else if (lower.endsWith('.java')) {
        log.push(`  javac "${first}"`);
      } else {
        log.push(`  (见上列表)`);
      }
    }
    log.push(`记录 id: ${id}（adapt list 可查）`);
    log.push('');
    this.recordEntry(id, display, dest, runnable, skippedElf);
    return this.ok(log.join('\n') + '\n');
  }

  private scanTree(root: string, dir: string, runnable: string[], skippedElf: string[], depth: number): void {
    if (depth > 12) {
      return;
    }
    let nodes: FileNode[] = [];
    try {
      nodes = this.fileUtils.listDir(dir);
    } catch (_e) {
      return;
    }
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      const full = n.path && n.path.length > 0 ? n.path : this.fileUtils.joinPath(dir, n.name);
      if (n.isDirectory) {
        this.scanTree(root, full, runnable, skippedElf, depth + 1);
        continue;
      }
      const fsPath = this.fileUtils.getFsPath(full);
      const info = this.inspectFs(fsPath);
      const rel = full.indexOf(root) === 0 ? full.substring(root.length).replace(/^[/\\]/, '') : full;
      if (info.kind === 'elf' && info.isLinuxLikely) {
        skippedElf.push(rel);
        continue;
      }
      if (info.kind === 'python' || info.kind === 'javascript' || info.kind === 'java_src' ||
        info.kind === 'java_class' || info.kind === 'script') {
        runnable.push(full);
      }
    }
  }

  private recordEntry(id: string, source: string, root: string, runnable: string[], skippedElf: string[]): void {
    this.load();
    this.store.entries.unshift({
      id: id,
      source: source,
      root: root,
      runnable: runnable.slice(0, 200),
      skippedElf: skippedElf.slice(0, 200),
      createdAt: Date.now()
    });
    if (this.store.entries.length > 50) {
      this.store.entries = this.store.entries.slice(0, 50);
    }
    this.save();
  }

  private ok(stdout: string): AdaptCmdResult {
    return { stdout: stdout.endsWith('\n') ? stdout : stdout + '\n', stderr: '', exitCode: 0 };
  }

  private fail(msg: string): AdaptCmdResult {
    return { stdout: '', stderr: msg.endsWith('\n') ? msg : msg + '\n', exitCode: 1 };
  }
}
