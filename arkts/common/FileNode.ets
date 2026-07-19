@Observed
export class FileNode {
  name: string;
  path: string;
  isDirectory: boolean;
  isExpanded: boolean = false;
  isLoaded: boolean = false;
  children: FileNode[] = [];
  fileType?: string;
  size?: number;
  modifiedTime?: number;
  content?: string;

  constructor(name: string, path: string, isDirectory: boolean, fileType?: string) {
    this.name = name;
    this.path = path;
    this.isDirectory = isDirectory;
    this.fileType = fileType;
  }
}

export interface MenuItem {
  label: string;
  action: string;
  shortcut?: string;
  danger?: boolean;
  /** 分隔线（忽略 label/action） */
  separator?: boolean;
  /** 右侧弹出子菜单类型 */
  submenu?: 'recent';
  disabled?: boolean;
}

export interface MenuGroup {
  name: string;
  items: MenuItem[];
}

export interface LastOpenedInfo {
  path: string;
  type: 'file' | 'dir';
}

/** 顶部「打开最近的」条目 */
export interface RecentOpenEntry {
  path: string;
  type: 'file' | 'dir';
  name: string;
}

/** 资源搜索（按文件/文件夹名）命中项 */
export interface ResourceSearchHit {
  name: string;
  path: string;
  displayPath: string;
  isDirectory: boolean;
}

export interface SessionState {
  projectRootPath: string;
  /**
   * Picker 返回并做了 persist 的 URI（通常为工程根）。
   * 冷启动须对它 activatePermission；可能与 projectRootPath 相同。
   */
  grantedRootUri: string;
  openTabPaths: string[];
  activeTabPath: string;
  expandedFolderPaths: string[];
  leftPanelWidth: number;
  rightPanelWidth: number;
  /** 底部终端面板是否展开 */
  showTerminal?: boolean;
  /** 底部终端面板高度 */
  bottomPanelHeight?: number;
  /** 用户选择「查看图像」的 SVG 路径；仅「查看源码」时移除，跨会话持久 */
  svgImagePreviewPaths: string[];
  /** 用户选择「渲染网页」的 HTML 路径；仅「查看代码」时移除，跨会话持久 */
  htmlPreviewPaths: string[];
}
