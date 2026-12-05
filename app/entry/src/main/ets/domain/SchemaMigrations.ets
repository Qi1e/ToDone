// 数据库结构迁移清单：与设备无关，便于在可移植测试中校验版本推进逻辑。
export interface SchemaMigrationStep {
  version: number;
  name: string;
  statements: string[];
}

// 当前 schema 基线：matter_state 单行快照；阶段 1 卡片表；阶段 2 提交引擎；阶段 3 事项主实体；阶段 4 流水；阶段 5 时间线。
export const SCHEMA_VERSION_BASE: number = 0;
export const LATEST_SCHEMA_VERSION: number = 5;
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
  },
  {
    version: 3,
    name: 'matter_entities',
    statements: [
      'CREATE TABLE IF NOT EXISTS cluster (' +
      'id TEXT PRIMARY KEY, ' +
      'color TEXT NOT NULL, ' +
      'created_at INTEGER NOT NULL, ' +
      'updated_at INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS matter (' +
      'id TEXT PRIMARY KEY, ' +
      'title TEXT NOT NULL, ' +
      'description TEXT, ' +
      'archived INTEGER NOT NULL, ' +
      'order_index INTEGER NOT NULL, ' +
      'cluster_id TEXT, ' +
      'created_at INTEGER NOT NULL, ' +
      'updated_at INTEGER NOT NULL, ' +
      'last_editor_token TEXT)',
      'CREATE TABLE IF NOT EXISTS module_instance (' +
      'id TEXT PRIMARY KEY, ' +
      'matter_id TEXT NOT NULL, ' +
      'module_type TEXT NOT NULL, ' +
      'config_json TEXT NOT NULL, ' +
      'name TEXT, ' +
      'enabled INTEGER NOT NULL, ' +
      'order_index INTEGER NOT NULL, ' +
      'created_at INTEGER NOT NULL, ' +
      'updated_at INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS checklist_item (' +
      'id TEXT PRIMARY KEY, ' +
      'matter_id TEXT NOT NULL, ' +
      'title TEXT NOT NULL, ' +
      'completed INTEGER NOT NULL, ' +
      'entry_type TEXT, ' +
      'target_matter_id TEXT, ' +
      'order_index INTEGER NOT NULL, ' +
      'created_at INTEGER NOT NULL, ' +
      'updated_at INTEGER NOT NULL)',
      'CREATE INDEX IF NOT EXISTS idx_module_instance_matter ON module_instance(matter_id)',
      'CREATE INDEX IF NOT EXISTS idx_checklist_item_matter ON checklist_item(matter_id)',
      'CREATE TABLE IF NOT EXISTS matter_migration (id TEXT PRIMARY KEY)',
      'CREATE TABLE IF NOT EXISTS matter_payload_backup (' +
      'id INTEGER PRIMARY KEY CHECK (id = 1), ' +
      'payload TEXT NOT NULL)'
    ]
  },
  {
    version: 4,
    name: 'matter_flows',
    statements: [
      'CREATE TABLE IF NOT EXISTS event_record (' +
      'id TEXT PRIMARY KEY, ' +
      'matter_id TEXT NOT NULL, ' +
      'timestamp INTEGER NOT NULL, ' +
      'note TEXT)',
      'CREATE TABLE IF NOT EXISTS counter_entry (' +
      'id TEXT PRIMARY KEY, ' +
      'matter_id TEXT NOT NULL, ' +
      'value INTEGER NOT NULL, ' +
      'timestamp INTEGER NOT NULL)',
      'CREATE INDEX IF NOT EXISTS idx_event_record_matter_time ON event_record(matter_id, timestamp)',
      'CREATE INDEX IF NOT EXISTS idx_counter_entry_matter_time ON counter_entry(matter_id, timestamp)',
      'CREATE TABLE IF NOT EXISTS matter_flow_backup (' +
      'id INTEGER PRIMARY KEY CHECK (id = 1), ' +
      'payload TEXT NOT NULL)'
    ]
  },
  {
    version: 5,
    name: 'timeline_rdb',
    statements: [
      'CREATE TABLE IF NOT EXISTS timeline_meta (' +
      'id INTEGER PRIMARY KEY CHECK (id = 1), ' +
      'revision INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS timeline_tag (' +
      'id TEXT PRIMARY KEY, ' +
      'name TEXT NOT NULL, ' +
      'color TEXT NOT NULL, ' +
      'order_index INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS timeline_block (' +
      'id TEXT PRIMARY KEY, ' +
      'title TEXT NOT NULL, ' +
      'start_at INTEGER NOT NULL, ' +
      'end_at INTEGER NOT NULL, ' +
      'note TEXT NOT NULL, ' +
      'tag_id TEXT, ' +
      'repeat_mode TEXT, ' +
      'repeat_from_day INTEGER, ' +
      'repeat_until_day INTEGER, ' +
      'occurrence_original_start INTEGER, ' +
      'reminder_minutes INTEGER, ' +
      'order_index INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS timeline_override (' +
      'block_id TEXT NOT NULL, ' +
      'original_start INTEGER NOT NULL, ' +
      'start_at INTEGER NOT NULL, ' +
      'end_at INTEGER NOT NULL, ' +
      'title TEXT NOT NULL, ' +
      'note TEXT NOT NULL, ' +
      'tag_id TEXT, ' +
      'reminder_minutes INTEGER, ' +
      'PRIMARY KEY (block_id, original_start))',
      'CREATE TABLE IF NOT EXISTS timeline_excluded_day (' +
      'block_id TEXT NOT NULL, ' +
      'day INTEGER NOT NULL, ' +
      'PRIMARY KEY (block_id, day))',
      'CREATE TABLE IF NOT EXISTS timeline_attachment (' +
      'id TEXT NOT NULL, ' +
      'block_id TEXT NOT NULL, ' +
      'owner_start INTEGER NOT NULL, ' +
      'name TEXT NOT NULL, ' +
      'kind TEXT NOT NULL, ' +
      'source TEXT NOT NULL, ' +
      'order_index INTEGER NOT NULL, ' +
      'PRIMARY KEY (block_id, owner_start, id))',
      'CREATE INDEX IF NOT EXISTS idx_timeline_block_start ON timeline_block(start_at)',
      'CREATE INDEX IF NOT EXISTS idx_timeline_override_block ON timeline_override(block_id)',
      'CREATE INDEX IF NOT EXISTS idx_timeline_attachment_block ON timeline_attachment(block_id)',
      'CREATE INDEX IF NOT EXISTS idx_timeline_excluded_block ON timeline_excluded_day(block_id)'
    ]
  }
];

export function pendingSchemaMigrations(steps: SchemaMigrationStep[], currentVersion: number): SchemaMigrationStep[] {
  return steps.filter((step: SchemaMigrationStep) => step.version > currentVersion)
    .sort((left: SchemaMigrationStep, right: SchemaMigrationStep) => left.version - right.version);
}
