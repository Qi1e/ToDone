import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const { LATEST_SCHEMA_VERSION, SCHEMA_MIGRATIONS, SCHEMA_VERSION_BASE, pendingSchemaMigrations } =
  bundle.modules['domain/SchemaMigrations'];

test('阶段 5 基线版本为 5，包含卡片、提交引擎、事项主实体、流水与时间线表', () => {
  assert.equal(SCHEMA_VERSION_BASE, 0);
  assert.equal(LATEST_SCHEMA_VERSION, 5);
  assert.equal(SCHEMA_MIGRATIONS.length, 5);
  assert.equal(SCHEMA_MIGRATIONS[0].version, 1);
  assert.equal(SCHEMA_MIGRATIONS[0].name, 'card_instance');
  assert.equal(SCHEMA_MIGRATIONS[1].version, 2);
  assert.equal(SCHEMA_MIGRATIONS[1].name, 'matter_commit_engine');
  assert.ok(SCHEMA_MIGRATIONS[1].statements.some(sql => sql.includes('matter_meta')));
  assert.ok(SCHEMA_MIGRATIONS[1].statements.some(sql => sql.includes('matter_receipt')));
  assert.ok(SCHEMA_MIGRATIONS[1].statements.some(sql => sql.includes('matter_payload')));
  assert.equal(SCHEMA_MIGRATIONS[2].version, 3);
  assert.equal(SCHEMA_MIGRATIONS[2].name, 'matter_entities');
  for (const table of ['cluster', 'matter', 'module_instance', 'checklist_item']) {
    assert.ok(SCHEMA_MIGRATIONS[2].statements.some(sql => sql.includes('CREATE TABLE IF NOT EXISTS ' + table)));
  }
  assert.equal(SCHEMA_MIGRATIONS[3].version, 4);
  assert.equal(SCHEMA_MIGRATIONS[3].name, 'matter_flows');
  for (const table of ['event_record', 'counter_entry']) {
    assert.ok(SCHEMA_MIGRATIONS[3].statements.some(sql => sql.includes('CREATE TABLE IF NOT EXISTS ' + table)));
  }
  assert.ok(SCHEMA_MIGRATIONS[3].statements.some(sql => sql.includes('idx_event_record_matter_time')));
  assert.ok(SCHEMA_MIGRATIONS[3].statements.some(sql => sql.includes('idx_counter_entry_matter_time')));
  assert.equal(SCHEMA_MIGRATIONS[4].version, 5);
  assert.equal(SCHEMA_MIGRATIONS[4].name, 'timeline_rdb');
  for (const table of ['timeline_meta', 'timeline_tag', 'timeline_block', 'timeline_override',
    'timeline_excluded_day', 'timeline_attachment']) {
    assert.ok(SCHEMA_MIGRATIONS[4].statements.some(sql => sql.includes('CREATE TABLE IF NOT EXISTS ' + table)));
  }
  assert.ok(SCHEMA_MIGRATIONS[4].statements.some(sql => sql.includes('timeline_block(start_at)')));
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 0).map(step => step.version), [1, 2, 3, 4, 5]);
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 1).map(step => step.version), [2, 3, 4, 5]);
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 2).map(step => step.version), [3, 4, 5]);
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 3).map(step => step.version), [4, 5]);
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 4).map(step => step.version), [5]);
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 5), []);
});

test('pendingSchemaMigrations 只返回高于当前版本的步骤并升序排列', () => {
  const steps = [
    { version: 3, name: 'c', statements: [] },
    { version: 1, name: 'a', statements: [] },
    { version: 2, name: 'b', statements: [] }
  ];
  assert.deepEqual(pendingSchemaMigrations(steps, 1).map(step => step.version), [2, 3]);
  assert.deepEqual(pendingSchemaMigrations(steps, 3), []);
  assert.deepEqual(pendingSchemaMigrations([], 0), []);
});
