// 数据库结构迁移清单：与设备无关，便于在可移植测试中校验版本推进逻辑。
export interface SchemaMigrationStep {
  version: number;
  name: string;
  statements: string[];
}

// 当前 schema 基线：matter_state 单行快照，尚无分表迁移。
export const SCHEMA_VERSION_BASE: number = 0;
export const LATEST_SCHEMA_VERSION: number = 0;
export const SCHEMA_MIGRATIONS: SchemaMigrationStep[] = [];

export function pendingSchemaMigrations(steps: SchemaMigrationStep[], currentVersion: number): SchemaMigrationStep[] {
  return steps.filter((step: SchemaMigrationStep) => step.version > currentVersion)
    .sort((left: SchemaMigrationStep, right: SchemaMigrationStep) => left.version - right.version);
}
