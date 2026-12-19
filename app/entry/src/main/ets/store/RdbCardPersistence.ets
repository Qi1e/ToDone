import { common } from '@kit.AbilityKit';
import { preferences, relationalStore } from '@kit.ArkData';
import { CardConfig, CardInstance, parseCardConfig, serializeCardConfig } from '../domain/CardConfig';
import { CardRepository } from '../contracts/CardRepository';
import { MatterDataError } from '../domain/MatterSnapshot';
import { SchemaMigrator } from './SchemaMigrator';

const DATABASE_NAME = 'todone_matter.db';
const TABLE = 'card_instance';
const MIGRATION_PREFS = 'todone_card_state';
const MIGRATION_KEY = 'todone_card_migrated_v1';

// 卡片与事项同库，但独立表；增删卡片不再触碰 matter_state。
export class RdbCardPersistence implements CardRepository {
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
      name: DATABASE_NAME,
      securityLevel: relationalStore.SecurityLevel.S1
    });
    await SchemaMigrator.ensureMigrated(database);
    return database;
  }

  async list(): Promise<CardInstance[]> {
    const database = await this.database();
    const rows = await database.querySql(
      'SELECT form_id, form_name, card_type, config_json, revision, created_at, updated_at FROM ' +
      TABLE + ' ORDER BY created_at ASC');
    const cards: CardInstance[] = [];
    try {
      while (rows.goToNextRow()) {
        cards.push(RdbCardPersistence.readCard(rows));
      }
    } finally {
      rows.close();
    }
    return cards;
  }

  async get(formId: string): Promise<CardInstance | null> {
    const database = await this.database();
    const rows = await database.querySql(
      'SELECT form_id, form_name, card_type, config_json, revision, created_at, updated_at FROM ' +
      TABLE + ' WHERE form_id = ?', [formId]);
    try {
      return rows.goToFirstRow() ? RdbCardPersistence.readCard(rows) : null;
    } finally {
      rows.close();
    }
  }

  async register(formId: string, formName: string, cardType: string, config: CardConfig): Promise<void> {
    const database = await this.database();
    const now = Date.now();
    await database.executeSql(
      'INSERT OR IGNORE INTO ' + TABLE +
      ' (form_id, form_name, card_type, config_json, revision, created_at, updated_at) VALUES (?, ?, ?, ?, 1, ?, ?)',
      [formId, formName, cardType, serializeCardConfig(config), now, now]);
  }

  async updateConfig(formId: string, config: CardConfig, expectedRevision: number): Promise<void> {
    const database = await this.database();
    let changed: number;
    try {
      changed = await database.update({
        config_json: serializeCardConfig(config),
        revision: expectedRevision + 1,
        updated_at: Date.now()
      }, new relationalStore.RdbPredicates(TABLE).equalTo('form_id', formId).equalTo('revision', expectedRevision));
    } catch (error) {
      throw new MatterDataError('MAT-CARD-SAVE', '卡片设置尚未确认，请重试');
    }
    if (changed !== 1) throw new MatterDataError('MAT-CARD', '这张卡片已更改或移除，请重新选择');
  }

  async remove(formId: string): Promise<void> {
    const database = await this.database();
    await database.executeSql('DELETE FROM ' + TABLE + ' WHERE form_id = ?', [formId]);
  }

  async isLegacyMigrated(): Promise<boolean> {
    const store = await preferences.getPreferences(this.context, MIGRATION_PREFS);
    return String(await store.get(MIGRATION_KEY, '0')) === '1';
  }

  async markLegacyMigrated(): Promise<void> {
    const store = await preferences.getPreferences(this.context, MIGRATION_PREFS);
    await store.put(MIGRATION_KEY, '1');
    await store.flush();
  }

  private static readCard(rows: relationalStore.ResultSet): CardInstance {
    return {
      formId: rows.getString(0),
      formName: rows.getString(1),
      cardType: rows.getString(2),
      config: parseCardConfig(rows.getString(3)),
      revision: rows.getLong(4),
      createdAt: rows.getLong(5),
      updatedAt: rows.getLong(6)
    };
  }
}
