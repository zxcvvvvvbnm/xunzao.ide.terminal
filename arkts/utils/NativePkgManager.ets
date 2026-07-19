/**
 * 沙箱包管理：下载 / 解压 / 登记 / 解析可执行文件。
 * 对应终端命令：pkg … ；apk 仅为兼容提示并转到 pkg。
 */
import { FileUtils } from './FileUtils';
import { NativePkgCatalog, NativePkgSpec } from './NativePkgCatalog';
import { NativeTermCore } from './NativeTermCore';
import { zlib, BusinessError } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const PKG_LOG_DOMAIN: number = 0x3305;
const PKG_LOG_TAG: string = 'NativePkg';

export interface PkgCmdResult {
  stdout: string;
  stderr: string;
  exitCode: number;
}

interface InstalledRecord {
  id: string;
  root: string;
  bins: Record<string, string>;
  source: string;
  installedAt: number;
}

interface InstalledStore {
  packages: InstalledRecord[];
}

export class NativePkgManager {
  private static inst: NativePkgManager | null = null;
  private filesDir: string = '';
  private readonly fileUtils: FileUtils = FileUtils.getInstance();
  private store: InstalledStore = { packages: [] };
  private loaded: boolean = false;

  static getInstance(): NativePkgManager {
    if (!NativePkgManager.inst) {
      NativePkgManager.inst = new NativePkgManager();
    }
    return NativePkgManager.inst;
  }

  setFilesDir(dir: string): void {
    this.filesDir = dir ?? '';
    this.loaded = false;
  }

  private pkgRoot(): string {
    return this.fileUtils.joinPath(this.filesDir, 'xunzao-pkg');
  }

  private statePath(): string {
    return this.fileUtils.joinPath(this.pkgRoot(), 'installed.json');
  }

  private ensureRoot(): boolean {
    if (this.filesDir.length === 0) {
      return false;
    }
    return this.fileUtils.ensureDirExists(this.pkgRoot());
  }

  private load(): void {
    if (this.loaded) {
      return;
    }
    this.loaded = true;
    this.store = { packages: [] };
    if (!this.ensureRoot()) {
      return;
    }
    try {
      if (!this.fileUtils.exists(this.statePath())) {
        return;
      }
      const raw = this.fileUtils.readFile(this.statePath());
      const parsed = JSON.parse(raw) as InstalledStore;
      if (parsed && parsed.packages) {
        this.store = parsed;
      }
    } catch (_e) {
      this.store = { packages: [] };
    }
  }

  private save(): void {
    if (!this.ensureRoot()) {
      return;
    }
    try {
      this.fileUtils.writeFile(this.statePath(), JSON.stringify(this.store));
    } catch (_e) {
      // ignore
    }
  }

  /** 解析已安装命令的绝对路径；未装返回空 */
  resolveBin(cmd: string): string {
    this.load();
    const key = (cmd ?? '').toLowerCase();
    for (let i = 0; i < this.store.packages.length; i++) {
      const bins = this.store.packages[i].bins;
      const path = bins[key];
      if (path && path.length > 0) {
        return path;
      }
    }
    return '';
  }

  isInstalled(id: string): boolean {
    this.load();
    for (let i = 0; i < this.store.packages.length; i++) {
      if (this.store.packages[i].id === id) {
        return true;
      }
    }
    return false;
  }

  async run(args: string[]): Promise<PkgCmdResult> {
    this.load();
    if (args.length === 0 || args[0] === 'help' || args[0] === '-h' || args[0] === '--help') {
      return this.ok(this.helpText());
    }
    const sub = args[0].toLowerCase();
    if (sub === 'list') {
      return this.cmdList();
    }
    if (sub === 'search') {
      return this.cmdSearch(args.slice(1));
    }
    if (sub === 'installed') {
      return this.cmdInstalled();
    }
    if (sub === 'info') {
      return this.cmdInfo(args.slice(1));
    }
    if (sub === 'install') {
      return await this.cmdInstall(args.slice(1));
    }
    if (sub === 'update' || sub === 'upgrade') {
      return await this.cmdUpdate(args.slice(1));
    }
    if (sub === 'remove' || sub === 'uninstall') {
      return this.cmdRemove(args.slice(1));
    }
    if (sub === 'link') {
      return this.cmdLink(args.slice(1));
    }
    if (sub === 'which') {
      return this.cmdWhich(args.slice(1));
    }
    return this.fail(`pkg: 未知子命令 '${sub}'。输入 pkg help。\n`);
  }

