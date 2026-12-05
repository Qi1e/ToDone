import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import {
  TimelineAttachment,
  TimelineAttachmentKind,
  TimelineBlock,
  TimelineOverride,
  TimelineRepeat,
  TimelineTag
} from '../contracts/TimelineService';
import { TimelineLoaded, TimelinePersistence, TimelineSnapshot } from '../contracts/TimelinePersistence';
import { SchemaMigrator } from './SchemaMigrator';
import { DefaultTimelineService } from '../domain/DefaultTimelineService';
import { PreferencesStateStorage } from './PreferencesStateStorage';

const DATABASE_NAME = 'todone_matter.db';

function repeatFrom(value: string): TimelineRepeat {
  switch (value) {
    case 'daily': return TimelineRepeat.Daily;
    case 'weekdays': return TimelineRepeat.Weekdays;
    case 'weekly': return TimelineRepeat.Weekly;
    case 'monthly': return TimelineRepeat.Monthly;
    default: return TimelineRepeat.None;
  }
}

function attachmentKindFrom(value: string): TimelineAttachmentKind {
  switch (value) {
    case 'image': return TimelineAttachmentKind.Image;
    case 'audio': return TimelineAttachmentKind.Audio;
    case 'url': return TimelineAttachmentKind.Url;
    default: return TimelineAttachmentKind.File;
  }
}

// 时间线与事项共用 todone_matter.db，但各自有 meta/revision，互不阻塞。
export class RdbTimelinePersistence implements TimelinePersistence {
  private context: common.UIAbilityContext;
  private database?: relationalStore.RdbStore;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async open(): Promise<void> {
    if (this.database !== undefined) return;
    const database = await relationalStore.getRdbStore(this.context, {
      name: DATABASE_NAME,
      securityLevel: relationalStore.SecurityLevel.S1
    });
    await database.executeSql('PRAGMA busy_timeout = 5000');
    await SchemaMigrator.ensureMigrated(database);
    this.database = database;
    if (!await this.hasMeta(database)) await this.migrateLegacy(database);
  }

  async read(): Promise<TimelineLoaded> {
    const database = this.requireDatabase();
    await database.beginTransaction();
    try {
      const revision = await this.readRevision(database);
      const snapshot = await this.readSnapshot(database);
      await database.commit();
      return { revision: revision, snapshot: snapshot };
    } catch (error) {
      await this.rollBack(database);
      throw new Error(String(error));
    }
  }

  async compareAndSwap(expectedRevision: number, next: TimelineSnapshot): Promise<boolean> {
    const database = this.requireDatabase();
    await database.beginTransaction();
    try {
      const revision = await this.readRevision(database);
      if (revision !== expectedRevision) {
        await database.rollBack();
        return false;
      }
      await this.clearAll(database);
      await this.insertSnapshot(database, next);
      await database.executeSql('UPDATE timeline_meta SET revision = ? WHERE id = 1',
        [expectedRevision + 1]);
      await database.commit();
      return true;
    } catch (error) {
      await this.rollBack(database);
      throw new Error(String(error));
    }
  }

  private requireDatabase(): relationalStore.RdbStore {
    if (this.database === undefined) throw new Error('TL-CLOSED');
    return this.database;
  }

  private async rollBack(database: relationalStore.RdbStore): Promise<void> {
    try {
      await database.rollBack();
    } catch (error) {
      console.warn('ToDone 时间线事务回滚失败');
    }
  }

  private async hasMeta(database: relationalStore.RdbStore): Promise<boolean> {
    const rows = await database.querySql('SELECT revision FROM timeline_meta WHERE id = 1');
    try {
      return rows.goToFirstRow();
    } finally {
      rows.close();
    }
  }

  private async migrateLegacy(database: relationalStore.RdbStore): Promise<void> {
    // 旧时间线仍是 preferences 单值 JSON；只读取一次，失败时不覆盖旧数据。
    const legacyStorage = new PreferencesStateStorage(this.context, 'todone_timeline', 'timeline_blocks_v1');
    const raw = legacyStorage.read();
    if (raw.trim().length > 0) {
      try {
        JSON.parse(raw);
      } catch (error) {
        throw new Error('旧时间线存档损坏，已停止迁移（TL-MIGRATE）');
      }
    }
    const snapshot = new DefaultTimelineService(legacyStorage).snapshot();
    await database.beginTransaction();
    try {
      await database.insert('timeline_meta', { id: 1, revision: 0 });
      await this.insertSnapshot(database, snapshot);
      await database.commit();
    } catch (error) {
      await this.rollBack(database);
      throw new Error(String(error));
    }
  }

