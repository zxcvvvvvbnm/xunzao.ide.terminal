/**
 * 终端帮助：与 Shell 命令表同源。
 */
import { NativeBuiltinCommand, NativeShell } from '../utils/NativeShell';

export interface TerminalHelpItem {
  id: string;
  /** 简短说明（搜索可匹配） */
  title: string;
  /** 要输入终端的完整命令（复制此项） */
  command: string;
}

export class TerminalHelpCatalog {
  static all(): TerminalHelpItem[] {
    const builtins: NativeBuiltinCommand[] = NativeShell.listBuiltinCommands();
    const list: TerminalHelpItem[] = [];
    for (let i = 0; i < builtins.length; i++) {
      const c = builtins[i];
      list.push({
        id: `native_${c.name}`,
        title: c.title,
        command: c.usage
      });
    }
    return list;
  }

  static search(query: string): TerminalHelpItem[] {
    const all: TerminalHelpItem[] = TerminalHelpCatalog.all();
    const q: string = query.trim().toLowerCase();
    if (q.length === 0) {
      return all;
    }
    const out: TerminalHelpItem[] = [];
    for (let i = 0; i < all.length; i++) {
      const it: TerminalHelpItem = all[i];
      if (it.title.toLowerCase().indexOf(q) >= 0 || it.command.toLowerCase().indexOf(q) >= 0) {
        out.push(it);
      }
    }
    return out;
  }
}
