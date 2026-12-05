import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { preferences, relationalStore } from '@kit.ArkData';
import { MatterPersistence, MatterReceipt, MatterSnapshot } from '../contracts/MatterPersistence';
import { decodeMatterPayload, decodeMatterSnapshot, encodeMatterPayload, MatterDataError,
  readLegacyMatterState } from '../domain/MatterSnapshot';
import { SchemaMigrator } from './SchemaMigrator';
import { createSeedState } from '../model/Defaults';
import { AppState } from '../model/Types';

const DATABASE_NAME: string = 'todone_matter.db';
const BUSY_TIMEOUT_MS: number = 5000;
const MAX_PAYLOAD_BYTES: number = 1500000;

export class RdbMatterPersistence implements MatterPersistence {
  private context: common.UIAbilityContext | common.FormExtensionContext;
  private opening?: Promise<relationalStore.RdbStore>;

  constructor(context: common.UIAbilityContext | common.FormExtensionContext) {
    this.context = context;
  }

  private database(): Promise<relationalStore.RdbStore> {
    if (!this.opening) {
      this.opening = this.open().catch((error: Error) => {
        this.opening = undefined;
        throw error;
      });
    }
    return this.opening;
  }

  private async open(): Promise<relationalStore.RdbStore> {
    const database = await relationalStore.getRdbStore(this.context, {
      name: DATABASE_NAME, securityLevel: relationalStore.SecurityLevel.S1
    });
    await database.executeSql('PRAGMA busy_timeout = ' + BUSY_TIMEOUT_MS);
    await SchemaMigrator.ensureMigrated(database);
    // 旧表只为升级时读取保留；新安装也建空表，迁移后不再写入。
    await database.executeSql('CREATE TABLE IF NOT EXISTS matter_state ' +
      '(id INTEGER PRIMARY KEY CHECK (id = 1), revision INTEGER NOT NULL, payload TEXT NOT NULL)');
    await this.migrateLegacyState(database);
    return database;
  }

  // 旧 matter_state 只读保留一个版本；首次升级把 revision、回执与 state 拆进新表。
  private async migrateLegacyState(database: relationalStore.RdbStore): Promise<void> {
    if (await this.hasMeta(database)) return;
    const legacy = await this.selectLegacy(database);
    await database.beginTransaction();
    try {
      await database.executeSql('INSERT OR IGNORE INTO matter_meta (id, revision) VALUES (1, ?)',
        [legacy.revision]);
      await database.executeSql('INSERT OR IGNORE INTO matter_payload (id, payload) VALUES (1, ?)',
        [this.encode(legacy.state)]);
      for (let index = 0; index < legacy.receipts.length; index++) {
        const receipt = legacy.receipts[index];
        await database.executeSql('INSERT OR IGNORE INTO matter_receipt ' +
          '(operation_id, fingerprint, result, created_at) VALUES (?, ?, ?, ?)',
          [receipt.id, receipt.fingerprint, receipt.result, Date.now()]);
      }
      await database.commit();
    } catch (error) {
      await this.rollBack(database);
      if (error instanceof MatterDataError) throw error;
      throw new MatterDataError('MAT-MIGRATE', '事项提交记录迁移失败，请从备份恢复');
    }
    if (!(await this.hasMeta(database))) {
      throw new MatterDataError('MAT-MIGRATE', '事项提交记录迁移未完成，请重试');
    }
  }

  private async hasMeta(database: relationalStore.RdbStore): Promise<boolean> {
    const rows = await database.querySql('SELECT revision FROM matter_meta WHERE id = 1');
    try {
      return rows.goToFirstRow();
    } finally {
      rows.close();
    }
  }

  private async selectLegacy(database: relationalStore.RdbStore): Promise<MatterSnapshot> {
    const rows = await database.querySql('SELECT revision, payload FROM matter_state WHERE id = 1');
    try {
      if (rows.goToFirstRow()) {
        return decodeMatterSnapshot(rows.getString(1), rows.getLong(0));
      }
    } finally {
      rows.close();
    }
    // 旧存档只读导入。损坏时保留原文件，允许修复后再次读取。
    preferences.removePreferencesFromCacheSync(this.context, { name: 'todone_store' });
    const legacy = preferences.getPreferencesSync(this.context, { name: 'todone_store' });
    const state = legacy.hasSync('app_state_v1') ?
      readLegacyMatterState(legacy.getSync('app_state_v1', '') as string) : createSeedState();
    return { version: 1, revision: 0, state: state, receipts: [] };
  }

