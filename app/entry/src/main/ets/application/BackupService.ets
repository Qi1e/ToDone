import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { pad2 } from '../common/DateFormat';
import { buildBackup, serializeBackup } from '../domain/DataBackup';
import { LATEST_SCHEMA_VERSION } from '../domain/SchemaMigrations';
import { MatterStore } from '../store/MatterStore';
import { RdbTimelinePersistence } from '../store/RdbTimelinePersistence';

const BACKUP_FOLDER: string = '/backups';
const OWN_FILE = /^attach_[a-z0-9-]+(?:\.[a-z0-9]+)?$/i;

// 阶段 0 的备份入口：把事项快照、时间线与附件清单打包成可回退的 JSON 文件。
export class BackupService {
  static async exportAll(context: common.UIAbilityContext): Promise<string> {
    const matter = await MatterStore.getInstance().exportSnapshot();
    const timelinePersistence = new RdbTimelinePersistence(context);
    await timelinePersistence.open();
    const loaded = await timelinePersistence.read();
    const timeline = JSON.stringify(loaded.snapshot);
    const attachments = BackupService.listAttachments(context);
    const bundle = buildBackup(LATEST_SCHEMA_VERSION, matter, timeline, attachments);
    return BackupService.write(context, serializeBackup(bundle));
  }

  private static listAttachments(context: common.UIAbilityContext): string[] {
    const dir = context.filesDir + '/timeline_attachments';
    try {
      if (!fs.accessSync(dir)) return [];
      return fs.listFileSync(dir).filter((name: string) => OWN_FILE.test(name));
    } catch (error) {
      return [];
    }
  }

  private static fileName(): string {
    const now = new Date();
    return 'todone-backup-' + now.getFullYear() + pad2(now.getMonth() + 1) + pad2(now.getDate()) +
      '-' + pad2(now.getHours()) + pad2(now.getMinutes()) + pad2(now.getSeconds()) + '.json';
  }

  private static async write(context: common.UIAbilityContext, content: string): Promise<string> {
    const dir = context.filesDir + BACKUP_FOLDER;
    if (!fs.accessSync(dir)) fs.mkdirSync(dir);
    const path = dir + '/' + BackupService.fileName();
    const file = await fs.open(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
    try {
      await fs.write(file.fd, content);
    } finally {
      await fs.close(file);
    }
    return path;
  }
}
