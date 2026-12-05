import { MatterSnapshot } from '../contracts/MatterPersistence';

// 用户可自行回退的完整备份：事项快照 + 时间线原始 JSON + 附件清单。
export interface DataBackup {
  format: string;
  formatVersion: number;
  schemaVersion: number;
  exportedAt: number;
  matter: MatterSnapshot;
  timeline: string;
  attachments: string[];
}

export const BACKUP_FORMAT: string = 'todone-backup';
export const BACKUP_FORMAT_VERSION: number = 1;

export function buildBackup(schemaVersion: number, matter: MatterSnapshot, timeline: string,
  attachments: string[]): DataBackup {
  return { format: BACKUP_FORMAT, formatVersion: BACKUP_FORMAT_VERSION, schemaVersion: schemaVersion,
    exportedAt: Date.now(), matter: matter, timeline: timeline, attachments: attachments };
}

export function serializeBackup(backup: DataBackup): string {
  return JSON.stringify(backup);
}

export function parseBackup(raw: string): DataBackup {
  let parsed: DataBackup;
  try {
    parsed = JSON.parse(raw) as DataBackup;
  } catch (error) {
    throw new Error('备份文件无法读取');
  }
  validateBackup(parsed);
  return parsed;
}

export function validateBackup(backup: DataBackup): void {
  if (!backup || typeof backup !== 'object') throw new Error('备份文件无法读取');
  if (backup.format !== BACKUP_FORMAT) throw new Error('备份格式不正确');
  if (backup.formatVersion !== BACKUP_FORMAT_VERSION) throw new Error('备份版本不受支持');
  if (!Number.isInteger(backup.schemaVersion)) throw new Error('备份缺少数据库版本');
  const matter = backup.matter;
  if (!matter || matter.version !== 1 || !Array.isArray(matter.receipts) || !matter.state) {
    throw new Error('事项备份损坏');
  }
  if (typeof backup.timeline !== 'string') throw new Error('日程备份损坏');
  if (!Array.isArray(backup.attachments)) throw new Error('附件清单损坏');
}
