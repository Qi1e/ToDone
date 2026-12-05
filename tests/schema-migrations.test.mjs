import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const { LATEST_SCHEMA_VERSION, SCHEMA_MIGRATIONS, SCHEMA_VERSION_BASE, pendingSchemaMigrations } =
  bundle.modules['domain/SchemaMigrations'];

test('阶段 1 基线版本为 1，包含 card_instance 迁移', () => {
  assert.equal(SCHEMA_VERSION_BASE, 0);
  assert.equal(LATEST_SCHEMA_VERSION, 1);
  assert.equal(SCHEMA_MIGRATIONS.length, 1);
  assert.equal(SCHEMA_MIGRATIONS[0].version, 1);
  assert.equal(SCHEMA_MIGRATIONS[0].name, 'card_instance');
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 0).map(step => step.version), [1]);
  assert.deepEqual(pendingSchemaMigrations(SCHEMA_MIGRATIONS, 1), []);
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
