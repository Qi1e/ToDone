// 数据库结构迁移清单：与设备无关，便于在可移植测试中校验版本推进逻辑。
export interface SchemaMigrationStep {
  version: number;
  name: string;
  statements: string[];
}

// 当前 schema 基线：matter_state 单行快照；阶段 1 增加独立卡片表；阶段 2 拆出提交闸门与回执。
export const SCHEMA_VERSION_BASE: number = 0;
export const LATEST_SCHEMA_VERSION: number = 2;
export const SCHEMA_MIGRATIONS: SchemaMigrationStep[] = [
  {
    version: 1,
    name: 'card_instance',
    statements: [
      'CREATE TABLE IF NOT EXISTS card_instance (' +
      'form_id TEXT PRIMARY KEY, ' +
      'form_name TEXT NOT NULL, ' +
      'card_type TEXT NOT NULL, ' +
      'config_json TEXT NOT NULL, ' +
      'revision INTEGER NOT NULL, ' +
      'created_at INTEGER NOT NULL, ' +
      'updated_at INTEGER NOT NULL)'
    ]
  },
  {
    version: 2,
    name: 'matter_commit_engine',
    statements: [
      'CREATE TABLE IF NOT EXISTS matter_meta (' +
      'id INTEGER PRIMARY KEY CHECK (id = 1), ' +
      'revision INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS matter_receipt (' +
      'operation_id TEXT PRIMARY KEY, ' +
      'fingerprint TEXT NOT NULL, ' +
      'result TEXT NOT NULL, ' +
      'created_at INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS matter_payload (' +
      'id INTEGER PRIMARY KEY CHECK (id = 1), ' +
      'payload TEXT NOT NULL)'
    ]
  }
];

export function pendingSchemaMigrations(steps: SchemaMigrationStep[], currentVersion: number): SchemaMigrationStep[] {
  return steps.filter((step: SchemaMigrationStep) => step.version > currentVersion)
    .sort((left: SchemaMigrationStep, right: SchemaMigrationStep) => left.version - right.version);
}
