/**
 * 本地 Git 子集（无 GPL）：读写工程内 .git，不依赖外部 git 二进制。
 * 网络 clone/push 后续可接 isomorphic-git（MIT）。
 */
import { FileUtils } from './FileUtils';

export interface NativeGitResult {
  stdout: string;
  stderr: string;
  exitCode: number;
}

export class NativeGit {
  private readonly fileUtils: FileUtils = FileUtils.getInstance();

  run(cwd: string, args: string[]): NativeGitResult {
    if (args.length === 0 || args[0] === 'help' || args[0] === '--help') {
      return this.ok([
        '用法: git <命令>',
        '  git init',
        '  git status',
        '  git branch',
        '  git rev-parse --abbrev-ref HEAD',
        '  git log [-n N]',
        '  git remote -v',
        ''
      ].join('\n'));
    }
    const cmd = args[0];
    const rest = args.slice(1);
    if (cmd === '--version' || cmd === 'version') {
      return this.ok('git version 0.1.0\n');
    }
    if (cmd === 'init') {
      return this.cmdInit(cwd);
    }
    const gitDir = this.findGitDir(cwd);
    if (gitDir.length === 0 && cmd !== 'init') {
      return this.fail('fatal: 不是 git 仓库（未找到 .git）。请先执行 git init。\n');
    }
    if (cmd === 'status') {
      return this.cmdStatus(cwd, gitDir);
    }
    if (cmd === 'branch') {
      return this.cmdBranch(gitDir, rest);
    }
    if (cmd === 'rev-parse') {
      return this.cmdRevParse(gitDir, rest);
    }
    if (cmd === 'log') {
      return this.cmdLog(gitDir, rest);
    }
    if (cmd === 'remote') {
      return this.cmdRemote(gitDir, rest);
    }
    if (cmd === 'clone' || cmd === 'pull' || cmd === 'push' || cmd === 'fetch') {
      return this.fail(`git ${cmd}: 当前不支持此操作。\n`);
    }
    return this.fail(`git: '${cmd}' 不是可用的 git 命令。输入 git help 查看帮助。\n`);
  }

  private ok(stdout: string): NativeGitResult {
    return { stdout: stdout.endsWith('\n') ? stdout : stdout + '\n', stderr: '', exitCode: 0 };
  }

  private fail(msg: string): NativeGitResult {
    return { stdout: '', stderr: msg.endsWith('\n') ? msg : msg + '\n', exitCode: 1 };
  }

  private findGitDir(start: string): string {
    let cur = this.fileUtils.getFsPath(start);
    for (let i = 0; i < 40; i++) {
      const gitPath = this.fileUtils.joinPath(cur, '.git');
      if (this.fileUtils.exists(gitPath)) {
        if (this.fileUtils.isDirectory(gitPath)) {
          return gitPath;
        }
        // .git 文件（worktree）：读 gitdir:
        try {
          const content = this.fileUtils.readFile(gitPath).trim();
          if (content.indexOf('gitdir:') === 0) {
            const rel = content.substring(7).trim();
            return this.fileUtils.getFsPath(
              rel.startsWith('/') || rel.indexOf(':') >= 0 ? rel : this.fileUtils.joinPath(cur, rel)
            );
          }
        } catch (_e) {
          // ignore
        }
      }
      const parent = this.fileUtils.getParentPath(cur);
      if (parent === cur || parent.length === 0) {
        break;
      }
      cur = parent;
    }
    return '';
  }

  private cmdInit(cwd: string): NativeGitResult {
    const gitDir = this.fileUtils.joinPath(cwd, '.git');
    if (this.fileUtils.exists(gitDir)) {
      return this.ok('已存在 git 仓库，重新初始化略过。\n');
    }
    if (!this.fileUtils.ensureDirExists(this.fileUtils.joinPath(gitDir, 'objects')) ||
      !this.fileUtils.ensureDirExists(this.fileUtils.joinPath(gitDir, 'refs/heads')) ||
      !this.fileUtils.ensureDirExists(this.fileUtils.joinPath(gitDir, 'refs/tags'))) {
      return this.fail('git init: 创建 .git 失败\n');
    }
    const headOk = this.fileUtils.writeFile(this.fileUtils.joinPath(gitDir, 'HEAD'), 'ref: refs/heads/main\n');
    const cfg = '[core]\n\trepositoryformatversion = 0\n\tfilemode = false\n\tbare = false\n';
    const cfgOk = this.fileUtils.writeFile(this.fileUtils.joinPath(gitDir, 'config'), cfg);
    if (!headOk || !cfgOk) {
      return this.fail('git init: 写入失败\n');
    }
    return this.ok(`Initialized empty Git repository in ${gitDir}/\n`);
  }

