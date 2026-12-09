import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());
const { diffMatterRelations, mergeMatterState, remainderToState, splitMatterRelations, splitMatterRemainder } =
  bundle.modules['domain/MatterRelations'];

function sampleState() {
  return {
    matters: [
      {
        id: 'm1', title: '事项一', description: '说明', createdAt: 1, updatedAt: 2,
        archived: false, orderIndex: 0, clusterId: 'c1', lastEditorToken: 'token',
        enabledModules: [
          { id: 'mod1', matterId: 'm1', moduleType: 'Counter', configJson: '{"mode":"fixed"}', createdAt: 1, updatedAt: 2 },
          { id: 'mod2', matterId: 'm1', moduleType: 'Note', configJson: '{"text":"备注"}', createdAt: 1, updatedAt: 2 }
        ],
        disabledModules: [
          { id: 'mod3', matterId: 'm1', moduleType: 'Deadline', configJson: '{}', createdAt: 1, updatedAt: 2 }
        ]
      },
      {
        id: 'm2', title: '事项二', createdAt: 3, updatedAt: 4,
        archived: false, orderIndex: 1, enabledModules: []
      }
    ],
    clusters: [
      { id: 'c1', color: '#111111', createdAt: 1, updatedAt: 1 },
      { id: 'c2', color: '#222222', createdAt: 2, updatedAt: 2 }
    ],
    eventRecords: [{ id: 'e1', matterId: 'm1', timestamp: 10, note: '记录' }],
    counterEntries: [{ id: 'n1', matterId: 'm1', value: 2, timestamp: 11 }],
    checklistItems: [
      { id: 'ci1', matterId: 'm1', title: '清单', completed: false, entryType: 'text', orderIndex: 0, createdAt: 1, updatedAt: 1 }
    ],
    singleCardMatterId: 'm1',
    summaryCardMatterIds: ['m1', 'm2'],
    cardFormIds: ['form1'],
    tags: [{ id: 't1', name: '工作', color: '#FF0000' }],
    timelineImported: true
  };
}

function clone(value) {
  return JSON.parse(JSON.stringify(value));
}

test('事项关系拆分后合并可还原，并保留启用/停用模块与顺序', () => {
  const state = sampleState();
  const merged = mergeMatterState(splitMatterRemainder(state), splitMatterRelations(state));
  assert.deepEqual(clone(merged), clone(state));
});

test('只改标题时差异仅包含一条 matter 更新', () => {
  const previous = sampleState();
  const next = clone(previous);
  next.matters[0].title = '事项一改';
  next.matters[0].updatedAt = 9;
  const changes = diffMatterRelations(splitMatterRelations(previous), splitMatterRelations(next));
  assert.equal(changes.matters.update.length, 1);
  assert.equal(changes.matters.update[0].title, '事项一改');
  assert.equal(changes.matters.insert.length, 0);
  assert.equal(changes.matters.deleteIds.length, 0);
  assert.equal(changes.clusters.update.length + changes.clusters.insert.length + changes.clusters.deleteIds.length, 0);
  assert.equal(changes.modules.update.length + changes.modules.insert.length + changes.modules.deleteIds.length, 0);
  assert.equal(changes.checklistItems.update.length + changes.checklistItems.insert.length +
    changes.checklistItems.deleteIds.length, 0);
  assert.equal(changes.eventRecords.update.length + changes.eventRecords.insert.length +
    changes.eventRecords.deleteIds.length, 0);
  assert.equal(changes.counterEntries.update.length + changes.counterEntries.insert.length +
    changes.counterEntries.deleteIds.length, 0);
});

test('新增记录和计数只产生对应流水的 insert', () => {
  const previous = sampleState();
  const next = clone(previous);
  next.eventRecords.push({ id: 'e2', matterId: 'm2', timestamp: 20, note: '第二条' });
  next.counterEntries.push({ id: 'n2', matterId: 'm2', value: 3, timestamp: 21 });
  const changes = diffMatterRelations(splitMatterRelations(previous), splitMatterRelations(next));
  assert.equal(changes.eventRecords.insert.length, 1);
  assert.equal(changes.eventRecords.insert[0].id, 'e2');
  assert.equal(changes.counterEntries.insert.length, 1);
  assert.equal(changes.counterEntries.insert[0].value, 3);
  assert.equal(changes.matters.insert.length + changes.matters.update.length + changes.matters.deleteIds.length, 0);
});

test('删除事项时同时给出事项、模块、清单与流水删除，删除簇也单独列出', () => {
  const previous = sampleState();
  const next = clone(previous);
  next.matters = next.matters.filter(matter => matter.id !== 'm1');
  next.clusters = next.clusters.filter(cluster => cluster.id !== 'c2');
  next.checklistItems = [];
  next.eventRecords = [];
  next.counterEntries = [];
  const changes = diffMatterRelations(splitMatterRelations(previous), splitMatterRelations(next));
  assert.deepEqual(changes.matters.deleteIds, ['m1']);
  assert.deepEqual(changes.clusters.deleteIds, ['c2']);
  assert.deepEqual(changes.checklistItems.deleteIds, ['ci1']);
  assert.deepEqual(changes.modules.deleteIds.sort(), ['mod1', 'mod2', 'mod3']);
  assert.deepEqual(changes.eventRecords.deleteIds, ['e1']);
  assert.deepEqual(changes.counterEntries.deleteIds, ['n1']);
});

test('remainder 保留卡片字段、标签与旧时间线导入标记，事项关系、记录与计数置空', () => {
  const state = sampleState();
  const remainder = splitMatterRemainder(state);
  assert.equal(remainder.eventRecords, undefined);
  assert.equal(remainder.counterEntries, undefined);
  assert.deepEqual(remainder.summaryCardMatterIds, state.summaryCardMatterIds);
  assert.deepEqual(remainder.tags, state.tags);
  assert.equal(remainder.timelineImported, true);
  const reduced = remainderToState(remainder);
  assert.deepEqual(reduced.matters, []);
  assert.deepEqual(reduced.clusters, []);
  assert.deepEqual(reduced.checklistItems, []);
  assert.deepEqual(reduced.eventRecords, []);
  assert.deepEqual(reduced.counterEntries, []);
  assert.deepEqual(reduced.tags, state.tags);
  assert.equal(reduced.timelineImported, true);
});