  private helpText(): string {
    return [
      '包管理 pkg',
      '',
      '  pkg list                 查看可安装包',
      '  pkg search 关键词        搜索',
      '  pkg installed            已安装列表',
      '  pkg info <名>            查看详情',
      '  pkg install <名>         安装（可用 --url 指定地址）',
      '  pkg update <名>          卸载后重新安装（更新）',
      '  pkg link <名> <路径>     关联本机可执行文件',
      '  pkg remove <名>          卸载',
      '  pkg which <命令>         查看命令路径',
      '',
      '说明：支持自动解压 .zip / .tar.gz / .tgz / .tar。',
      'node / java 默认内置轻量运行时（见 pkg list 中 +）。',
      '完整 Python：pkg install python（鸿蒙 ABI CPython，约 90MB，需联网）。',
      '',
      '示例：',
      '  pkg install python',
      '  python --version',
      '  node -e "console.log(1+1)"',
      ''
    ].join('\n');
  }

  private ok(stdout: string): PkgCmdResult {
    return { stdout: stdout.endsWith('\n') ? stdout : stdout + '\n', stderr: '', exitCode: 0 };
  }

  private fail(msg: string): PkgCmdResult {
    return { stdout: '', stderr: msg.endsWith('\n') ? msg : msg + '\n', exitCode: 1 };
  }

  private cmdList(): PkgCmdResult {
    const all = NativePkgCatalog.all();
    const lines: string[] = ['ID          SIZE   TITLE', '----------------------------------------'];
    for (let i = 0; i < all.length; i++) {
      const p = all[i];
      const mark = p.builtin ? '+' : (this.isInstalled(p.id) ? '*' : ' ');
      const installed = this.isInstalled(p.id);
      let size = '-';
      if (p.id === 'python' && p.downloadUrl.length > 0) {
        size = installed ? '已装' : `~${p.approxSizeMb}MB`;
      } else if (p.builtin) {
        size = '内置';
      } else if (p.approxSizeMb > 0) {
        size = `${p.approxSizeMb}MB`;
      }
      const star = installed ? '*' : mark;
      lines.push(`${star}${NativePkgManager.pad(p.id, 10)} ${NativePkgManager.pad(size, 6)} ${p.title}`);
    }
    lines.push('');
    lines.push('+/* = 可用；python 请 pkg install python 升级完整 CPython');
    return this.ok(lines.join('\n'));
  }

  private cmdSearch(args: string[]): PkgCmdResult {
    const q = (args[0] ?? '').toLowerCase();
    if (q.length === 0) {
      return this.fail('pkg search: 缺少关键词\n');
    }
    const all = NativePkgCatalog.all();
    const lines: string[] = [];
    for (let i = 0; i < all.length; i++) {
      const p = all[i];
      const hay = `${p.id} ${p.title} ${p.notes} ${p.bins.join(' ')}`.toLowerCase();
      if (hay.indexOf(q) >= 0) {
        lines.push(`${p.id}\t${p.title}`);
      }
    }
    return this.ok(lines.length > 0 ? lines.join('\n') + '\n' : '无匹配\n');
  }

  private cmdInstalled(): PkgCmdResult {
    this.load();
    if (this.store.packages.length === 0) {
      return this.ok('(无已安装包)\n');
    }
    const lines: string[] = [];
    for (let i = 0; i < this.store.packages.length; i++) {
      const r = this.store.packages[i];
      lines.push(`${r.id}\t${r.root}\t${r.source}`);
    }
    return this.ok(lines.join('\n') + '\n');
  }