  private async readRevision(database: relationalStore.RdbStore): Promise<number> {
    const rows = await database.querySql('SELECT revision FROM timeline_meta WHERE id = 1');
    try {
      if (!rows.goToFirstRow()) throw new Error('TL-EMPTY');
      return rows.getLong(0);
    } finally {
      rows.close();
    }
  }

  private async readSnapshot(database: relationalStore.RdbStore): Promise<TimelineSnapshot> {
    const tags = await this.readTags(database);
    const blocks = await this.readBlocks(database);
    const overrides = await this.readOverrides(database);
    const excluded = await this.readExcludedDays(database);
    const attachments = await this.readAttachments(database);

    const blockMap = new Map<string, TimelineBlock>();
    for (const block of blocks) blockMap.set(block.id, block);
    const overrideMap = new Map<string, TimelineOverride>();
    for (const row of overrides) {
      overrideMap.set(row.edit.originalStart.toString() + '@' + row.blockId, row.edit);
      const block = blockMap.get(row.blockId);
      if (block !== undefined) {
        if (block.overrides === undefined) block.overrides = [];
        block.overrides.push(row.edit);
      }
    }
    for (const item of excluded) {
      const block = blockMap.get(item.blockId);
      if (block !== undefined) {
        if (block.excludedDays === undefined) block.excludedDays = [];
        block.excludedDays.push(item.day);
      }
    }
    for (const item of attachments) {
      if (item.ownerStart < 0) {
        const block = blockMap.get(item.blockId);
        if (block !== undefined) {
          if (block.attachments === undefined) block.attachments = [];
          block.attachments.push(item.attachment);
        }
      } else {
        const edit = overrideMap.get(item.ownerStart.toString() + '@' + item.blockId);
        if (edit !== undefined) {
          if (edit.attachments === undefined) edit.attachments = [];
          edit.attachments.push(item.attachment);
        }
      }
    }
    return { version: 6, blocks: blocks, tags: tags };
  }

  private async readTags(database: relationalStore.RdbStore): Promise<TimelineTag[]> {
    const rows = await database.querySql('SELECT id, name, color FROM timeline_tag ORDER BY order_index ASC');
    const tags: TimelineTag[] = [];
    try {
      while (rows.goToNextRow()) {
        tags.push({ id: rows.getString(0), name: rows.getString(1), color: rows.getString(2) });
      }
    } finally {
      rows.close();
    }
    return tags;
  }

  private async readBlocks(database: relationalStore.RdbStore): Promise<TimelineBlock[]> {
    const rows = await database.querySql(
      'SELECT id, title, start_at, end_at, note, tag_id, repeat_mode, repeat_from_day, repeat_until_day, ' +
      'occurrence_original_start, reminder_minutes FROM timeline_block ORDER BY order_index ASC');
    const blocks: TimelineBlock[] = [];
    try {
      while (rows.goToNextRow()) {
        const block: TimelineBlock = {
          id: rows.getString(0),
          title: rows.getString(1),
          startAt: rows.getLong(2),
          endAt: rows.getLong(3),
          note: rows.getString(4)
        };
        if (!rows.isColumnNull(5)) block.tagId = rows.getString(5);
        if (!rows.isColumnNull(6)) block.repeat = repeatFrom(rows.getString(6));
        if (!rows.isColumnNull(7)) block.repeatFromDay = rows.getLong(7);
        if (!rows.isColumnNull(8)) block.repeatUntilDay = rows.getLong(8);
        if (!rows.isColumnNull(9)) block.occurrenceOriginalStart = rows.getLong(9);
        if (!rows.isColumnNull(10)) block.reminderMinutes = rows.getLong(10);
        blocks.push(block);
      }
    } finally {
      rows.close();
    }
    return blocks;
  }

  private async readOverrides(database: relationalStore.RdbStore): Promise<OverrideRow[]> {
    const rows = await database.querySql(
      'SELECT block_id, original_start, start_at, end_at, title, note, tag_id, reminder_minutes ' +
      'FROM timeline_override ORDER BY block_id ASC, original_start ASC');
    const overrides: OverrideRow[] = [];
    try {
      while (rows.goToNextRow()) {
        const edit: TimelineOverride = {
          originalStart: rows.getLong(1),
          startAt: rows.getLong(2),
          endAt: rows.getLong(3),
          title: rows.getString(4),
          note: rows.getString(5)
        };
        if (!rows.isColumnNull(6)) edit.tagId = rows.getString(6);
        if (!rows.isColumnNull(7)) edit.reminderMinutes = rows.getLong(7);
        overrides.push({ blockId: rows.getString(0), edit: edit });
      }
    } finally {
      rows.close();
    }
    return overrides;
  }

