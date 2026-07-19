import { fileIo as fs } from '@kit.CoreFileKit';
import { fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FileNode } from '../common/FileNode';
import { ResourceSearchHit } from '../common/FileNode';
import { common } from '@kit.AbilityKit';

export class FileUtils {
  private static instance: FileUtils | null = null;
  private context: common.UIAbilityContext | null = null;
  private dirIndexCache: Record<string, FileNode[]> = {};
  private indexedRoots: string[] = [];

  static getInstance(): FileUtils {
    if (!FileUtils.instance) {
      FileUtils.instance = new FileUtils();
    }
    return FileUtils.instance;
  }

  setContext(ctx: common.UIAbilityContext): void {
    this.context = ctx;
  }

  getFsPath(uriOrPath: string): string {
    try {
      if (uriOrPath.startsWith('file://')) {
        const fileUriObject = new fileUri.FileUri(uriOrPath);
        return fileUriObject.path;
      }
    } catch (e) {
      // 转换失败则返回原值
    }
    return uriOrPath;
  }

  pathEquals(pathA: string, pathB: string): boolean {
    if (pathA === pathB) {
      return true;
    }
    return this.getFsPath(pathA) === this.getFsPath(pathB);
  }

  getFileType(fileName: string): string | undefined {
    const dotIndex = fileName.lastIndexOf('.');
    if (dotIndex === -1) return undefined;
    return fileName.substring(dotIndex + 1).toLowerCase();
  }

  private textExtensions: string[] = [
    'txt', 'md', 'markdown', 'log', 'ini', 'conf', 'cfg',
    'ts', 'tsx', 'js', 'jsx', 'mjs', 'cjs', 'ets', 'java', 'kt', 'kts', 'c', 'cpp', 'cc', 'h', 'hpp',
    'py', 'json', 'json5', 'xml', 'html', 'htm', 'css', 'scss', 'less', 'sass',
    'yml', 'yaml', 'sh', 'bash', 'bat', 'cmd', 'ps1', 'gradle', 'properties', 'gitignore',
    'dockerfile', 'makefile', 'cmake', 'toml', 'env', 'vue', 'sql', 'rs', 'go', 'rb', 'php',
    'cs', 'swift', 'm', 'mm', 'r', 'lua', 'pl', 'vb', 'asm', 's', 'lock', 'editorconfig',
    'npmrc', 'nvmrc', 'prettierrc', 'eslintrc', 'babelrc', 'proto', 'graphql', 'gql', 'svg'
  ];

  private binaryExtensions: string[] = [
    'exe', 'dll', 'so', 'dylib', 'bin', 'obj', 'o', 'a', 'lib',
    'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'jar', 'war',
    'apk', 'hap', 'ipa', 'deb', 'rpm', 'msi', 'dmg',
    'woff', 'woff2', 'ttf', 'otf', 'eot',
    'mp3', 'mp4', 'avi', 'mkv', 'mov', 'wav', 'flac', 'aac',
    'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx',
    'class', 'pyc', 'pyo', 'wasm', 'dat', 'db', 'sqlite'
  ];

  // svg 为文本（XML），由 Monaco 打开；栅格图走原生 Image 预览
  private imageExtensions: string[] = [
    'png', 'jpg', 'jpeg', 'gif', 'bmp', 'webp', 'ico',
    'heic', 'heif', 'tif', 'tiff', 'avif', 'jfif'
  ];

  private videoExtensions: string[] = [
    'mp4', 'avi', 'mkv', 'mov', 'webm', 'm4v', 'flv', 'wmv',
    '3gp', 'mpeg', 'mpg', 'm2ts', 'mts', 'rmvb', 'rm'
  ];

  isTextFile(fileName: string): boolean {
    return this.isEditableFile(fileName);
  }

  isEditableFile(fileName: string): boolean {
    if (this.isImageFile(fileName) || this.isVideoFile(fileName)) {
      return false;
    }
    const ext = this.getFileType(fileName);
    if (!ext) {
      return true;
    }
    if (this.binaryExtensions.indexOf(ext) !== -1) {
      return false;
    }
    return true;
  }

  private isLikelyText(buffer: Uint8Array): boolean {
    if (buffer.length === 0) {
      return true;
    }
    const sampleSize = Math.min(buffer.length, 8192);
    let suspicious = 0;
    for (let i = 0; i < sampleSize; i++) {
      const b = buffer[i];
      if (b === 0) {
        return false;
      }
      if (b < 9 || (b > 13 && b < 32 && b !== 27)) {
        suspicious++;
      }
    }
    return suspicious / sampleSize < 0.1;
  }

