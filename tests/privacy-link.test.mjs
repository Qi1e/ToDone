import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const { selectPrivacyStatementUrl } = bundle.modules['domain/PrivacyLink'];

test('优先选择隐私声明类型的托管链接', () => {
  const url = selectPrivacyStatementUrl([
    { type: 2, url: 'https://agreement.example.com/user' },
    { type: 1, url: '  https://agreement.example.com/privacy  ' }
  ], 1);
  assert.equal(url, 'https://agreement.example.com/privacy');
});

test('缺少隐私声明类型时回退到首个有效 HTTP(S) 链接', () => {
  const url = selectPrivacyStatementUrl([
    { type: 1, url: '   ' },
    { type: 2, url: 'javascript:alert(1)' },
    { type: 2, url: 'https://agreement.example.com/fallback' }
  ], 1);
  assert.equal(url, 'https://agreement.example.com/fallback');
});

test('没有有效链接时返回 undefined', () => {
  assert.equal(selectPrivacyStatementUrl([]), undefined);
  assert.equal(selectPrivacyStatementUrl([{ type: 1, url: 'file:///local' }]), undefined);
});