  private async readExcludedDays(database: relationalStore.RdbStore): Promise<ExcludedDay[]> {
    const rows = await database.querySql('SELECT block_id, day FROM timeline_excluded_day ORDER BY block_id ASC, day ASC');
    const days: ExcludedDay[] = [];
    try {
      while (rows.goToNextRow()) days.push({ blockId: rows.getString(0), day: rows.getLong(1) });
    } finally {
      rows.close();
    }
    return days;
  }

  private async readAttachments(database: relationalStore.RdbStore): Promise<AttachmentOwner[]> {
    const rows = await database.querySql(
      'SELECT block_id, owner_start, id, name, kind, source FROM timeline_attachment ' +
      'ORDER BY block_id ASC, owner_start ASC, order_index ASC');
    const items: AttachmentOwner[] = [];
    try {
      while (rows.goToNextRow()) {
        items.push({
          blockId: rows.getString(0),
          ownerStart: rows.getLong(1),
          attachment: {
            id: rows.getString(2),
            name: rows.getString(3),
            kind: attachmentKindFrom(rows.getString(4)),
            source: rows.getString(5)
          }
        });
      }
    } finally {
      rows.close();
    }
    return items;
  }

  private async clearAll(database: relationalStore.RdbStore): Promise<void> {
    await database.executeSql('DELETE FROM timeline_attachment');
    await database.executeSql('DELETE FROM timeline_excluded_day');
    await database.executeSql('DELETE FROM timeline_override');
    await database.executeSql('DELETE FROM timeline_block');
    await database.executeSql('DELETE FROM timeline_tag');
  }

  private async insertSnapshot(database: relationalStore.RdbStore, snapshot: TimelineSnapshot): Promise<void> {
    for (let index = 0; index < snapshot.tags.length; index++) {
      const tag = snapshot.tags[index];
      const values: relationalStore.ValuesBucket = {
        id: tag.id, name: tag.name, color: tag.color, order_index: index
      };
      await database.insert('timeline_tag', values);
    }
    for (let index = 0; index < snapshot.blocks.length; index++) {
      const block = snapshot.blocks[index];
      const values: relationalStore.ValuesBucket = {
        id: block.id,
        title: block.title,
        start_at: block.startAt,
        end_at: block.endAt,
        note: block.note,
        order_index: index
      };
      if (block.tagId !== undefined) values.tag_id = block.tagId;
      if (block.repeat !== undefined && block.repeat !== TimelineRepeat.None) values.repeat_mode = block.repeat;
      if (block.repeatFromDay !== undefined) values.repeat_from_day = block.repeatFromDay;
      if (block.repeatUntilDay !== undefined) values.repeat_until_day = block.repeatUntilDay;
      if (block.occurrenceOriginalStart !== undefined) values.occurrence_original_start = block.occurrenceOriginalStart;
      if (block.reminderMinutes !== undefined) values.reminder_minutes = block.reminderMinutes;
      await database.insert('timeline_block', values);
      await this.insertBlockAttachments(database, block, -1);
      for (const edit of block.overrides ?? []) {
        const editValues: relationalStore.ValuesBucket = {
          block_id: block.id,
          original_start: edit.originalStart,
          start_at: edit.startAt,
          end_at: edit.endAt,
          title: edit.title,
          note: edit.note
        };
        if (edit.tagId !== undefined) editValues.tag_id = edit.tagId;
        if (edit.reminderMinutes !== undefined) editValues.reminder_minutes = edit.reminderMinutes;
        await database.insert('timeline_override', editValues);
        await this.insertAttachments(database, block.id, edit.originalStart, edit.attachments);
      }
      for (const day of block.excludedDays ?? []) {
        await database.insert('timeline_excluded_day', { block_id: block.id, day: day });
      }
    }
  }

  private async insertBlockAttachments(database: relationalStore.RdbStore, block: TimelineBlock,
    ownerStart: number): Promise<void> {
    await this.insertAttachments(database, block.id, ownerStart, block.attachments);
  }

  private async insertAttachments(database: relationalStore.RdbStore, blockId: string, ownerStart: number,
    attachments?: TimelineAttachment[]): Promise<void> {
    if (attachments === undefined) return;
    for (let index = 0; index < attachments.length; index++) {
      const item = attachments[index];
      await database.insert('timeline_attachment', {
        id: item.id,
        block_id: blockId,
        owner_start: ownerStart,
        name: item.name,
        kind: item.kind,
        source: item.source,
        order_index: index
      });
    }
  }
}

interface ExcludedDay {
  blockId: string;
  day: number;
}

interface AttachmentOwner {
  blockId: string;
  ownerStart: number;
  attachment: TimelineAttachment;
}

interface OverrideRow {
  blockId: string;
  edit: TimelineOverride;
}
