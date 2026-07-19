/** 循造终端 NAPI 类型（仅终端，无 VM） */

export const termCoreVersion: () => string;

export const termCoreComplete: (prefix: string) => { kind: number; text: string };

export const termCoreTokenize: (line: string) => { count: number; json: string };

export const termCoreEcho: (args: string[]) => { ok: boolean; text: string; omitNewline: boolean };

export const termCoreSpawn: (path: string, args: string[], envPairs?: string[]) => {
  stdout: string;
  stderr: string;
  exitCode: number;
};

export const termCoreSpawnInterrupt: () => boolean;

export const termCoreSpawnIsRunning: () => boolean;

export const termChmodExec: (path: string) => boolean;

export const termCoreExtract: (archivePath: string, destDir: string) => {
  ok: boolean;
  code: number;
  error: string;
};

export const termRuntimeExec: (kind: string, argv: string[]) => {
  stdout: string;
  stderr: string;
  exitCode: number;
};

export const termElfInspect: (path: string) => {
  ok: boolean;
  json: string;
  error: string;
};
