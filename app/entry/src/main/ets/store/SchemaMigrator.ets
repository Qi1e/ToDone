import { relationalStore } from '@kit.ArkData';
import { LATEST_SCHEMA_VERSION, pendingSchemaMigrations, SCHEMA_MIGRATIONS, SCHEMA_VERSION_BASE } from '../domain/SchemaMigrations';
import { MatterDataError } from '../domain/MatterSnapshot';

// 按版本号递增执行迁移，每个迁移包在一个事务里，失败整体回滚。
export class SchemaMigrator {
  static async ensureMigrated(database: relationalStore.RdbStore): Promise<void> {
    await database.executeSql('CREATE TABLE IF NOT EXISTS schema_meta ' +
      '(id INTEGER PRIMARY KEY CHECK (id = 1), schema_version INTEGER NOT NULL)');
    const current = await SchemaMigrator.readVersion(database);
    for (const step of pendingSchemaMigrations(SCHEMA_MIGRATIONS, current)) {
      await database.beginTransaction();
      try {
        for (const statement of step.statements) {
          await database.executeSql(statement);
        }
        await database.executeSql('INSERT OR REPLACE INTO schema_meta (id, schema_version) VALUES (1, ?)', [step.version]);
        await database.commit();
      } catch (error) {
        await database.rollBack();
        throw new MatterDataError('MAT-MIGRATE', '数据库升级失败（' + step.name + '），请从备份恢复');
      }
    }
    const version = await SchemaMigrator.readVersion(database);
    if (version !== LATEST_SCHEMA_VERSION) {
      throw new MatterDataError('MAT-MIGRATE', '数据库版本不连续，请从备份恢复');
    }
  }

  private static async readVersion(database: relationalStore.RdbStore): Promise<number> {
    const rows = await database.querySql('SELECT schema_version FROM schema_meta WHERE id = 1');
    try {
      return rows.goToFirstRow() ? rows.getLong(0) : SCHEMA_VERSION_BASE;
    } finally {
      rows.close();
    }
  }
}
