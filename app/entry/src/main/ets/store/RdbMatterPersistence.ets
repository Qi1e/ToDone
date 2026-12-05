import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { preferences, relationalStore } from '@kit.ArkData';
import { MatterPersistence, MatterReceipt, MatterSnapshot } from '../contracts/MatterPersistence';
import { decodeMatterPayload, decodeMatterSnapshot, encodeMatterPayload, MatterDataError,
  readLegacyMatterState, RECEIPT_RETENTION } from '../domain/MatterSnapshot';
import { diffMatterRelations, MatterModuleRecord, MatterRecord, MatterRelationChanges, MatterRelations,
  mergeMatterState, remainderToState, splitMatterRelations, splitMatterRemainder } from '../domain/MatterRelations';
import { SchemaMigrator } from './SchemaMigrator';
import { createSeedState } from '../model/Defaults';
import { AppState, ChecklistItem, Cluster, CounterEntry, EventRecordEntry } from '../model/Types';

const DATABASE_NAME: string = 'todone_matter.db';
const BUSY_TIMEOUT_MS: number = 5000;
const MAX_PAYLOAD_BYTES: number = 1500000;
const STAGE3_MARKER: string = 'stage3';
const STAGE4_MARKER: string = 'stage4';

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
    await this.migrateStage3State(database);
    await this.migrateStage4State(database);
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

  // 阶段 3：把 payload 中的事项/簇/模块/清单搬进关系表，旧 payload 备份后只读。
  private async migrateStage3State(database: relationalStore.RdbStore): Promise<void> {
    if (await this.hasStage3Marker(database)) return;
    const state = await this.selectPayloadState(database);
    const relations = splitMatterRelations(state);
    await database.beginTransaction();
    try {
      const rows = await database.querySql('SELECT payload FROM matter_payload WHERE id = 1');
      let raw = '';
      try {
        if (rows.goToFirstRow()) raw = rows.getString(0);
      } finally {
        rows.close();
      }
      if (raw.length > 0) {
        await database.executeSql('INSERT OR IGNORE INTO matter_payload_backup (id, payload) VALUES (1, ?)',
          [raw]);
      }
      // 迁移写入用 INSERT OR REPLACE，不用 OR IGNORE：约束失败必须回滚，不能静默丢行。
      await this.insertRelations(database, relations);
      const intermediate = remainderToState(splitMatterRemainder(state));
      intermediate.eventRecords = state.eventRecords;
      intermediate.counterEntries = state.counterEntries;
      await database.executeSql('INSERT OR REPLACE INTO matter_payload (id, payload) VALUES (1, ?)',
        [encodeMatterPayload(intermediate)]);
      await database.executeSql('INSERT OR IGNORE INTO matter_migration (id) VALUES (?)', [STAGE3_MARKER]);
      await database.commit();
    } catch (error) {
      await this.rollBack(database);
      if (error instanceof MatterDataError) throw error;
      throw new MatterDataError('MAT-MIGRATE', '事项分表迁移失败，请从备份恢复');
    }
  }

  // 阶段 4：把 payload 中的记录/计数搬进流水表，旧 payload 备份后只读。
  private async migrateStage4State(database: relationalStore.RdbStore): Promise<void> {
    if (await this.hasStage4Marker(database)) return;
    const state = await this.selectPayloadState(database);
    await database.beginTransaction();
    try {
      const rows = await database.querySql('SELECT payload FROM matter_payload WHERE id = 1');
      let raw = '';
      try {
        if (rows.goToFirstRow()) raw = rows.getString(0);
      } finally {
        rows.close();
      }
      if (raw.length > 0) {
        await database.executeSql('INSERT OR IGNORE INTO matter_flow_backup (id, payload) VALUES (1, ?)',
          [raw]);
      }
      // 同上：迁移阶段只允许成功或整体回滚，不做可能受连接隔离影响的行数复查。
      await this.insertFlows(database, state);
      await database.executeSql('INSERT OR REPLACE INTO matter_payload (id, payload) VALUES (1, ?)',
        [encodeMatterPayload(remainderToState(splitMatterRemainder(state)))]);
      await database.executeSql('INSERT OR IGNORE INTO matter_migration (id) VALUES (?)', [STAGE4_MARKER]);
      await database.commit();
    } catch (error) {
      await this.rollBack(database);
      if (error instanceof MatterDataError) throw error;
      throw new MatterDataError('MAT-MIGRATE', '事项流水迁移失败，请从备份恢复');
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

  private async hasStage3Marker(database: relationalStore.RdbStore): Promise<boolean> {
    const rows = await database.querySql('SELECT id FROM matter_migration WHERE id = ?', [STAGE3_MARKER]);
    try {
      return rows.goToFirstRow();
    } finally {
      rows.close();
    }
  }

  private async hasStage4Marker(database: relationalStore.RdbStore): Promise<boolean> {
    const rows = await database.querySql('SELECT id FROM matter_migration WHERE id = ?', [STAGE4_MARKER]);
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

  private async selectPayloadState(database: relationalStore.RdbStore): Promise<AppState> {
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

  private async selectMatterState(database: relationalStore.RdbStore): Promise<AppState> {
    const payload = await this.selectPayloadState(database);
    const relations = await this.selectRelations(database);
    return mergeMatterState(splitMatterRemainder(payload), relations);
  }

  private async selectRelations(database: relationalStore.RdbStore): Promise<MatterRelations> {
    return {
      clusters: await this.selectClusters(database),
      matters: await this.selectMatters(database),
      modules: await this.selectModules(database),
      checklistItems: await this.selectChecklistItems(database),
      eventRecords: await this.selectEventRecords(database),
      counterEntries: await this.selectCounterEntries(database)
    };
  }

  private async selectClusters(database: relationalStore.RdbStore): Promise<Cluster[]> {
    const rows = await database.querySql('SELECT id, color, created_at, updated_at FROM cluster ' +
      'ORDER BY created_at ASC, id ASC');
    const clusters: Cluster[] = [];
    try {
      while (rows.goToNextRow()) {
        clusters.push({
          id: rows.getString(0), color: rows.getString(1), createdAt: rows.getLong(2), updatedAt: rows.getLong(3)
        });
      }
    } finally {
      rows.close();
    }
    return clusters;
  }

  private async selectMatters(database: relationalStore.RdbStore): Promise<MatterRecord[]> {
    const rows = await database.querySql('SELECT id, title, description, archived, order_index, cluster_id, ' +
      'created_at, updated_at, last_editor_token FROM matter ORDER BY order_index ASC, created_at ASC');
    const matters: MatterRecord[] = [];
    try {
      while (rows.goToNextRow()) {
        matters.push({
          id: rows.getString(0),
          title: rows.getString(1),
          description: rows.isColumnNull(2) ? undefined : rows.getString(2),
          archived: rows.getLong(3) === 1,
          orderIndex: rows.getLong(4),
          clusterId: rows.isColumnNull(5) ? undefined : rows.getString(5),
          createdAt: rows.getLong(6),
          updatedAt: rows.getLong(7),
          lastEditorToken: rows.isColumnNull(8) ? undefined : rows.getString(8)
        });
      }
    } finally {
      rows.close();
    }
    return matters;
  }

  private async selectModules(database: relationalStore.RdbStore): Promise<MatterModuleRecord[]> {
    const rows = await database.querySql('SELECT id, matter_id, module_type, config_json, name, enabled, ' +
      'order_index, created_at, updated_at FROM module_instance ORDER BY matter_id ASC, enabled DESC, ' +
      'order_index ASC');
    const modules: MatterModuleRecord[] = [];
    try {
      while (rows.goToNextRow()) {
        modules.push({
          id: rows.getString(0),
          matterId: rows.getString(1),
          moduleType: rows.getString(2),
          configJson: rows.getString(3),
          name: rows.isColumnNull(4) ? undefined : rows.getString(4),
          enabled: rows.getLong(5) === 1,
          orderIndex: rows.getLong(6),
          createdAt: rows.getLong(7),
          updatedAt: rows.getLong(8)
        });
      }
    } finally {
      rows.close();
    }
    return modules;
  }

  private async selectChecklistItems(database: relationalStore.RdbStore): Promise<ChecklistItem[]> {
    const rows = await database.querySql('SELECT id, matter_id, title, completed, entry_type, ' +
      'target_matter_id, order_index, created_at, updated_at FROM checklist_item ' +
      'ORDER BY matter_id ASC, order_index ASC');
    const items: ChecklistItem[] = [];
    try {
      while (rows.goToNextRow()) {
        items.push({
          id: rows.getString(0),
          matterId: rows.getString(1),
          title: rows.getString(2),
          completed: rows.getLong(3) === 1,
          entryType: rows.isColumnNull(4) ? undefined : rows.getString(4) as 'text' | 'matter_ref',
          targetMatterId: rows.isColumnNull(5) ? undefined : rows.getString(5),
          orderIndex: rows.getLong(6),
          createdAt: rows.getLong(7),
          updatedAt: rows.getLong(8)
        });
      }
    } finally {
      rows.close();
    }
    return items;
  }

  private async selectEventRecords(database: relationalStore.RdbStore): Promise<EventRecordEntry[]> {
    const rows = await database.querySql('SELECT id, matter_id, timestamp, note FROM event_record ' +
      'ORDER BY timestamp ASC, id ASC');
    const records: EventRecordEntry[] = [];
    try {
      while (rows.goToNextRow()) {
        records.push({
          id: rows.getString(0),
          matterId: rows.getString(1),
          timestamp: rows.getLong(2),
          note: rows.isColumnNull(3) ? undefined : rows.getString(3)
        });
      }
    } finally {
      rows.close();
    }
    return records;
  }

  private async selectCounterEntries(database: relationalStore.RdbStore): Promise<CounterEntry[]> {
    const rows = await database.querySql('SELECT id, matter_id, value, timestamp FROM counter_entry ' +
      'ORDER BY timestamp ASC, id ASC');
    const entries: CounterEntry[] = [];
    try {
      while (rows.goToNextRow()) {
        entries.push({
          id: rows.getString(0),
          matterId: rows.getString(1),
          value: rows.getLong(2),
          timestamp: rows.getLong(3)
        });
      }
    } finally {
      rows.close();
    }
    return entries;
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
      const state = await this.selectMatterState(database);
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
    const payload = this.encode(remainderToState(splitMatterRemainder(next.state)));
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
      const currentState = await this.selectMatterState(database);
      const changes = diffMatterRelations(splitMatterRelations(currentState), splitMatterRelations(next.state));
      await this.applyRelations(database, changes);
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
      await this.pruneReceipts(database);
      return true;
    } catch (error) {
      await this.rollBack(database);
      throw error as Error;
    }
  }

  // 阶段 6：回执只需覆盖近期重试，保留最后 500 条；清理失败不影响已提交事项。
  private async pruneReceipts(database: relationalStore.RdbStore): Promise<void> {
    try {
      await database.executeSql('DELETE FROM matter_receipt WHERE operation_id NOT IN (' +
        'SELECT operation_id FROM matter_receipt ORDER BY created_at DESC, rowid DESC LIMIT ?)',
        [RECEIPT_RETENTION]);
    } catch (error) {
      console.warn('ToDone 回执清理失败');
    }
  }

  private async applyRelations(database: relationalStore.RdbStore,
    changes: MatterRelationChanges): Promise<void> {
    for (let index = 0; index < changes.modules.deleteIds.length; index++) {
      await database.executeSql('DELETE FROM module_instance WHERE id = ?', [changes.modules.deleteIds[index]]);
    }
    for (let index = 0; index < changes.checklistItems.deleteIds.length; index++) {
      await database.executeSql('DELETE FROM checklist_item WHERE id = ?',
        [changes.checklistItems.deleteIds[index]]);
    }
    for (let index = 0; index < changes.matters.deleteIds.length; index++) {
      await database.executeSql('DELETE FROM matter WHERE id = ?', [changes.matters.deleteIds[index]]);
    }
    for (let index = 0; index < changes.clusters.deleteIds.length; index++) {
      await database.executeSql('DELETE FROM cluster WHERE id = ?', [changes.clusters.deleteIds[index]]);
    }
    for (let index = 0; index < changes.eventRecords.deleteIds.length; index++) {
      await database.executeSql('DELETE FROM event_record WHERE id = ?', [changes.eventRecords.deleteIds[index]]);
    }
    for (let index = 0; index < changes.counterEntries.deleteIds.length; index++) {
      await database.executeSql('DELETE FROM counter_entry WHERE id = ?', [changes.counterEntries.deleteIds[index]]);
    }
    for (let index = 0; index < changes.clusters.insert.length; index++) {
      await this.insertCluster(database, changes.clusters.insert[index]);
    }
    for (let index = 0; index < changes.clusters.update.length; index++) {
      await this.updateCluster(database, changes.clusters.update[index]);
    }
    for (let index = 0; index < changes.matters.insert.length; index++) {
      await this.insertMatter(database, changes.matters.insert[index]);
    }
    for (let index = 0; index < changes.matters.update.length; index++) {
      await this.updateMatter(database, changes.matters.update[index]);
    }
    for (let index = 0; index < changes.modules.insert.length; index++) {
      await this.insertModule(database, changes.modules.insert[index]);
    }
    for (let index = 0; index < changes.modules.update.length; index++) {
      await this.updateModule(database, changes.modules.update[index]);
    }
    for (let index = 0; index < changes.checklistItems.insert.length; index++) {
      await this.insertChecklistItem(database, changes.checklistItems.insert[index]);
    }
    for (let index = 0; index < changes.checklistItems.update.length; index++) {
      await this.updateChecklistItem(database, changes.checklistItems.update[index]);
    }
    for (let index = 0; index < changes.eventRecords.insert.length; index++) {
      await this.insertEventRecord(database, changes.eventRecords.insert[index]);
    }
    for (let index = 0; index < changes.eventRecords.update.length; index++) {
      await this.updateEventRecord(database, changes.eventRecords.update[index]);
    }
    for (let index = 0; index < changes.counterEntries.insert.length; index++) {
      await this.insertCounterEntry(database, changes.counterEntries.insert[index]);
    }
    for (let index = 0; index < changes.counterEntries.update.length; index++) {
      await this.updateCounterEntry(database, changes.counterEntries.update[index]);
    }
  }

  private async insertRelations(database: relationalStore.RdbStore, relations: MatterRelations): Promise<void> {
    for (let index = 0; index < relations.clusters.length; index++) {
      await this.insertCluster(database, relations.clusters[index]);
    }
    for (let index = 0; index < relations.matters.length; index++) {
      await this.insertMatter(database, relations.matters[index]);
    }
    for (let index = 0; index < relations.modules.length; index++) {
      await this.insertModule(database, relations.modules[index]);
    }
    for (let index = 0; index < relations.checklistItems.length; index++) {
      await this.insertChecklistItem(database, relations.checklistItems[index]);
    }
  }

  private async insertFlows(database: relationalStore.RdbStore, state: AppState): Promise<void> {
    for (let index = 0; index < state.eventRecords.length; index++) {
      await this.insertEventRecord(database, state.eventRecords[index]);
    }
    for (let index = 0; index < state.counterEntries.length; index++) {
      await this.insertCounterEntry(database, state.counterEntries[index]);
    }
  }

  private async insertEventRecord(database: relationalStore.RdbStore, record: EventRecordEntry): Promise<void> {
    await database.executeSql('INSERT OR REPLACE INTO event_record (id, matter_id, timestamp, note) ' +
      'VALUES (?, ?, ?, ?)', [record.id, record.matterId ?? '', record.timestamp ?? 0, record.note ?? null]);
  }

  private async updateEventRecord(database: relationalStore.RdbStore, record: EventRecordEntry): Promise<void> {
    await database.executeSql('UPDATE event_record SET matter_id = ?, timestamp = ?, note = ? WHERE id = ?',
      [record.matterId, record.timestamp, record.note ?? null, record.id]);
  }

  private async insertCounterEntry(database: relationalStore.RdbStore, entry: CounterEntry): Promise<void> {
    await database.executeSql('INSERT OR REPLACE INTO counter_entry (id, matter_id, value, timestamp) ' +
      'VALUES (?, ?, ?, ?)', [entry.id, entry.matterId ?? '', entry.value ?? 0, entry.timestamp ?? 0]);
  }

  private async updateCounterEntry(database: relationalStore.RdbStore, entry: CounterEntry): Promise<void> {
    await database.executeSql('UPDATE counter_entry SET matter_id = ?, value = ?, timestamp = ? WHERE id = ?',
      [entry.matterId, entry.value, entry.timestamp, entry.id]);
  }

  private async insertCluster(database: relationalStore.RdbStore, cluster: Cluster): Promise<void> {
    await database.executeSql('INSERT OR REPLACE INTO cluster (id, color, created_at, updated_at) ' +
      'VALUES (?, ?, ?, ?)', [cluster.id, cluster.color ?? '#8A8A8A',
        cluster.createdAt ?? 0, cluster.updatedAt ?? 0]);
  }

  private async updateCluster(database: relationalStore.RdbStore, cluster: Cluster): Promise<void> {
    await database.executeSql('UPDATE cluster SET color = ?, created_at = ?, updated_at = ? WHERE id = ?',
      [cluster.color, cluster.createdAt, cluster.updatedAt, cluster.id]);
  }

  private async insertMatter(database: relationalStore.RdbStore, matter: MatterRecord): Promise<void> {
    await database.executeSql('INSERT OR REPLACE INTO matter (id, title, description, archived, order_index, ' +
      'cluster_id, created_at, updated_at, last_editor_token) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [matter.id, matter.title ?? '', matter.description ?? null, matter.archived ? 1 : 0,
        matter.orderIndex ?? 0, matter.clusterId ?? null, matter.createdAt ?? 0, matter.updatedAt ?? 0,
        matter.lastEditorToken ?? null]);
  }

  private async updateMatter(database: relationalStore.RdbStore, matter: MatterRecord): Promise<void> {
    await database.executeSql('UPDATE matter SET title = ?, description = ?, archived = ?, order_index = ?, ' +
      'cluster_id = ?, created_at = ?, updated_at = ?, last_editor_token = ? WHERE id = ?',
      [matter.title, matter.description ?? null, matter.archived ? 1 : 0, matter.orderIndex,
        matter.clusterId ?? null, matter.createdAt, matter.updatedAt, matter.lastEditorToken ?? null, matter.id]);
  }

  private async insertModule(database: relationalStore.RdbStore, module: MatterModuleRecord): Promise<void> {
    await database.executeSql('INSERT OR REPLACE INTO module_instance (id, matter_id, module_type, config_json, ' +
      'name, enabled, order_index, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [module.id, module.matterId ?? '', module.moduleType ?? '', module.configJson ?? '{}', module.name ?? null,
        module.enabled ? 1 : 0, module.orderIndex ?? 0, module.createdAt ?? 0, module.updatedAt ?? 0]);
  }

  private async updateModule(database: relationalStore.RdbStore, module: MatterModuleRecord): Promise<void> {
    await database.executeSql('UPDATE module_instance SET matter_id = ?, module_type = ?, config_json = ?, ' +
      'name = ?, enabled = ?, order_index = ?, created_at = ?, updated_at = ? WHERE id = ?',
      [module.matterId, module.moduleType, module.configJson, module.name ?? null, module.enabled ? 1 : 0,
        module.orderIndex, module.createdAt, module.updatedAt, module.id]);
  }

  private async insertChecklistItem(database: relationalStore.RdbStore, item: ChecklistItem): Promise<void> {
    await database.executeSql('INSERT OR REPLACE INTO checklist_item (id, matter_id, title, completed, ' +
      'entry_type, target_matter_id, order_index, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [item.id, item.matterId ?? '', item.title ?? '', item.completed ? 1 : 0, item.entryType ?? null,
        item.targetMatterId ?? null, item.orderIndex ?? 0, item.createdAt ?? 0, item.updatedAt ?? 0]);
  }

  private async updateChecklistItem(database: relationalStore.RdbStore, item: ChecklistItem): Promise<void> {
    await database.executeSql('UPDATE checklist_item SET matter_id = ?, title = ?, completed = ?, ' +
      'entry_type = ?, target_matter_id = ?, order_index = ?, created_at = ?, updated_at = ? WHERE id = ?',
      [item.matterId, item.title, item.completed ? 1 : 0, item.entryType ?? null, item.targetMatterId ?? null,
        item.orderIndex, item.createdAt, item.updatedAt, item.id]);
  }

  private async rollBack(database: relationalStore.RdbStore): Promise<void> {
    try {
      await database.rollBack();
    } catch (rollbackError) {
      console.error('ToDone 事项事务回滚失败');
    }
  }
}
