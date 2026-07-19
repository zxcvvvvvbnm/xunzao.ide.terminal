/**
 * 终端可安装工具包清单。
 * node/jdk 默认内置轻量运行时；python 可通过 pkg install 升级为完整鸿蒙 CPython。
 */
export type NativePkgKind = 'runtime' | 'tool' | 'meta';

export interface NativePkgSpec {
  id: string;
  name: string;
  title: string;
  kind: NativePkgKind;
  bins: string[];
  depends: string[];
  downloadUrl: string;
  binRelPaths: string[];
  approxSizeMb: number;
  license: string;
  notes: string;
  /** true：已编入 libentry.so，未安装完整包时也可直接运行 */
  builtin: boolean;
  /**
   * 下载包为鸿蒙 NDK/ohos-sdk 构建产物（可 spawn），
   * 即使 ELF 看起来像 musl/linux 也不要当「不可执行 Linux 包」跳过。
   */
  ohosNative: boolean;
}

export class NativePkgCatalog {
  static all(): NativePkgSpec[] {
    return [
      {
        id: 'python',
        name: 'python',
        title: 'Python（完整 CPython / 轻量 pocketpy）',
        kind: 'runtime',
        bins: ['python', 'python3', 'pip', 'pip3'],
        depends: [],
        downloadUrl:
          'https://github.com/Harmonybrew/ohos-python/releases/download/3.14.5/python-3.14.5-ohos-arm64.tar.gz',
        binRelPaths: [
          'bin/python3',
          'bin/python',
          'python-3.14.5-ohos-arm64/bin/python3',
          'python-3.14.5-ohos-arm64/bin/python'
        ],
        approxSizeMb: 90,
        license: 'PSF (CPython) / MIT (pocketpy 回退)',
        notes:
          'pkg install python → 安装鸿蒙 ABI 完整 CPython 3.14（Harmonybrew，含标准库）。' +
          '未安装时回退内置 pocketpy。勿再装 Linux 版 python.org 包。',
        builtin: true,
        ohosNative: true
      },
      {
        id: 'node',
        name: 'node',
        title: 'Node（内置 QuickJS）',
        kind: 'runtime',
        bins: ['node'],
        depends: [],
        downloadUrl: '',
        binRelPaths: [],
        approxSizeMb: 0,
        license: 'MIT (QuickJS)',
        notes: '已内置鸿蒙 ABI 的 QuickJS，直接 node。无 npm 原生插件；完整 Node 请 pkg link node <路径>。',
        builtin: true,
        ohosNative: false
      },
      {
        id: 'jdk',
        name: 'jdk',
        title: 'Java（内置精简 JVM）',
        kind: 'runtime',
        bins: ['java', 'javac'],
        depends: [],
        downloadUrl: '',
        binRelPaths: [],
        approxSizeMb: 0,
        license: '循造精简实现',
        notes: '已内置鸿蒙精简 JVM/javac（HelloWorld 级）。完整 JDK 请 pkg link jdk <路径>。',
        builtin: true,
        ohosNative: false
      },
      {
        id: 'gradle',
        name: 'gradle',
        title: 'Gradle',
        kind: 'tool',
        bins: ['gradle'],
        depends: ['jdk'],
        downloadUrl: 'https://services.gradle.org/distributions/gradle-8.10.2-bin.zip',
        binRelPaths: ['bin/gradle', 'gradle'],
        approxSizeMb: 130,
        license: 'Apache-2.0',
        notes: 'Gradle 发行包为脚本+jar，需完整 JDK（pkg link）才能跑。',
        builtin: false,
        ohosNative: false
      },
      {
        id: 'npm',
        name: 'npm',
        title: 'npm',
        kind: 'meta',
        bins: ['npm', 'npx'],
        depends: ['node'],
        downloadUrl: '',
        binRelPaths: [],
        approxSizeMb: 0,
        license: '与 Node.js 相同',
        notes: '内置 QuickJS 不含 npm；请 pkg link node <本机 Node>。',
        builtin: false,
        ohosNative: false
      },
      {
        id: 'pip',
        name: 'pip',
        title: 'pip',
        kind: 'meta',
        bins: ['pip', 'pip3'],
        depends: ['python'],
        downloadUrl: '',
        binRelPaths: [],
        approxSizeMb: 0,
        license: '与 Python 相同',
        notes: '先 pkg install python（完整 CPython）后可用 pip；轻量 pocketpy 不含 pip。',
        builtin: false,
        ohosNative: false
      }
    ];
  }

  static find(name: string): NativePkgSpec | null {
    const key = (name ?? '').trim().toLowerCase();
    if (key.length === 0) {
      return null;
    }
    const all = NativePkgCatalog.all();
    for (let i = 0; i < all.length; i++) {
      if (all[i].id === key || all[i].name === key) {
        return all[i];
      }
    }
    for (let i = 0; i < all.length; i++) {
      for (let j = 0; j < all[i].bins.length; j++) {
        if (all[i].bins[j] === key) {
          return all[i];
        }
      }
    }
    return null;
  }
}