  private readHeadRef(gitDir: string): string {
    try {
      const head = this.fileUtils.readFile(this.fileUtils.joinPath(gitDir, 'HEAD')).trim();
      if (head.indexOf('ref:') === 0) {
        return head.substring(4).trim();
      }
      return head;
    } catch (_e) {
      return '';
    }
  }

  private readRef(gitDir: string, ref: string): string {
    try {
      return this.fileUtils.readFile(this.fileUtils.joinPath(gitDir, ref)).trim();
    } catch (_e) {
      return '';
    }
  }

  private branchNameFromHead(gitDir: string): string {
    const ref = this.readHeadRef(gitDir);
    if (ref.indexOf('refs/heads/') === 0) {
      return ref.substring('refs/heads/'.length);
    }
    if (ref.length >= 7) {
      return `(HEAD detached at ${ref.substring(0, 7)})`;
    }
    return 'unknown';
  }

  private cmdStatus(cwd: string, gitDir: string): NativeGitResult {
    const branch = this.branchNameFromHead(gitDir);
    const lines: string[] = [`On branch ${branch}`, ''];
    const ref = this.readHeadRef(gitDir);
    let sha = '';
    if (ref.indexOf('refs/') === 0) {
      sha = this.readRef(gitDir, ref);
    } else {
      sha = ref;
    }
    if (sha.length === 0) {
      lines.push('No commits yet');
      lines.push('');
      lines.push('nothing to commit');
    } else {
      lines.push(`HEAD ${sha.substring(0, 12)}`);
      lines.push(`working tree: ${cwd}`);
    }
    lines.push('');
    return this.ok(lines.join('\n'));
  }

  private cmdBranch(gitDir: string, args: string[]): NativeGitResult {
    const heads = this.fileUtils.joinPath(gitDir, 'refs/heads');
    if (!this.fileUtils.exists(heads)) {
      return this.ok('');
    }
    const current = this.branchNameFromHead(gitDir);
    try {
      const nodes = this.fileUtils.listDir(heads);
      const names: string[] = [];
      for (let i = 0; i < nodes.length; i++) {
        if (!nodes[i].isDirectory) {
          names.push(nodes[i].name);
        }
      }
      names.sort();
      const lines: string[] = [];
      for (let i = 0; i < names.length; i++) {
        const mark = names[i] === current ? '* ' : '  ';
        lines.push(mark + names[i]);
      }
      if (lines.length === 0) {
        lines.push(`* ${current}`);
      }
      return this.ok(lines.join('\n') + '\n');
    } catch (_e) {
      return this.ok(`* ${current}\n`);
    }
  }

