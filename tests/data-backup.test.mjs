import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const { BACKUP_FORMAT, BACKUP_FORMAT_VERSION, buildBackup, parseBackup, serializeBackup } =
  bundle.modules['domain/DataBackup'];
const { emptyMatterState } = bundle.modules['domain/MatterSnapshot'];

test('备份可序列化并在解析后保持事项快照与附件清单一致', () => {
  const matter = { version: 1, revision: 7, state: emptyMatterState(), receipts: [] };
  const backup = buildBackup(0, matter, '{"version":6,"blocks":[]}', ['attach_a.png']);
  const parsed = parseBackup(serializeBackup(backup));
  assert.equal(parsed.format, BACKUP_FORMAT);
  assert.equal(parsed.formatVersion, BACKUP_FORMAT_VERSION);
  assert.equal(parsed.schemaVersion, 0);
  assert.deepEqual(parsed.matter, matter);
  assert.equal(parsed.timeline, '{"version":6,"blocks":[]}');
  assert.deepEqual(parsed.attachments, ['attach_a.png']);
});

test('损坏或版本不符的备份被拒绝', () => {
  assert.throws(() => parseBackup('{bad json'), /备份文件无法读取/);
  const matter = { version: 1, revision: 0, state: emptyMatterState(), receipts: [] };
  assert.throws(() => parseBackup(JSON.stringify({
    format: 'x', formatVersion: 1, schemaVersion: 0, matter, timeline: '', attachments: []
  })), /备份格式不正确/);
  assert.throws(() => parseBackup(JSON.stringify({
    format: BACKUP_FORMAT, formatVersion: 2, schemaVersion: 0, matter, timeline: '', attachments: []
  })), /备份版本不受支持/);
  assert.throws(() => parseBackup(JSON.stringify({
    format: BACKUP_FORMAT, formatVersion: 1, schemaVersion: 0,
    matter: { version: 2, revision: 0, state: {}, receipts: [] }, timeline: '', attachments: []
  })), /事项备份损坏/);
  assert.throws(() => parseBackup(JSON.stringify({
    format: BACKUP_FORMAT, formatVersion: 1, schemaVersion: 0, matter, timeline: 1, attachments: []
  })), /日程备份损坏/);
  assert.throws(() => parseBackup(JSON.stringify({
    format: BACKUP_FORMAT, formatVersion: 1, schemaVersion: 0, matter, timeline: '', attachments: 'x'
  })), /附件清单损坏/);
});