  private bytesToString(buffer: Uint8Array): string {
    if (buffer.length >= 3 && buffer[0] === 0xEF && buffer[1] === 0xBB && buffer[2] === 0xBF) {
      const decoder = new util.TextDecoder('utf-8');
      return decoder.decodeWithStream(buffer.subarray(3));
    }
    if (buffer.length >= 2 && buffer[0] === 0xFF && buffer[1] === 0xFE) {
      let text = '';
      for (let i = 2; i + 1 < buffer.length; i += 2) {
        text += String.fromCharCode(buffer[i] | (buffer[i + 1] << 8));
      }
      return text;
    }
    const utf8Decoder = new util.TextDecoder('utf-8');
    const utf8Text = utf8Decoder.decodeWithStream(buffer);
    let replacementCount = 0;
    for (let i = 0; i < utf8Text.length; i++) {
      if (utf8Text.charCodeAt(i) === 0xFFFD) {
        replacementCount++;
      }
    }
    if (replacementCount > Math.max(1, utf8Text.length * 0.01)) {
      let latin = '';
      for (let i = 0; i < buffer.length; i++) {
        latin += String.fromCharCode(buffer[i]);
      }
      return latin;
    }
    return utf8Text;
  }

  isImageFile(fileName: string): boolean {
    const ext = this.getFileType(fileName);
    if (!ext) return false;
    return this.imageExtensions.indexOf(ext) !== -1;
  }

  isVideoFile(fileName: string): boolean {
    const ext = this.getFileType(fileName);
    if (!ext) {
      return false;
    }
    return this.videoExtensions.indexOf(ext) !== -1;
  }

  isSvgFile(fileName: string): boolean {
    return this.getFileType(fileName) === 'svg';
  }

  isHtmlFile(fileName: string): boolean {
    const ext = this.getFileType(fileName);
    return ext === 'html' || ext === 'htm';
  }

  /**
   * Image / Video 组件需要可读的 file:// URI。
   * file://docs/...（文件选择器 URI）不能直接喂给 Image，需先转真实路径再 getUriFromPath。
   */
  toMediaUri(uriOrPath: string): string {
    const fsPath = this.getFsPath(uriOrPath);
    try {
      return fileUri.getUriFromPath(fsPath);
    } catch (_e) {
      if (fsPath.startsWith('/')) {
        return 'file://' + fsPath;
      }
      if (uriOrPath.startsWith('file://')) {
        return uriOrPath;
      }
      return 'file://' + uriOrPath;
    }
  }

  joinPath(basePath: string, name: string): string {
    if (basePath.endsWith('/')) {
      return basePath + name;
    }
    return basePath + '/' + name;
  }

  getParentPath(path: string): string {
    const idx = path.lastIndexOf('/');
    if (idx <= 0) return path;
    return path.substring(0, idx);
  }

  getFileName(path: string): string {
    const idx = path.lastIndexOf('/');
    return path.substring(idx + 1);
  }

  listDir(dirPath: string): FileNode[] {
    const cacheKey = this.getFsPath(dirPath);
    if (this.dirIndexCache[cacheKey]) {
      return this.cloneFileNodes(this.dirIndexCache[cacheKey]);
    }
    return this.refreshListDir(dirPath);
  }

  refreshListDir(dirPath: string): FileNode[] {
    const nodes = this.listDirFromDisk(dirPath);
    const cacheKey = this.getFsPath(dirPath);
    this.dirIndexCache[cacheKey] = this.cloneFileNodes(nodes);
    return nodes;
  }

  private cloneFileNodes(nodes: FileNode[]): FileNode[] {
    const cloned: FileNode[] = [];
    for (let i = 0; i < nodes.length; i++) {
      const src = nodes[i];
      const node = new FileNode(src.name, src.path, src.isDirectory, src.fileType);
      node.isLoaded = src.isLoaded;
      node.isExpanded = src.isExpanded;
      if (src.children && src.children.length > 0) {
        node.children = this.cloneFileNodes(src.children);
      }
      cloned.push(node);
    }
    return cloned;
  }

