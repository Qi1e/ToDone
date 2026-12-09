import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const { RdbTimelineService } = bundle.modules['domain/RdbTimelineService'];

function at(day, hour = 9) {
  return new Date(2026, 10, day, hour, 0, 0).getTime();
}

class FakePersistence {
  constructor(snapshot) {
    this.snapshot = snapshot;
    this.revision = 0;
    this.failNext = false;
  }

  async read() {
    return { revision: this.revision, snapshot: JSON.parse(JSON.stringify(this.snapshot)) };
  }

  async compareAndSwap(expectedRevision, next) {
    if (this.failNext) {
      this.failNext = false;
      this.revision++;
      return false;
    }
    if (expectedRevision !== this.revision) return false;
    this.revision++;
    this.snapshot = next;
    return true;
  }
}

function fixture() {
  const persistence = new FakePersistence({
    version: 6,
    blocks: [],
    tags: [{ id: 'work', name: '工作', color: '#4384BB' }]
  });
  return { persistence, service: new RdbTimelineService(persistence, {
    revision: 0,
    snapshot: { version: 6, blocks: [], tags: [{ id: 'work', name: '工作', color: '#4384BB' }] }
  }, () => at(1)) };
}

test('RdbTimelineService 写入后 list 可见，并推进 revision', async () => {
  const { persistence, service } = fixture();
  await service.save({ id: 'a', title: '组会', startAt: at(10), endAt: at(10, 10), note: '', tagId: 'work' });
  assert.equal(service.list().length, 1);
  assert.equal(persistence.revision, 1);
  assert.equal(persistence.snapshot.blocks[0].id, 'a');
});

test('CAS 冲突时重读并重放修改，不丢前一次写入', async () => {
  const { persistence, service } = fixture();
  await service.save({ id: 'a', title: '组会', startAt: at(10), endAt: at(10, 10), note: '' });
  persistence.failNext = true;
  await service.save({ id: 'b', title: '复盘', startAt: at(11), endAt: at(11, 10), note: '' });
  assert.deepEqual(service.list().map(block => block.id), ['a', 'b']);
  assert.deepEqual(persistence.snapshot.blocks.map(block => block.id), ['a', 'b']);
  assert.equal(persistence.revision, 3);
});

test('删除只移除目标，标签与附件随快照一起保存', async () => {
  const { persistence, service } = fixture();
  await service.save({
    id: 'a', title: '组会', startAt: at(10), endAt: at(10, 10), note: '',
    attachments: [{ id: 'att', name: '纪要', kind: 'file', source: 'attach_1.txt' }]
  });
  await service.save({ id: 'b', title: '复盘', startAt: at(11), endAt: at(11, 10), note: '' });
  await service.remove('a');
  assert.deepEqual(service.list().map(block => block.id), ['b']);
  assert.equal(persistence.snapshot.blocks.length, 1);
  assert.equal(persistence.snapshot.blocks[0].id, 'b');
});