  private cmdInfo(args: string[]): PkgCmdResult {
    const spec = NativePkgCatalog.find(args[0] ?? '');
    if (!spec) {
      return this.fail('pkg info: 未知包名\n');
    }
    const lines = [
      `id: ${spec.id}`,
      `title: ${spec.title}`,
      `kind: ${spec.kind}`,
      `bins: ${spec.bins.join(', ')}`,
      `depends: ${spec.depends.length > 0 ? spec.depends.join(', ') : '(none)'}`,
      `size≈: ${spec.approxSizeMb}MB`,
      `license: ${spec.license}`,
      `builtin: ${spec.builtin ? 'yes (鸿蒙内置)' : 'no'}`,
      `url: ${spec.downloadUrl.length > 0 ? spec.downloadUrl : '(内置或需 --url / link)'}`,
      `installed: ${this.isInstalled(spec.id) || spec.builtin ? 'yes' : 'no'}`,
      `notes: ${spec.notes}`,
      ''
    ];
    return this.ok(lines.join('\n'));
  }

  private cmdWhich(args: string[]): PkgCmdResult {
    if (args.length === 0) {
      return this.fail('pkg which: 缺少命令名\n');
    }
    const p = this.resolveBin(args[0]);
    if (p.length === 0) {
      return this.fail(`pkg which: 未安装 ${args[0]}\n`);
    }
    return this.ok(p + '\n');
  }

  private cmdLink(args: string[]): PkgCmdResult {
    if (args.length < 2) {
      return this.fail('pkg link: 用法 pkg link <包名> <可执行文件路径>\n');
    }
    const spec = NativePkgCatalog.find(args[0]);
    if (!spec) {
      return this.fail(`pkg link: 未知包 ${args[0]}\n`);
    }
    const binPath = args[1];
    if (!this.fileUtils.exists(binPath)) {
      return this.fail(`pkg link: 路径不存在: ${binPath}\n`);
    }
    const bins: Record<string, string> = {};
    for (let i = 0; i < spec.bins.length; i++) {
      bins[spec.bins[i]] = binPath;
    }
    this.upsert({
      id: spec.id,
      root: this.fileUtils.getParentPath(binPath),
      bins: bins,
      source: `link:${binPath}`,
      installedAt: Date.now()
    });
    return this.ok(`已链接 ${spec.id} → ${binPath}\n`);
  }

  private cmdRemove(args: string[]): PkgCmdResult {
    if (args.length === 0) {
      return this.fail('pkg remove: 缺少包名\n');
    }
    const id = (NativePkgCatalog.find(args[0])?.id) ?? args[0].toLowerCase();
    this.load();
    const next: InstalledRecord[] = [];
    let found = false;
    let root = '';
    for (let i = 0; i < this.store.packages.length; i++) {
      if (this.store.packages[i].id === id) {
        found = true;
        root = this.store.packages[i].root;
        continue;
      }
      next.push(this.store.packages[i]);
    }
    if (!found) {
      return this.fail(`pkg remove: 未安装 ${id}\n`);
    }
    this.store.packages = next;
    this.save();
    if (root.length > 0 && root.indexOf(this.pkgRoot()) === 0) {
      this.fileUtils.delete(root);
    }
    return this.ok(`已卸载 ${id}\n`);
  }

  private async cmdUpdate(args: string[]): Promise<PkgCmdResult> {
    if (args.length === 0) {
      return this.fail('pkg update: 缺少包名\n');
    }
    const id = args[0].toLowerCase();
    if (this.isInstalled(id)) {
      const rm = this.cmdRemove([id]);
      if (rm.exitCode !== 0) {
        return rm;
      }
    }
    const r = await this.cmdInstall(args);
    if (r.exitCode === 0) {
      return this.ok(`已更新 ${id}\n${r.stdout}`);
    }
    return r;
  }