  private listDirFromDisk(dirPath: string): FileNode[] {
    const nodes: FileNode[] = [];
    try {
      const fsPath = this.getFsPath(dirPath);
      console.log('listDir start, path:', dirPath, 'fsPath:', fsPath);
      const filenames = fs.listFileSync(fsPath);
      console.log('listDir result count:', filenames.length, 'names:', JSON.stringify(filenames));
      for (let i = 0; i < filenames.length; i++) {
        const name = filenames[i];
        if (name.startsWith('.')) continue;
        const fullPath = this.joinPath(dirPath, name);
        const fullFsPath = this.joinPath(fsPath, name);
        let isDir = false;
        try {
          const stat = fs.statSync(fullFsPath);
          isDir = stat.isDirectory();
        } catch (e) {
          console.log('stat error for:', name, JSON.stringify(e));
          continue;
        }
        const node = new FileNode(
          name,
          fullPath,
          isDir,
          !isDir ? this.getFileType(name) : undefined
        );
        nodes.push(node);
      }

      nodes.sort((a: FileNode, b: FileNode): number => {
        if (a.isDirectory && !b.isDirectory) return -1;
        if (!a.isDirectory && b.isDirectory) return 1;
        return a.name.localeCompare(b.name);
      });
      console.log('listDir final nodes:', nodes.length);
    } catch (e) {
      console.error('listDir error:', JSON.stringify(e));
    }
    return nodes;
  }

  indexProject(rootPath: string, maxDepth: number = 4): void {
    const rootKey = this.getFsPath(rootPath);
    let alreadyIndexed = false;
    for (let i = 0; i < this.indexedRoots.length; i++) {
      if (this.indexedRoots[i] === rootKey) {
        alreadyIndexed = true;
        break;
      }
    }
    if (alreadyIndexed) {
      return;
    }
    this.indexedRoots.push(rootKey);
    this.indexDirectoryRecursive(rootPath, 0, maxDepth);
  }

  /** 异步索引：每扫完一层目录让出主线程，大项目切换时避免卡死 */
  async indexProjectAsync(rootPath: string, maxDepth: number = 4): Promise<void> {
    const rootKey = this.getFsPath(rootPath);
    for (let i = 0; i < this.indexedRoots.length; i++) {
      if (this.indexedRoots[i] === rootKey) {
        return;
      }
    }
    this.indexedRoots.push(rootKey);
    await this.indexDirectoryRecursiveAsync(rootPath, 0, maxDepth);
  }

  private indexDirectoryRecursive(dirPath: string, depth: number, maxDepth: number): void {
    if (depth > maxDepth) {
      return;
    }
    const children = this.listDirFromDisk(dirPath);
    const cacheKey = this.getFsPath(dirPath);
    this.dirIndexCache[cacheKey] = this.cloneFileNodes(children);
    for (let i = 0; i < children.length; i++) {
      if (children[i].isDirectory) {
        this.indexDirectoryRecursive(children[i].path, depth + 1, maxDepth);
      }
    }
  }

