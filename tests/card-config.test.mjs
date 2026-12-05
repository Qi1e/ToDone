import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const {
  CARD_TYPE_LEGACY,
  CARD_TYPE_SINGLE,
  CARD_TYPE_SUMMARY,
  cardTypeFromFormName,
  legacyCardSeeds,
  parseCardConfig,
  serializeCardConfig,
  toggleMatterId
} = bundle.modules['domain/CardConfig'];

test('formName 映射卡片类型', () => {
  assert.equal(cardTypeFromFormName('single_matter_card'), CARD_TYPE_SINGLE);
  assert.equal(cardTypeFromFormName('summary_card'), CARD_TYPE_SUMMARY);
  assert.equal(cardTypeFromFormName('other_card'), CARD_TYPE_LEGACY);
});

test('卡片配置序列化与解析往返一致', () => {
  const config = { matterId: 'm1', matterIds: ['m1', 'm2'] };
  assert.deepEqual(parseCardConfig(serializeCardConfig(config)), config);
});

test('parseCardConfig 丢弃空值并最多保留三个事项', () => {
  assert.deepEqual(parseCardConfig('{"matterId":"m1","matterIds":["a","","b","c","d"]}'),
    { matterId: 'm1', matterIds: ['a', 'b', 'c'] });
  assert.deepEqual(parseCardConfig('{"matterId":""}'), {});
  assert.deepEqual(parseCardConfig('not json'), {});
});

test('toggleMatterId 支持选中与取消，最多保留三个', () => {
  assert.deepEqual(toggleMatterId([], 'a'), ['a']);
  assert.deepEqual(toggleMatterId(['a'], 'a'), []);
  assert.deepEqual(toggleMatterId(['a', 'b', 'c'], 'd'), ['b', 'c', 'd']);
});

test('legacyCardSeeds 为每个 formId 生成带全局选择的兼容卡', () => {
  const seeds = legacyCardSeeds(['f1', 'f2'], 'm1', ['m1', 'm2']);
  assert.equal(seeds.length, 2);
  assert.equal(seeds[0].formId, 'f1');
  assert.equal(seeds[0].cardType, CARD_TYPE_LEGACY);
  assert.deepEqual(seeds[0].config, { matterId: 'm1', matterIds: ['m1', 'm2'] });
  assert.equal(seeds[1].formId, 'f2');
});
