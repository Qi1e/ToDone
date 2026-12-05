import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const { LATEST_SCHEMA_VERSION, SCHEMA_MIGRATIONS, SCHEMA_VERSION_BASE, pendingSchemaMigrations } =
  bundle.modules['domain/SchemaMigrations'];

test('阶段 2 基线版本为 2，包含卡片表与提交引擎表', () => {
  assert.equal(SCHEMA_VERSION_BASE, 0);
  assert.equal(LATEST_SCHEMA_VERSION, 2);
  assert.equal(SCHEMA_MIGRATIONS.length, 2);
  assert.equal(SCHEMA_MIGRATIONS[0].version, 1);
  assert.equal(SCHEMA_MIGRATIONS[0].name, 'card_instance');
  assert.equal(SCHEMA_MIGRATIONS[1].version, 2);
  assert.equal(SCHEMA_MIGRATIONS[1].name, 'matter_commit_engine');
  assert.ok(SCHEMA_MIGRATIONS[1].statements.some(sql => sql.includes('matter_meta')));
  assert.ok(SCHEMA_MIGRATIONS[1].statements.some(sql => sql.includes('matter_receipt')));
  assert.ok(SCHEMA_MIGRATIONS[1].statements.some(sql => sql.includes('matter_payload')));
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 0).map(step => step.version), [1, 2]);
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 1).map(step => step.version), [2]);
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 2), []);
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