  private async indexDirectoryRecursiveAsync(dirPath: string, depth: number, maxDepth: number): Promise<void> {
    if (depth > maxDepth) {
      return;
    }
    const children = this.listDirFromDisk(dirPath);
    const cacheKey = this.getFsPath(dirPath);
    this.dirIndexCache[cacheKey] = this.cloneFileNodes(children);
    await new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, 0);
    });
    for (let i = 0; i < children.length; i++) {
      if (children[i].isDirectory) {
        await this.indexDirectoryRecursiveAsync(children[i].path, depth + 1, maxDepth);
      }
    }
  }

  invalidateDirCache(dirPath: string): void {
    const cacheKey = this.getFsPath(dirPath);
    const nextCache: Record<string, FileNode[]> = {};
    const keys = Object.keys(this.dirIndexCache);
    for (let i = 0; i < keys.length; i++) {
      if (keys[i] !== cacheKey) {
        nextCache[keys[i]] = this.dirIndexCache[keys[i]];
      }
    }
    this.dirIndexCache = nextCache;
  }

  /**
   * 在工程内按「文件/文件夹名」模糊搜索（不搜文件内容）。
   * 跳过常见依赖/构建目录；限制深度与结果数，避免大项目卡死。
   */
  searchByName(rootPath: string, query: string, maxResults: number = 80): ResourceSearchHit[] {
    const out: ResourceSearchHit[] = [];
    const q: string = query.trim().toLowerCase();
    if (!rootPath || rootPath.length === 0 || q.length === 0) {
      return out;
    }
    const rootNorm: string = rootPath.replace(/\\/g, '/');
    this.searchByNameRecursive(rootPath, rootNorm, q, 0, 12, maxResults, out);
    return out;
  }

  private shouldSkipSearchDir(name: string): boolean {
    const n: string = name.toLowerCase();
    return n === 'node_modules' || n === '.git' || n === 'oh_modules' || n === 'build'
      || n === '.hvigor' || n === '.idea' || n === 'dist' || n === 'out'
      || n === '.cxx' || n === '.gradle' || n === 'coverage';
  }

  private toProjectRelative(absPath: string, rootNorm: string): string {
    const absNorm: string = absPath.replace(/\\/g, '/');
    const rootLower: string = rootNorm.toLowerCase();
    const absLower: string = absNorm.toLowerCase();
    if (absLower === rootLower) {
      return '.';
    }
    if (absLower.startsWith(rootLower + '/')) {
      return absNorm.substring(rootNorm.length + 1);
    }
    return this.getFileName(absPath);
  }

  private searchByNameRecursive(
    dirPath: string,
    rootNorm: string,
    queryLower: string,
    depth: number,
    maxDepth: number,
    maxResults: number,
    out: ResourceSearchHit[]
  ): void {
    if (out.length >= maxResults || depth > maxDepth) {
      return;
    }
    let children: FileNode[] = [];
    try {
      children = this.listDir(dirPath);
    } catch (_e) {
      return;
    }
    for (let i = 0; i < children.length; i++) {
      if (out.length >= maxResults) {
        return;
      }
      const child: FileNode = children[i];
      const nameLower: string = child.name.toLowerCase();
      if (child.isDirectory && this.shouldSkipSearchDir(child.name)) {
        continue;
      }
      if (nameLower.indexOf(queryLower) >= 0) {
        out.push({
          name: child.name,
          path: child.path,
          displayPath: this.toProjectRelative(child.path, rootNorm),
          isDirectory: child.isDirectory
        });
      }
      if (child.isDirectory) {
        this.searchByNameRecursive(child.path, rootNorm, queryLower, depth + 1, maxDepth, maxResults, out);
      }
    }
  }

  /**
   * Document URI 下 FileUri.path 对「尚不存在的子路径」常误解析成父目录。
   * 子项真实 fs 路径必须用：父目录 getFsPath + join 名字（与 listDir/createFile 一致）。
   */
  getChildFsPath(parentUriOrPath: string, childName: string): string {
    return this.joinPath(this.getFsPath(parentUriOrPath), childName);
  }

  /** 解析路径对应真实 fs 路径；有父级时优先父+名，避免幽灵命中父目录 */
  resolveEntryFsPath(uriOrPath: string): string {
    const parent: string = this.getParentPath(uriOrPath);
    const name: string = this.getFileName(uriOrPath);
    if (name.length > 0 && parent !== uriOrPath && parent.length > 0) {
      return this.getChildFsPath(parent, name);
    }
    return this.getFsPath(uriOrPath);
  }

  isDirectory(path: string): boolean {
    try {
      const parent: string = this.getParentPath(path);
      const name: string = this.getFileName(path);
      if (name.length > 0 && parent !== path) {
        if (!this.existsInDir(parent, name)) {
          return false;
        }
        const fsPath: string = this.getChildFsPath(parent, name);
        return fs.statSync(fsPath).isDirectory();
      }
      const fsPath: string = this.getFsPath(path);
      return fs.statSync(fsPath).isDirectory();
    } catch (e) {
      return false;
    }
  }

  /**
   * 确保目录存在。与文件树「新建文件夹」同一路径：在已存在的父 URI 上逐级 createDir(parent, name)。
   * 不要对整段尚未存在的路径直接 mkdirSync（Document 沙箱下常失败）。
   */
  ensureDirExists(dirPath: string): boolean {
    try {
      if (this.exists(dirPath) && this.isDirectory(dirPath)) {
        return true;
      }
      const names: string[] = [];
      let cur: string = dirPath;
      while (cur.length > 0 && !this.exists(cur)) {
        const name: string = this.getFileName(cur);
        if (name.length === 0) {
          break;
        }
        names.unshift(name);
        const parent: string = this.getParentPath(cur);
        if (parent === cur || parent.length === 0) {
          break;
        }
        cur = parent;
      }
      if (!this.exists(cur) || !this.isDirectory(cur)) {
        console.error('ensureDirExists: no existing ancestor for', dirPath);
        return false;
      }
      let parentUri: string = cur;
      for (let i = 0; i < names.length; i++) {
        const name: string = names[i];
        const childUri: string = this.joinPath(parentUri, name);
        if (this.exists(childUri)) {
          if (!this.isDirectory(childUri)) {
            console.error('ensureDirExists: path is file, not dir:', childUri);
            return false;
          }
          parentUri = childUri;
          continue;
        }
        if (!this.createDir(parentUri, name)) {
          if (this.exists(childUri) && this.isDirectory(childUri)) {
            parentUri = childUri;
            continue;
          }
          console.error('ensureDirExists: createDir failed:', parentUri, name);
          return false;
        }
        parentUri = childUri;
      }
      return this.exists(dirPath) && this.isDirectory(dirPath);
    } catch (e) {
      console.error('ensureDirExists error:', JSON.stringify(e));
      return false;
    }
  }

  readFile(filePath: string): string {
    try {
      const fsPath = this.resolveEntryFsPath(filePath);
      const fileName = this.getFileName(filePath);
      const stat = fs.statSync(fsPath);
      if (stat.size > 10 * 1024 * 1024) {
        return '// 文件过大，无法在编辑器中打开（超过 10MB）';
      }
      if (stat.size <= 0) {
        return '';
      }
      const file = fs.openSync(fsPath, fs.OpenMode.READ_ONLY);
      const buffer = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buffer);
      fs.closeSync(file);
      const bytes = new Uint8Array(buffer);
      const ext = this.getFileType(fileName);
      if (ext && this.textExtensions.indexOf(ext) !== -1) {
        return this.bytesToString(bytes);
      }
      if (!this.isLikelyText(bytes)) {
        return '// 二进制文件，无法在文本编辑器中查看';
      }
      return this.bytesToString(bytes);
    } catch (e) {
      const err = e as Error;
      console.error('readFile error:', filePath, 'fsPath:', this.getFsPath(filePath),
        'message:', err?.message ?? JSON.stringify(e));
      return '// 读取文件失败';
    }
  }

  /** 网页预览拦截器用：按字节读文件（含二进制图/字体/wasm） */
  readFileBytes(filePath: string, maxBytes: number = 32 * 1024 * 1024): ArrayBuffer | null {
    try {
      const fsPath = this.resolveEntryFsPath(filePath);
      if (!this.exists(fsPath) || this.isDirectory(fsPath)) {
        return null;
      }
      const stat = fs.statSync(fsPath);
      if (stat.size <= 0) {
        return new ArrayBuffer(0);
      }
      if (stat.size > maxBytes) {
        console.error('readFileBytes too large:', fsPath, stat.size);
        return null;
      }
      const file = fs.openSync(fsPath, fs.OpenMode.READ_ONLY);
      const buffer = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buffer);
      fs.closeSync(file);
      return buffer;
    } catch (e) {
      const err = e as Error;
      console.error('readFileBytes error:', filePath, err?.message ?? JSON.stringify(e));
      return null;
    }
  }

  /** 规范化相对路径（处理 . / ..），禁止逃出 rootFs */
  resolveUnderRoot(rootFs: string, relativeUrlPath: string): string | null {
    const root = this.getFsPath(rootFs);
    if (!root || root.length === 0) {
      return null;
    }
    let rel = relativeUrlPath;
    try {
      rel = decodeURIComponent(rel);
    } catch (_e) {
      // keep raw
    }
    while (rel.startsWith('/')) {
      rel = rel.substring(1);
    }
    const parts = rel.split('/');
    const stack: string[] = [];
    for (let i = 0; i < parts.length; i++) {
      const p = parts[i];
      if (p.length === 0 || p === '.') {
        continue;
      }
      if (p === '..') {
        if (stack.length === 0) {
          return null;
        }
        stack.pop();
        continue;
      }
      stack.push(p);
    }
    let out = root;
    for (let i = 0; i < stack.length; i++) {
      out = this.joinPath(out, stack[i]);
    }
    const outNorm = this.getFsPath(out);
    const rootNorm = root.endsWith('/') ? root.substring(0, root.length - 1) : root;
    if (outNorm !== rootNorm && outNorm.indexOf(rootNorm + '/') !== 0) {
      return null;
    }
    return outNorm;
  }

  createFile(dirPath: string, fileName: string): boolean {
    try {
      const fsDirPath = this.getFsPath(dirPath);
      if (this.nameExistsInDir(fsDirPath, fileName)) {
        console.error('createFile: name already exists:', fileName);
        return false;
      }
      const fsFilePath = this.joinPath(fsDirPath, fileName);
      console.info('createFile start, fsFilePath:', fsFilePath);
      console.info('createFile: before openSync');
      const file = fs.openSync(fsFilePath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      console.info('createFile: openSync success, fd:', file.fd);
      fs.closeSync(file);
      console.info('createFile: closeSync success');
      return true;
    } catch (e) {
      console.error('createFile error:', JSON.stringify(e));
      return false;
    }
  }

  createDir(parentPath: string, dirName: string): boolean {
    try {
      const fsParentPath = this.getFsPath(parentPath);
      if (this.nameExistsInDir(fsParentPath, dirName)) {
        console.error('createDir: name already exists:', dirName);
        return false;
      }
      const fsDirPath = this.joinPath(fsParentPath, dirName);
      console.info('createDir start, fsDirPath:', fsDirPath);
      console.info('createDir: before mkdirSync');
      fs.mkdirSync(fsDirPath, false);
      console.info('createDir: mkdirSync success');
      return true;
    } catch (e) {
      console.error('createDir error:', JSON.stringify(e));
      return false;
    }
  }

  rename(oldPath: string, newName: string): boolean {
    try {
      const fsOldPath = this.getFsPath(oldPath);
      const parentPath = this.getParentPath(fsOldPath);
      const fsNewPath = this.joinPath(parentPath, newName);
      if (fsOldPath === fsNewPath) {
        return true;
      }
      if (this.nameExistsInDir(parentPath, newName)) {
        console.error('rename: name already exists:', newName);
        return false;
      }
      try {
        fs.renameSync(fsOldPath, fsNewPath);
        return true;
      } catch (renameError) {
        // Desktop/文档沙箱上 rename 常返回 13900012(EACCES/-13)，创建/删除可用时改走 copy+delete
        console.warn('renameSync failed, fallback copy+delete:',
          fsOldPath, '->', fsNewPath, JSON.stringify(renameError));
        const stat = fs.statSync(fsOldPath);
        let success = false;
        if (stat.isDirectory()) {
          success = this.copyDir(fsOldPath, parentPath, newName);
        } else {
          success = this.copySingleFile(fsOldPath, fsNewPath);
        }
        if (success) {
          success = this.delete(oldPath);
        }
        if (!success) {
          console.error('rename fallback failed:', fsOldPath, '->', fsNewPath);
        }
        return success;
      }
    } catch (e) {
      console.error('rename error:', JSON.stringify(e));
      return false;
    }
  }

  delete(path: string): boolean {
    try {
      const fsPath: string = this.resolveEntryFsPath(path);
      console.info('delete start, path:', path, 'fsPath:', fsPath);
      const stat = fs.statSync(fsPath);
      if (stat.isDirectory()) {
        this.deleteDirRecursive(fsPath);
      } else {
        fs.unlinkSync(fsPath);
      }
      console.info('delete success:', fsPath);
      return true;
    } catch (e) {
      console.error('delete error:', path, JSON.stringify(e));
      return false;
    }
  }

  private deleteDirRecursive(dirPath: string): void {
    const filenames = fs.listFileSync(dirPath);
    for (let i = 0; i < filenames.length; i++) {
      const fullPath = this.joinPath(dirPath, filenames[i]);
      try {
        const stat = fs.statSync(fullPath);
        if (stat.isDirectory()) {
          this.deleteDirRecursive(fullPath);
        } else {
          fs.unlinkSync(fullPath);
        }
      } catch (e) {
        console.error('deleteDirRecursive error:', fullPath, JSON.stringify(e));
      }
    }
    fs.rmdirSync(dirPath);
  }

  writeFile(filePath: string, content: string): boolean {
    try {
      // 保持 document URI 形态：父目录用 createDir（与手动新建一致），文件用 createFile
      const parentUri: string = this.getParentPath(filePath);
      const fileName: string = this.getFileName(filePath);
      if (fileName.length === 0) {
        console.error('writeFile: empty file name:', filePath);
        return false;
      }
      if (!this.ensureDirExists(parentUri)) {
        console.error('writeFile: parent dir missing and create failed:', parentUri);
        return false;
      }
      const already: boolean = this.existsInDir(parentUri, fileName);
      console.info('writeFile:', filePath, 'parent:', parentUri, 'name:', fileName,
        'existsInDir:', already);
      if (!already) {
        if (!this.createFile(parentUri, fileName)) {
          console.error('writeFile: createFile failed:', parentUri, fileName);
          return false;
        }
      }
      // 必须用父 fs + 名，禁止 getFsPath(整段未存在 URI)（会误成父目录）
      const fsPath: string = this.getChildFsPath(parentUri, fileName);
      console.info('writeFile open fsPath:', fsPath);
      const file = fs.openSync(fsPath,
        fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      const text: string = content ?? '';
      if (text.length > 0) {
        fs.writeSync(file.fd, text);
      }
      fs.closeSync(file);
      console.info('writeFile success:', fsPath);
      return true;
    } catch (e) {
      console.error('writeFile error:', JSON.stringify(e));
      return false;
    }
  }

  /** 二进制落盘（另存为图片/视频拷贝或重编码结果） */
  writeFileBytes(filePath: string, data: ArrayBuffer): boolean {
    try {
      const parentUri: string = this.getParentPath(filePath);
      const fileName: string = this.getFileName(filePath);
      if (fileName.length === 0) {
        console.error('writeFileBytes: empty file name:', filePath);
        return false;
      }
      if (!this.ensureDirExists(parentUri)) {
        console.error('writeFileBytes: parent dir missing and create failed:', parentUri);
        return false;
      }
      const already: boolean = this.existsInDir(parentUri, fileName);
      if (!already) {
        if (!this.createFile(parentUri, fileName)) {
          console.error('writeFileBytes: createFile failed:', parentUri, fileName);
          return false;
        }
      }
      const fsPath: string = this.getChildFsPath(parentUri, fileName);
      const file = fs.openSync(fsPath, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      if (data.byteLength > 0) {
        fs.writeSync(file.fd, data);
      }
      fs.closeSync(file);
      console.info('writeFileBytes success:', fsPath, 'bytes:', data.byteLength);
      return true;
    } catch (e) {
      console.error('writeFileBytes error:', JSON.stringify(e));
      return false;
    }
  }

  copyFile(srcPath: string, destDir: string): boolean {
    try {
      const srcFsPath = this.getFsPath(srcPath);
      const destDirFsPath = this.getFsPath(destDir);
      const fileName = this.getFileName(srcPath);
      const destFsPath = this.joinPath(destDirFsPath, fileName);

      const stat = fs.statSync(srcFsPath);
      if (stat.isDirectory()) {
        return this.copyDir(srcFsPath, destDirFsPath, fileName);
      } else {
        return this.copySingleFile(srcFsPath, destFsPath);
      }
    } catch (e) {
      console.error('copyFile error:', JSON.stringify(e));
      return false;
    }
  }

  copyFileWithName(srcPath: string, destDir: string, destName: string): boolean {
    try {
      const srcFsPath = this.getFsPath(srcPath);
      const destDirFsPath = this.getFsPath(destDir);
      const destFsPath = this.joinPath(destDirFsPath, destName);

      const stat = fs.statSync(srcFsPath);
      if (stat.isDirectory()) {
        return this.copyDir(srcFsPath, destDirFsPath, destName);
      } else {
        return this.copySingleFile(srcFsPath, destFsPath);
      }
    } catch (e) {
      console.error('copyFileWithName error:', JSON.stringify(e));
      return false;
    }
  }

  private copySingleFile(srcFsPath: string, destFsPath: string): boolean {
    try {
      const srcFile = fs.openSync(srcFsPath, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(srcFsPath);
      const buffer = new ArrayBuffer(stat.size);
      fs.readSync(srcFile.fd, buffer);
      fs.closeSync(srcFile);

      const destFile = fs.openSync(destFsPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      fs.writeSync(destFile.fd, buffer);
      fs.closeSync(destFile);
      return true;
    } catch (e) {
      console.error('copySingleFile error:', JSON.stringify(e));
      return false;
    }
  }

  private copyDir(srcDirFsPath: string, destParentDirFsPath: string, dirName: string): boolean {
    try {
      const newDirPath = this.joinPath(destParentDirFsPath, dirName);
      fs.mkdirSync(newDirPath, true);

      const filenames = fs.listFileSync(srcDirFsPath);
      for (let i = 0; i < filenames.length; i++) {
        const srcChildPath = this.joinPath(srcDirFsPath, filenames[i]);
        const stat = fs.statSync(srcChildPath);
        if (stat.isDirectory()) {
          this.copyDir(srcChildPath, newDirPath, filenames[i]);
        } else {
          const destChildPath = this.joinPath(newDirPath, filenames[i]);
          this.copySingleFile(srcChildPath, destChildPath);
        }
      }
      return true;
    } catch (e) {
      console.error('copyDir error:', JSON.stringify(e));
      return false;
    }
  }

  moveFile(srcPath: string, destDir: string): boolean {
    try {
      const srcFsPath = this.getFsPath(srcPath);
      const destDirFsPath = this.getFsPath(destDir);
      const fileName = this.getFileName(srcPath);
      const destFsPath = this.joinPath(destDirFsPath, fileName);

      if (srcFsPath === destFsPath) {
        return true;
      }

      try {
        fs.accessSync(destFsPath);
        return false;
      } catch (accessError) {
      }

      try {
        fs.renameSync(srcFsPath, destFsPath);
        return true;
      } catch (renameError) {
        const stat = fs.statSync(srcFsPath);
        let success = false;
        if (stat.isDirectory()) {
          success = this.copyDir(srcFsPath, destDirFsPath, fileName);
        } else {
          success = this.copySingleFile(srcFsPath, destFsPath);
        }
        if (success) {
          this.delete(srcPath);
        }
        return success;
      }
    } catch (e) {
      console.error('moveFile error:', JSON.stringify(e));
      return false;
    }
  }

  moveFileWithName(srcPath: string, destDir: string, destName: string): boolean {
    try {
      const srcFsPath = this.getFsPath(srcPath);
      const destDirFsPath = this.getFsPath(destDir);
      const destFsPath = this.joinPath(destDirFsPath, destName);

      const srcParent = this.getParentPath(srcFsPath);
      if (srcParent === destDirFsPath) {
        // 同目录移动 = 重命名（走 rename 的 sandbox 回退）
        return this.rename(srcPath, destName);
      }

      try {
        fs.renameSync(srcFsPath, destFsPath);
        return true;
      } catch (renameError) {
        console.warn('moveFileWithName renameSync failed, fallback copy+delete:',
          JSON.stringify(renameError));
        const stat = fs.statSync(srcFsPath);
        let success = false;
        if (stat.isDirectory()) {
          success = this.copyDir(srcFsPath, destDirFsPath, destName);
        } else {
          success = this.copySingleFile(srcFsPath, destFsPath);
        }
        if (success) {
          success = this.delete(srcPath);
        }
        return success;
      }
    } catch (e) {
      console.error('moveFileWithName error:', JSON.stringify(e));
      return false;
    }
  }

  exists(path: string): boolean {
    try {
      const parent: string = this.getParentPath(path);
      const name: string = this.getFileName(path);
      // 子路径：只认父目录 listing，绝不信任「不存在子项」的 FileUri.path
      if (name.length > 0 && parent !== path) {
        try {
          const parentFs: string = this.getFsPath(parent);
          const st = fs.statSync(parentFs);
          if (!st.isDirectory()) {
            return false;
          }
        } catch (_pe) {
          return false;
        }
        return this.existsInDir(parent, name);
      }
      const fsPath = this.getFsPath(path);
      fs.accessSync(fsPath);
      return true;
    } catch (e) {
      return false;
    }
  }

  // 去掉末尾「 数字」后缀：新建文件夹 2 -> 新建文件夹；兼容旧格式新建文件夹2
  private stripSpaceNumberSuffix(stem: string): string {
    const spaced = stem.match(/^(.*?)\s+(\d+)$/);
    if (spaced && spaced[1].length > 0) {
      return spaced[1];
    }
    const glued = stem.match(/^(.*?)(\d+)$/);
    if (glued && glued[1].length > 0) {
      return glued[1];
    }
    return stem;
  }

  private listNamesInDir(dirFsPath: string): string[] {
    try {
      return fs.listFileSync(dirFsPath);
    } catch (e) {
      console.error('listNamesInDir error:', JSON.stringify(e));
      return [];
    }
  }

  private nameInList(names: string[], fileName: string): boolean {
    for (let i = 0; i < names.length; i++) {
      if (names[i] === fileName) {
        return true;
      }
    }
    return false;
  }

  private nameExistsInDir(dirFsPath: string, fileName: string): boolean {
    return this.nameInList(this.listNamesInDir(dirFsPath), fileName);
  }

  /** 判断目录下是否已有同名项（按完整文件名精确匹配） */
  existsInDir(dirPath: string, fileName: string): boolean {
    return this.nameExistsInDir(this.getFsPath(dirPath), fileName);
  }

  /**
   * 生成不重复名称：新建文件夹 / 新建文件夹 2 / 新建文件夹 3…
   * 文件：新建文本文件.txt / 新建文本文件 2.txt …
   */
  generateUniqueName(dirPath: string, name: string, isDirectory: boolean): string {
    console.info('generateUniqueName start, dirPath:', dirPath, 'name:', name, 'isDirectory:', isDirectory);
    let extension = '';
    let nameWithoutExt = name;

    if (!isDirectory) {
      const dotIndex = name.lastIndexOf('.');
      if (dotIndex > 0) {
        nameWithoutExt = name.substring(0, dotIndex);
        extension = name.substring(dotIndex);
      }
    }

    const dirFsPath = this.getFsPath(dirPath);
    console.info('generateUniqueName, dirFsPath:', dirFsPath);
    const names = this.listNamesInDir(dirFsPath);

    if (!this.nameInList(names, name)) {
      return name;
    }

    const baseStem = this.stripSpaceNumberSuffix(nameWithoutExt);
    const maxAttempts = 10000;
    for (let counter = 2; counter < maxAttempts; counter++) {
      const newName = `${baseStem} ${counter}${extension}`;
      if (!this.nameInList(names, newName)) {
        console.info('generateUniqueName, found unique name:', newName);
        return newName;
      }
    }

    const fallback = `${baseStem} ${Date.now()}${extension}`;
    console.error('generateUniqueName: reached max attempts, use fallback:', fallback);
    return fallback;
  }
}