  private async selectRevision(database: relationalStore.RdbStore): Promise<number> {
    const rows = await database.querySql('SELECT revision FROM matter_meta WHERE id = 1');
    try {
      if (!rows.goToFirstRow()) {
        throw new MatterDataError('MAT-DATA', '事项提交版本尚未建立，请重试');
      }
      return rows.getLong(0);
    } finally {
      rows.close();
    }
  }

  private async selectState(database: relationalStore.RdbStore): Promise<AppState> {
    const rows = await database.querySql('SELECT payload FROM matter_payload WHERE id = 1');
    try {
      if (!rows.goToFirstRow()) {
        throw new MatterDataError('MAT-DATA', '事项状态尚未建立，请重试');
      }
      return decodeMatterPayload(rows.getString(0));
    } finally {
      rows.close();
    }
  }

  private async selectReceipt(database: relationalStore.RdbStore,
    operationId: string): Promise<MatterReceipt | undefined> {
    const rows = await database.querySql('SELECT operation_id, fingerprint, result FROM matter_receipt ' +
      'WHERE operation_id = ?', [operationId]);
    try {
      if (!rows.goToFirstRow()) return undefined;
      return { id: rows.getString(0), fingerprint: rows.getString(1), result: rows.getString(2) };
    } finally {
      rows.close();
    }
  }

  private async selectReceipts(database: relationalStore.RdbStore): Promise<MatterReceipt[]> {
    const rows = await database.querySql('SELECT operation_id, fingerprint, result FROM matter_receipt ' +
      'ORDER BY created_at ASC, rowid ASC');
    const receipts: MatterReceipt[] = [];
    try {
      while (rows.goToNextRow()) {
        receipts.push({ id: rows.getString(0), fingerprint: rows.getString(1), result: rows.getString(2) });
      }
    } finally {
      rows.close();
    }
    return receipts;
  }

  private encode(state: AppState): string {
    const payload = encodeMatterPayload(state);
    // RDB 单行过大可能写入成功但无法读回；在 2 MB 限制前留出读取余量。
    if (new util.TextEncoder().encodeInto(payload).byteLength > MAX_PAYLOAD_BYTES) {
      throw new MatterDataError('MAT-SIZE', '数据量超过当前版本保存上限，本次未保存，请保留草稿');
    }
    return payload;
  }

  async read(): Promise<MatterSnapshot> {
    const database = await this.database();
    await database.beginTransaction();
    try {
      const revision = await this.selectRevision(database);
      const state = await this.selectState(database);
      const receipts = await this.selectReceipts(database);
      await database.commit();
      return { version: 1, revision: revision, state: state, receipts: receipts };
    } catch (error) {
      await this.rollBack(database);
      throw error as Error;
    }
  }

  async compareAndSwap(expectedRevision: number, next: MatterSnapshot): Promise<boolean> {
    if (next.revision !== expectedRevision + 1) {
      throw new MatterDataError('MAT-VERSION', '保存版本不连续');
    }
    const database = await this.database();
    const payload = this.encode(next.state);
    // 仓库每次提交只在回执末尾追加一条，这里只写新增回执，避免每次重放整段历史。
    const receipt: MatterReceipt | undefined = next.receipts.length > 0 ?
      next.receipts[next.receipts.length - 1] : undefined;
    await database.beginTransaction();
    try {
      const current = await this.selectRevision(database);
      if (current !== expectedRevision) {
        await database.rollBack();
        return false;
      }
      if (receipt) {
        const saved = await this.selectReceipt(database, receipt.id);
        if (saved && saved.fingerprint !== receipt.fingerprint) {
          throw new MatterDataError('MAT-OPERATION', '同一保存请求的内容已改变，请重新确认');
        }
        if (!saved) {
          await database.executeSql('INSERT INTO matter_receipt ' +
            '(operation_id, fingerprint, result, created_at) VALUES (?, ?, ?, ?)',
            [receipt.id, receipt.fingerprint, receipt.result, Date.now()]);
        }
      }
      await database.executeSql('INSERT OR REPLACE INTO matter_payload (id, payload) VALUES (1, ?)',
        [payload]);
      const changed = await database.update({ revision: next.revision },
        new relationalStore.RdbPredicates('matter_meta').equalTo('id', 1).equalTo('revision', expectedRevision));
      if (changed !== 1) {
        await database.rollBack();
        return false;
      }
      await database.commit();
      return true;
    } catch (error) {
      await this.rollBack(database);
      throw error as Error;
    }
  }

  private async rollBack(database: relationalStore.RdbStore): Promise<void> {
    try {
      await database.rollBack();
    } catch (rollbackError) {
      console.error('ToDone 事项事务回滚失败');
    }
  }
}