  private async cmdInstall(args: string[]): Promise<PkgCmdResult> {
    if (this.filesDir.length === 0) {
      return this.fail('pkg install: 无法访问应用数据目录\n');
    }
    let name = '';
    let customUrl = '';
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '--url' && i + 1 < args.length) {
        customUrl = args[i + 1];
        i++;
        continue;
      }
      if (!args[i].startsWith('-') && name.length === 0) {
        name = args[i];
      }
    }
    if (name.length === 0) {
      return this.fail('pkg install: 缺少包名。见 pkg list\n');
    }
    let spec = NativePkgCatalog.find(name);
    if (!spec) {
      return this.fail(`pkg install: 未知包 '${name}'。pkg list 查看。\n`);
    }
    // meta → 依赖
    if (spec.kind === 'meta' && spec.depends.length > 0) {
      const dep = NativePkgCatalog.find(spec.depends[0]);
      if (dep) {
        const r = await this.cmdInstall(customUrl.length > 0 ? [dep.id, '--url', customUrl] : [dep.id]);
        if (r.exitCode !== 0) {
          return r;
        }
        return this.ok(`${spec.id} 已通过依赖 ${dep.id} 提供。\n${r.stdout}`);
      }
    }
    for (let i = 0; i < spec.depends.length; i++) {
      if (!this.isInstalled(spec.depends[i])) {
        const depR = await this.cmdInstall([spec.depends[i]]);
        if (depR.exitCode !== 0) {
          return this.fail(`依赖 ${spec.depends[i]} 安装失败：\n${depR.stderr}`);
        }
      }
    }
    if (this.isInstalled(spec.id) && customUrl.length === 0) {
      return this.ok(`${spec.id} 已安装。重新安装请先 pkg remove ${spec.id}\n`);
    }
    // 仅「纯内置、无可下载完整版」时直接提示已可用
    if (spec.builtin && customUrl.length === 0 && spec.downloadUrl.length === 0) {
      return this.ok(
        `${spec.id} 已内置鸿蒙运行时，可直接使用：${spec.bins.join(' / ')}\n` +
          `${spec.notes}\n` +
          `验证：${spec.bins[0]} --version\n` +
          `若需本机完整发行版：pkg link ${spec.id} <可执行路径>\n`
      );
    }
    const url = customUrl.length > 0 ? customUrl : spec.downloadUrl;
    if (url.length === 0) {
      return this.fail(
        `pkg install ${spec.id}: 无默认下载地址。\n` +
          `请：pkg install ${spec.id} --url <zip|tar.gz>\n` +
          `或：pkg link ${spec.id} <可执行路径>\n`
      );
    }
    if (!this.ensureRoot()) {
      return this.fail('pkg install: 无法创建包目录\n');
    }
    const targetRoot = this.fileUtils.joinPath(this.pkgRoot(), spec.id);
    this.fileUtils.ensureDirExists(targetRoot);
    const lower = url.toLowerCase();
    const isZip = lower.indexOf('.zip') >= 0;
    const isTgz = lower.indexOf('.tar.gz') >= 0 || lower.endsWith('.tgz');
    const archiveName = isZip ? `${spec.id}-dl.zip` : (isTgz ? `${spec.id}-dl.tgz` : `${spec.id}-dl.bin`);
    const archivePath = this.fileUtils.joinPath(this.pkgRoot(), archiveName);

    try {
      const log: string[] = [`正在下载 ${spec.id} …`, url];
      await this.downloadToFile(url, archivePath);
      log.push(`已保存: ${archivePath}`);
      if (isZip) {
        log.push('正在解压 zip …');
        await zlib.decompressFile(archivePath, targetRoot);
        log.push(`已解压到 ${targetRoot}`);
      } else if (isTgz || lower.endsWith('.tar')) {
        log.push(isTgz ? '正在解压 tar.gz …' : '正在解压 tar …');
        const er = NativeTermCore.extract(
          this.fileUtils.getFsPath(archivePath),
          this.fileUtils.getFsPath(targetRoot)
        );
        if (!er.ok) {
          return this.fail(`解压失败: ${er.error}\n文件: ${archivePath}\n`);
        }
        log.push(`已解压到 ${targetRoot}`);
      } else {
        // 单文件当可执行
        const destBin = this.fileUtils.joinPath(targetRoot, spec.id);
        this.fileUtils.copyFileWithName(archivePath, targetRoot, spec.id);
        const bins: Record<string, string> = {};
        for (let i = 0; i < spec.bins.length; i++) {
          bins[spec.bins[i]] = destBin;
        }
        this.upsert({
          id: spec.id,
          root: targetRoot,
          bins: bins,
          source: url,
          installedAt: Date.now()
        });
        log.push(`已安装为单文件可执行: ${destBin}`);
        return this.ok(log.join('\n') + '\n');
      }

      const bins = this.discoverBins(spec, targetRoot);
      const binKeys: string[] = Object.keys(bins);
      if (binKeys.length === 0) {
        log.push('警告：未自动找到可执行文件，请手动：');
        log.push(`  pkg link ${spec.id} <路径>`);
      }
      for (let i = 0; i < binKeys.length; i++) {
        const bp = bins[binKeys[i]];
        NativeTermCore.chmodExec(this.fileUtils.getFsPath(bp));
        // 同目录常见解释器也一并提权
        const parent = this.fileUtils.getParentPath(bp);
        this.chmodKnownLibs(parent);
      }
      this.upsert({
        id: spec.id,
        root: targetRoot,
        bins: bins,
        source: url,
        installedAt: Date.now()
      });
      log.push(`安装完成: ${spec.id}`);
      for (let i = 0; i < binKeys.length; i++) {
        log.push(`  ${binKeys[i]} -> ${bins[binKeys[i]]}`);
      }
      if (spec.id === 'python') {
        log.push('已安装鸿蒙完整 CPython。请执行：python --version');
        log.push('若仍异常，可设 PYTHONHOME 或 pkg remove python 后重装。');
      } else {
        log.push('如无法运行（ABI 不兼容），请使用 pkg link 关联本机可执行文件。');
      }
      return this.ok(log.join('\n') + '\n');
    } catch (e) {
      return this.fail(`pkg install 失败: ${this.formatDownloadError(e)}\n`);
    }
  }

  /** bin 同级 ../lib 下的 .so 提权，便于动态链接 */
  private chmodKnownLibs(binDir: string): void {
    const home = this.fileUtils.getParentPath(binDir);
    const libDir = this.fileUtils.joinPath(home, 'lib');
    if (!this.fileUtils.exists(libDir) || !this.fileUtils.isDirectory(libDir)) {
      return;
    }
    try {
      const nodes = this.fileUtils.listDir(libDir);
      for (let i = 0; i < nodes.length; i++) {
        if (nodes[i].isDirectory) {
          continue;
        }
        const n = nodes[i].name;
        if (n.indexOf('.so') >= 0 || n.indexOf('libpython') === 0) {
          NativeTermCore.chmodExec(this.fileUtils.getFsPath(this.fileUtils.joinPath(libDir, n)));
        }
      }
    } catch (_e) {
      // ignore
    }
  }

  /** 已安装包的前缀目录（含 lib/pythonX.Y），供 PYTHONHOME */
  resolveRuntimeHome(cmd: string): string {
    this.load();
    const key = (cmd ?? '').toLowerCase();
    for (let i = 0; i < this.store.packages.length; i++) {
      const bins = this.store.packages[i].bins;
      const path = bins[key];
      if (path && path.length > 0) {
        // .../bin/python3 → 上一级为 prefix
        const binDir = this.fileUtils.getParentPath(path);
        const base = this.fileUtils.getFileName(binDir).toLowerCase();
        if (base === 'bin') {
          return this.fileUtils.getParentPath(binDir);
        }
        return this.store.packages[i].root;
      }
    }
    return '';
  }

  /** 该命令是否来自标记为 ohosNative 的已安装包 */
  isOhosNativeLinked(cmd: string): boolean {
    const linked = this.resolveBin(cmd);
    if (linked.length === 0) {
      return false;
    }
    this.load();
    const key = (cmd ?? '').toLowerCase();
    for (let i = 0; i < this.store.packages.length; i++) {
      const rec = this.store.packages[i];
      if (!rec.bins[key] || rec.bins[key] !== linked) {
        continue;
      }
      const spec = NativePkgCatalog.find(rec.id);
      if (spec && spec.ohosNative) {
        return true;
      }
      // 兼容：源地址含 ohos-python
      if ((rec.source ?? '').indexOf('ohos-python') >= 0) {
        return true;
      }
    }
    return false;
  }

  /** 把 HTTP/IO 错误翻译成可读说明（避免被误读成「磁盘写入受限」） */
  private formatDownloadError(e: BusinessError | Error | string | Object): string {
    let code = 0;
    let msg = '';
    if (typeof e === 'string') {
      msg = e;
    } else if (e instanceof Error) {
      msg = e.message;
    } else {
      try {
        const be = e as BusinessError;
        if (typeof be.code === 'number') {
          code = be.code;
        }
        if (typeof be.message === 'string' && be.message.length > 0) {
          msg = be.message;
        } else {
          msg = JSON.stringify(e);
        }
      } catch (_err) {
        msg = '未知错误';
      }
    }
    // HarmonyOS http：response exceeds maxLimit → 2300023 / curl 23
    if (code === 2300023 || msg.indexOf('maximum limit') >= 0 || msg.indexOf('maxLimit') >= 0) {
      return '下载失败：安装包超过系统单次 HTTP 响应上限。请换用较小的 zip，或使用 pkg link 关联本机已有程序。';
    }
    // curl 56 / ECONNRESET：对端重置，常见于 GitHub 等外网不稳定（不是磁盘写入问题）
    if (code === 2300056 || code === 56 ||
      msg.indexOf('Failed to receive') >= 0 ||
      msg.indexOf('receive data from the peer') >= 0 ||
      msg.indexOf('Connection reset') >= 0 ||
      msg.indexOf('ECONNRESET') >= 0) {
      return '下载失败：网络中断（连接被对端重置）。多见于无法稳定访问 GitHub/外网。' +
        '可换网络、用 pkg install <名> --url <国内镜像>，或 pkg link <名> <本机路径>。' +
        '这与磁盘写入无关：应用沙箱目录可写。';
    }
    if (code === 2300003 || msg.indexOf('Could not resolve') >= 0) {
      return '下载失败：无法解析主机，请检查网络。';
    }
    if (code === 2300006 || msg.indexOf('Timeout') >= 0 || msg.indexOf('timeout') >= 0) {
      return '下载失败：网络超时，请重试。';
    }
    if (msg.indexOf('HTTP ') === 0) {
      return `下载失败：${msg}`;
    }
    // 已是中文说明则原样返回
    if (msg.indexOf('下载失败') === 0 || msg.indexOf('网络') >= 0) {
      return msg;
    }
    return msg.length > 0 ? msg : `未知错误 code=${code}`;
  }

  private discoverBins(spec: NativePkgSpec, root: string): Record<string, string> {
    const bins: Record<string, string> = {};
    for (let i = 0; i < spec.binRelPaths.length; i++) {
      const cand = this.fileUtils.joinPath(root, spec.binRelPaths[i]);
      if (this.fileUtils.exists(cand) && !this.fileUtils.isDirectory(cand)) {
        for (let j = 0; j < spec.bins.length; j++) {
          if (!bins[spec.bins[j]]) {
            bins[spec.bins[j]] = cand;
          }
        }
        break;
      }
    }
    // 浅层扫描 bin/
    const binDir = this.fileUtils.joinPath(root, 'bin');
    if (this.fileUtils.exists(binDir) && this.fileUtils.isDirectory(binDir)) {
      try {
        const nodes = this.fileUtils.listDir(binDir);
        for (let i = 0; i < nodes.length; i++) {
          if (nodes[i].isDirectory) {
            continue;
          }
          const n = nodes[i].name.toLowerCase();
          for (let j = 0; j < spec.bins.length; j++) {
            if (n === spec.bins[j] || n.indexOf(spec.bins[j]) === 0) {
              bins[spec.bins[j]] = this.fileUtils.joinPath(binDir, nodes[i].name);
            }
          }
        }
      } catch (_e) {
        // ignore
      }
    }
    // 一层子目录里的 bin/
    try {
      const tops = this.fileUtils.listDir(root);
      for (let i = 0; i < tops.length; i++) {
        if (!tops[i].isDirectory) {
          continue;
        }
        const subBin = this.fileUtils.joinPath(this.fileUtils.joinPath(root, tops[i].name), 'bin');
        if (!this.fileUtils.exists(subBin)) {
          continue;
        }
        const nodes = this.fileUtils.listDir(subBin);
        for (let k = 0; k < nodes.length; k++) {
          if (nodes[k].isDirectory) {
            continue;
          }
          const n = nodes[k].name.toLowerCase();
          for (let j = 0; j < spec.bins.length; j++) {
            if (!bins[spec.bins[j]] && (n === spec.bins[j] || n.indexOf(spec.bins[j]) === 0)) {
              bins[spec.bins[j]] = this.fileUtils.joinPath(subBin, nodes[k].name);
            }
          }
        }
      }
    } catch (_e) {
      // ignore
    }
    return bins;
  }

  private upsert(rec: InstalledRecord): void {
    this.load();
    const next: InstalledRecord[] = [];
    for (let i = 0; i < this.store.packages.length; i++) {
      if (this.store.packages[i].id !== rec.id) {
        next.push(this.store.packages[i]);
      }
    }
    next.push(rec);
    this.store.packages = next;
    this.save();
  }

  private async downloadToFile(url: string, destPath: string): Promise<void> {
    const candidates = this.buildDownloadCandidates(url);
    let lastErr: Error = new Error('下载失败');
    for (let i = 0; i < candidates.length; i++) {
      const u = candidates[i];
      for (let attempt = 1; attempt <= 2; attempt++) {
        hilog.info(PKG_LOG_DOMAIN, PKG_LOG_TAG,
          'download try %{public}d/%{public}d attempt=%{public}d url=%{public}s dest=%{public}s',
          i + 1, candidates.length, attempt, u, destPath);
        console.info(`[PKG_DL] try ${i + 1}/${candidates.length} attempt=${attempt} url=${u}`);
        try {
          const bytes = await this.downloadOnce(u, destPath);
          hilog.info(PKG_LOG_DOMAIN, PKG_LOG_TAG,
            'download ok bytes=%{public}d url=%{public}s', bytes, u);
          console.info(`[PKG_DL] ok bytes=${bytes} url=${u}`);
          return;
        } catch (e) {
          const err = new Error(this.formatDownloadError(e as Object));
          lastErr = err;
          hilog.error(PKG_LOG_DOMAIN, PKG_LOG_TAG,
            'download fail attempt=%{public}d url=%{public}s err=%{public}s',
            attempt, u, err.message);
          console.error(`[PKG_DL] fail attempt=${attempt} url=${u} err=${err.message}`);
        }
      }
    }
    throw lastErr;
  }

  /** 原地址 + 国内常用镜像候选（GitHub / Node 官网） */
  private buildDownloadCandidates(url: string): string[] {
    const out: string[] = [];
    const pushUnique = (u: string): void => {
      if (u.length === 0) {
        return;
      }
      for (let i = 0; i < out.length; i++) {
        if (out[i] === u) {
          return;
        }
      }
      out.push(u);
    };
    pushUnique(url);
    // Node：官网 ↔ 国内镜像互备
    if (url.indexOf('https://nodejs.org/dist/') === 0) {
      pushUnique(url.replace('https://nodejs.org/dist/', 'https://npmmirror.com/mirrors/node/'));
    }
    if (url.indexOf('https://npmmirror.com/mirrors/node/') === 0) {
      pushUnique(url.replace('https://npmmirror.com/mirrors/node/', 'https://nodejs.org/dist/'));
    }
    // GitHub releases → 镜像前缀
    if (url.indexOf('https://github.com/') === 0) {
      pushUnique('https://ghproxy.net/' + url);
      pushUnique('https://mirror.ghproxy.com/' + url);
      pushUnique('https://gitdl.cn/' + url);
    }
    return out;
  }

  private async downloadOnce(url: string, destPath: string): Promise<number> {
    const parent = this.fileUtils.getParentPath(destPath);
    this.fileUtils.ensureDirExists(parent);
    if (this.fileUtils.exists(destPath)) {
      this.fileUtils.delete(destPath);
    }
    const name = this.fileUtils.getFileName(destPath);
    this.fileUtils.createFile(parent, name);

    const fsPath = this.fileUtils.getFsPath(destPath);
    const maxBody = 200 * 1024 * 1024;
    const client = http.createHttp();
    let file: fs.File | null = null;
    let received = 0;
    let streamErr = '';
    const t0 = Date.now();
    try {
      file = fs.openSync(fsPath, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      const onData = (chunk: ArrayBuffer): void => {
        if (!file || streamErr.length > 0) {
          return;
        }
        received += chunk.byteLength;
        if (received > maxBody) {
          streamErr = 'maximum limit';
          return;
        }
        try {
          fs.writeSync(file.fd, chunk);
        } catch (writeErr) {
          streamErr = `写入失败: ${JSON.stringify(writeErr)}`;
        }
        // 每约 2MB 打一次进度，方便对照 hilog
        if (received === chunk.byteLength || (received % (2 * 1024 * 1024)) < chunk.byteLength) {
          hilog.info(PKG_LOG_DOMAIN, PKG_LOG_TAG,
            'download progress bytes=%{public}d', received);
        }
      };
      client.on('dataReceive', onData);
      const code = await client.requestInStream(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 30000,
        readTimeout: 300000,
        maxLimit: maxBody,
        header: {
          'User-Agent': 'xunzao-ide-pkg/1.0',
          'Accept': '*/*'
        }
      });
      client.off('dataReceive', onData);
      const ms = Date.now() - t0;
      hilog.info(PKG_LOG_DOMAIN, PKG_LOG_TAG,
        'download stream done code=%{public}d bytes=%{public}d ms=%{public}d',
        code, received, ms);
      console.info(`[PKG_DL] stream done code=${code} bytes=${received} ms=${ms}`);
      if (streamErr.length > 0) {
        throw new Error(streamErr);
      }
      if (code < 200 || code >= 300) {
        throw new Error(`HTTP ${code}`);
      }
      if (received <= 0) {
        throw new Error('下载内容为空');
      }
      return received;
    } catch (e) {
      try {
        if (this.fileUtils.exists(destPath)) {
          this.fileUtils.delete(destPath);
        }
      } catch (_cleanup) {
        // ignore
      }
      throw new Error(this.formatDownloadError(e as Object));
    } finally {
      try {
        if (file) {
          fs.closeSync(file);
        }
      } catch (_c) {
        // ignore
      }
      client.destroy();
    }
  }

  private static pad(s: string, w: number): string {
    if (s.length >= w) {
      return s;
    }
    let out = s;
    while (out.length < w) {
      out += ' ';
    }
    return out;
  }
}
