import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const { decodeMatterPayload, encodeMatterPayload, emptyMatterState } =
  bundle.modules['domain/MatterSnapshot'];

test('阶段 2 payload 只编码 state，不再包含回执', () => {
  const state = emptyMatterState();
  const raw = encodeMatterPayload(state);
  const parsed = JSON.parse(raw);
  assert.equal(parsed.version, 1);
  assert.deepEqual(parsed.state, state);
  assert.equal('receipts' in parsed, false);
  assert.deepEqual(decodeMatterPayload(raw), state);
});

test('payload 解码保留事项并补默认字段', () => {
  const state = {
    matters: [{ id: 'm1', title: '事项', enabledModules: [], orderIndex: 0 }],
    clusters: [],
    eventRecords: [],
    counterEntries: [],
    checklistItems: []
  };
  const decoded = decodeMatterPayload(JSON.stringify({ version: 1, state }));
  assert.equal(decoded.matters[0].title, '事项');
  assert.deepEqual(decoded.summaryCardMatterIds, ['m1']);
  assert.deepEqual(decoded.cardFormIds, []);
});

test('payload 损坏、版本不符或缺少 state 时拒绝读取', () => {
  assert.throws(() => decodeMatterPayload('{bad json'), /无法读取/);
  assert.throws(() => decodeMatterPayload(JSON.stringify({ version: 1 })), /版本/);
  assert.throws(() => decodeMatterPayload(JSON.stringify({ version: 2, state: emptyMatterState() })), /版本/);
  assert.throws(() => decodeMatterPayload(JSON.stringify({ version: 1, state: { matters: {} } })), /格式错误/);
});
