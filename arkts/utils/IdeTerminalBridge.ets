/**
 * 宿主桥（可选）：打开路径 / 向可见终端注入命令。
 * 不依赖 Agent。宿主可用 AppStorage 监听这些键，或自行替换本类实现。
 */
export const TERM_IDE_PATH_KEY: string = 'term_ide_open_path';
export const TERM_IDE_TICK_KEY: string = 'term_ide_open_tick';
export const TERM_IDE_MODE_KEY: string = 'term_ide_open_mode';

export const TERM_IDE_RUN_CMD_KEY: string = 'term_ide_run_cmd';
export const TERM_IDE_RUN_TICK_KEY: string = 'term_ide_run_tick';

export class IdeTerminalBridge {
  static requestOpen(absOrProjectPath: string, mode: string = 'open'): void {
    const path = absOrProjectPath ?? '';
    if (path.length === 0) {
      return;
    }
    AppStorage.setOrCreate(TERM_IDE_PATH_KEY, path);
    AppStorage.setOrCreate(TERM_IDE_MODE_KEY, mode);
    const tick = (AppStorage.get<number>(TERM_IDE_TICK_KEY) ?? 0) + 1;
    AppStorage.setOrCreate(TERM_IDE_TICK_KEY, tick);
  }

  static requestRunInTerminal(command: string): void {
    const cmd = (command ?? '').trim();
    if (cmd.length === 0) {
      return;
    }
    AppStorage.setOrCreate(TERM_IDE_RUN_CMD_KEY, cmd);
    const tick = (AppStorage.get<number>(TERM_IDE_RUN_TICK_KEY) ?? 0) + 1;
    AppStorage.setOrCreate(TERM_IDE_RUN_TICK_KEY, tick);
  }
}