  private cmdRevParse(gitDir: string, args: string[]): NativeGitResult {
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '--abbrev-ref' && i + 1 < args.length && args[i + 1] === 'HEAD') {
        return this.ok(this.branchNameFromHead(gitDir) + '\n');
      }
      if (args[i] === 'HEAD') {
        const ref = this.readHeadRef(gitDir);
        if (ref.indexOf('refs/') === 0) {
          const sha = this.readRef(gitDir, ref);
          return this.ok((sha.length > 0 ? sha : ref) + '\n');
        }
        return this.ok(ref + '\n');
      }
    }
    return this.fail('git rev-parse: 支持 --abbrev-ref HEAD / HEAD\n');
  }

  private cmdLog(gitDir: string, args: string[]): NativeGitResult {
    let n = 5;
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-n' && i + 1 < args.length) {
        const v = parseInt(args[i + 1], 10);
        if (!isNaN(v) && v > 0) {
          n = Math.min(v, 20);
        }
      }
      if (args[i].startsWith('-') && args[i].length > 1 && args[i].charAt(1) >= '0' && args[i].charAt(1) <= '9') {
        const v = parseInt(args[i].substring(1), 10);
        if (!isNaN(v) && v > 0) {
          n = Math.min(v, 20);
        }
      }
    }
    const ref = this.readHeadRef(gitDir);
    let sha = ref.indexOf('refs/') === 0 ? this.readRef(gitDir, ref) : ref;
    if (sha.length === 0) {
      return this.fail('fatal: 尚无提交\n');
    }
    // 无 zlib 解包时：输出 SHA 链提示；若存在 logs/HEAD 则读明文日志
    const logPath = this.fileUtils.joinPath(gitDir, 'logs/HEAD');
    if (this.fileUtils.exists(logPath)) {
      try {
        const content = this.fileUtils.readFile(logPath);
        const lines = content.split('\n');
        const out: string[] = [];
        for (let i = lines.length - 1; i >= 0 && out.length < n; i--) {
          const line = lines[i].trim();
          if (line.length === 0) {
            continue;
          }
          // oldSHA newSHA name email timestamp\tmessage
          const tab = line.indexOf('\t');
          const meta = tab >= 0 ? line.substring(0, tab) : line;
          const msg = tab >= 0 ? line.substring(tab + 1) : '';
          const parts = meta.split(' ');
          if (parts.length >= 2) {
            const newSha = parts[1];
            out.push(`commit ${newSha}`);
            if (msg.length > 0) {
              out.push(`    ${msg}`);
            }
            out.push('');
          }
        }
        if (out.length > 0) {
          return this.ok(out.join('\n'));
        }
      } catch (_e) {
        // fallthrough
      }
    }
    return this.ok(`commit ${sha}\n`);
  }

  private cmdRemote(gitDir: string, args: string[]): NativeGitResult {
    if (args.length > 0 && args[0] !== '-v') {
      return this.fail('git remote: 当前支持 remote -v\n');
    }
    const cfgPath = this.fileUtils.joinPath(gitDir, 'config');
    if (!this.fileUtils.exists(cfgPath)) {
      return this.ok('');
    }
    try {
      const cfg = this.fileUtils.readFile(cfgPath);
      const lines = cfg.split('\n');
      let section = '';
      const remotes: Map<string, string> = new Map();
      let url = '';
      let name = '';
      for (let i = 0; i < lines.length; i++) {
        const raw = lines[i].trim();
        if (raw.indexOf('[') === 0) {
          if (name.length > 0 && url.length > 0) {
            remotes.set(name, url);
          }
          name = '';
          url = '';
          const mName = NativeGit.parseRemoteSection(raw);
          if (mName.length > 0) {
            section = 'remote';
            name = mName;
          } else {
            section = '';
          }
          continue;
        }
        if (section === 'remote' && raw.indexOf('url') === 0) {
          const eq = raw.indexOf('=');
          if (eq >= 0) {
            url = raw.substring(eq + 1).trim();
          }
        }
      }
      if (name.length > 0 && url.length > 0) {
        remotes.set(name, url);
      }
      const keys: string[] = [];
      remotes.forEach((_u: string, k: string): void => {
        keys.push(k);
      });
      keys.sort();
      const out: string[] = [];
      for (let i = 0; i < keys.length; i++) {
        const u = remotes.get(keys[i]) ?? '';
        out.push(`${keys[i]}\t${u} (fetch)`);
        out.push(`${keys[i]}\t${u} (push)`);
      }
      return this.ok(out.length > 0 ? out.join('\n') + '\n' : '');
    } catch (_e) {
      return this.fail('git remote: 读取 config 失败\n');
    }
  }

  /** 解析 [remote "origin"] */
  private static parseRemoteSection(line: string): string {
    const prefix = '[remote "';
    if (line.indexOf(prefix) !== 0) {
      return '';
    }
    const end = line.lastIndexOf('"]');
    if (end <= prefix.length) {
      return '';
    }
    return line.substring(prefix.length, end);
  }
}
