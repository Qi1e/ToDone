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

const { desktopModel, desktopFields, desktopListView, applyDesktopCommand, compactPageLayout } = bundle.modules['domain/DesktopCard'];
const { cardPreference, cardContainsMatter, withSelection, withPreference, moveField } = bundle.modules['domain/CardConfig'];
const { MatterState } = bundle.modules['domain/MatterState'];
const { emptyMatterState } = bundle.modules['domain/MatterSnapshot'];
const { ModuleType } = bundle.modules['model/Types'];
const { TransactionalMatterRepository } = bundle.modules['domain/TransactionalMatterRepository'];
const { MemoryMatterPersistence } = bundle.modules['mocks/MockMatterService'];

function desktopFixture(options = {}) {
  const snapshot = emptyMatterState();
  const state = new MatterState(snapshot);
  const matter = state.addMatter({
    title: '每日阅读', counterMode: 'amount', counterUnit: '页', counterSteps: [5, 10],
    enabledModuleTypes: [ModuleType.Counter, ModuleType.Checklist, ModuleType.Note, ModuleType.Deadline],
    note: '先读序言', deadlineTimestamp: Date.now() - 2 * 86400000, ...options
  });
  const card = { formId: '123', cardType: 'single', revision: 1,
    config: { matterId: matter.id, dimension: '2×2' } };
  const render = () => desktopModel(state, card.config, card.cardType === 'summary');
  const page = () => render().rows[0].pages[0];
  return { state, snapshot, matter, card, page, render };
}

test('桌面预览使用真实绑定，已删除事项与主动清空均不回退到其他事项', () => {
  const { state, card, matter, render } = desktopFixture();
  const other = state.addMatter({ title: '其他事项' });
  state.setSingleCardMatter(other.id);
  state.toggleSummaryCardMatter(other.id);
  assert.equal(render().rows[0].id, matter.id);
  state.deleteMatter(matter.id);
  assert.deepEqual(render().rows, []);
  assert.match(render().empty, /不可用/);
  card.cardType = 'summary';
  card.config.matterIds = [];
  assert.deepEqual(render().rows, []);
  assert.match(render().empty, /选择/);
});

test('卡片独立选择按用户顺序回显，不串改其他实例，最多三项且无重复', () => {
  const { state, card, matter } = desktopFixture();
  const b = state.addMatter({ title: '第二项' });
  const c = state.addMatter({ title: '第三项' });
  const d = state.addMatter({ title: '第四项' });
  const config = withSelection(card.config, [b.id, b.id, c.id, matter.id, d.id], true);
  assert.deepEqual(desktopModel(state, config, true).rows.map(row => row.id), [b.id, c.id, matter.id]);
  assert.equal(card.config.matterIds, undefined);
  state.deleteMatter(c.id);
  assert.deepEqual(desktopModel(state, config, true).rows.map(row => row.id), [b.id, matter.id]);
  assert.equal(desktopModel(state, card.config, false).rows[0].id, matter.id);
});

test('逐事项主副页设置往返、隐藏与恢复自动；无效配置不能重复显示', () => {
  const id = 'a';
  const raw = { matterIds: [id, id], dimension: '4×4', preferences: [
    { matterId: id, primary: ['time', 'time', 'invalid', 'count'], secondary: ['time', 'note', 'note'] },
    { matterId: 'orphan', primary: ['count'], secondary: [] }
  ] };
  const config = parseCardConfig(serializeCardConfig(raw));
  assert.deepEqual(config.preferences, [{ matterId: id, primary: ['time', 'count'], secondary: ['note'] }]);
  const pref = cardPreference(config, id, ['count', 'time', 'note', 'list'], true);
  assert.equal(moveField(pref, 'list', 'primary', false), undefined);
  const next = moveField(pref, 'list', 'primary', true);
  assert.equal(moveField(next, 'note', 'primary', true), undefined);
  const hidden = moveField(next, 'count', 'hidden', true);
  assert.deepEqual(hidden.primary, ['time', 'list']);
  assert.deepEqual(pref.primary, ['time', 'count']);
  assert.deepEqual(withPreference(config, id).preferences, []);
  assert.deepEqual(withSelection(config, ['b'], true).preferences, []);
});

test('多模块默认同时提供计数和列表，时间与备注为独立副页，紧急颜色仅表示时间', () => {
  const { state, card, matter, page, render } = desktopFixture();
  state.addChecklistItem(matter.id, '读第一章');
  assert.deepEqual(desktopFields(state, matter), ['count', 'list', 'time', 'note']);
  assert.deepEqual(page().metrics.map(metric => metric.field), ['count', 'list']);
  assert.equal(page().actions[0].label, '+5');
  assert.equal(page().checks[0].title, '读第一章');
  card.cardType = 'summary';
  card.config.matterIds = [matter.id];
  const pages = render().rows[0].pages;
  assert.deepEqual(pages.map(p => p.metrics.map(m => m.field)), [['count', 'list'], ['time'], ['note']]);
  assert.equal(pages[0].metrics[0].urgent, false);
  assert.equal(pages[1].metrics[0].urgent, true);
  assert.equal(pages[1].metrics[0].unit, '天');
  assert.equal(pages[2].metrics[0].value, '先读序言');
  card.config = withPreference(card.config, matter.id, { matterId: matter.id, primary: ['time'], secondary: ['list'] });
  assert.deepEqual(page().actions, []);
  assert.equal(render().rows[0].pages[1].checks.length, 1);
});

test('宽卡两种常用步长按真实单位计入并更新七日趋势，窄卡拒绝不可见步长', () => {
  const { state, snapshot, card, matter, page } = desktopFixture();
  card.config.dimension = '2×4';
  assert.deepEqual(page().actions.map(a => a.label), ['+5', '+10']);
  const command = page().actions[1].command;
  applyDesktopCommand(snapshot, card, false, command);
  assert.equal(state.counterTotal(matter.id), 10);
  assert.equal(page().series.at(-1), 10);
  assert.equal(page().metrics[0].unit, '页');
  card.config.dimension = '2×2';
  assert.throws(() => applyDesktopCommand(snapshot, card, false, command), /重新操作/);
  assert.equal(state.counterTotal(matter.id), 10);
});

test('拒绝失效指令，包括跨卡、换绑、修改步长、隐藏、禁用及跨日', () => {
  const { state, snapshot, matter, card, page } = desktopFixture();
  const command = page().actions[0].command;
  const reject = (candidate, summary = false, day = Date.now()) =>
    assert.throws(() => applyDesktopCommand(snapshot, candidate, summary, command, day), /重新操作/);
  reject(card, true);
  reject({ ...card, config: { matterId: 'unknown' } });
  reject(card, false, Date.now() + 86400000);
  reject({ ...card, config: withPreference(card.config, matter.id,
    { matterId: matter.id, primary: ['time'], secondary: [] }) });
  const counter = matter.enabledModules.find(m => m.moduleType === ModuleType.Counter);
  counter.configJson = JSON.stringify({ mode: 'amount', fixedSteps: [20], unit: '页' });
  reject(card);
  state.toggleModule(matter.id, ModuleType.Counter);
  reject(card);
  assert.equal(snapshot.counterEntries.length, 0);
});

test('旧版事件记录与计次都按一次处理，每日打卡的并行旧指令不会重复或反向打卡', () => {
  const { state, snapshot, matter, card, page } = desktopFixture({ counterMode: 'daily_once', counterUnit: '天' });
  const action = page().actions[0];
  assert.equal(action.label, '打卡');
  applyDesktopCommand(snapshot, card, false, action.command);
  assert.equal(page().actions[0].label, '已打卡');
  assert.equal(page().actions[0].command, '');
  assert.throws(() => applyDesktopCommand(snapshot, card, false, action.command));
  assert.equal(state.counterToday(matter.id), 1);
  const counter = matter.enabledModules.find(m => m.moduleType === ModuleType.Counter);
  counter.moduleType = ModuleType.EventRecord;
  applyDesktopCommand(snapshot, card, false, page().actions[0].command);
  assert.equal(snapshot.eventRecords.length, 1);
  const tally = desktopFixture({ counterMode: 'tally', counterUnit: '次' });
  applyDesktopCommand(tally.snapshot, tally.card, false, tally.page().actions[0].command);
  assert.equal(tally.state.counterTotal(tally.matter.id), 1);
});

test('列表按未完成项补位，可原地撤回；过期操作和关联事项不得勾选', () => {
  const { state, snapshot, card, matter, page } = desktopFixture();
  const linked = state.addMatter({ title: '参考资料' });
  state.addMatterListEntry(matter.id, linked.id);
  for (let i = 0; i < 14; i++) state.addChecklistItem(matter.id, '第' + i + '章');
  const ref = snapshot.checklistItems[0];
  assert.equal(ref.entryType, 'matter_ref');
  assert.throws(() => applyDesktopCommand(snapshot, card, false,
    JSON.stringify(['check', matter.id, ref.id, true, ref.updatedAt])));
  const first = page().checks[0];
  assert.equal(first.title, '第0章');
  applyDesktopCommand(snapshot, card, false, first.command);
  assert.throws(() => applyDesktopCommand(snapshot, card, false, first.command));
  assert.equal(page().checks[0].title, '第1章');
  assert.equal(page().checks.at(-1).done, true);
  applyDesktopCommand(snapshot, card, false, page().checks.at(-1).command);
  assert.equal(page().checks[0].title, '第0章');
  assert.equal(ref.completed, false);
  assert.equal(page().metrics[1].unit, '/ 14');
});

test('桌面操作失败重试与重复投递使用相同回执，多个实例独立记入', async () => {
  const { snapshot, card, matter, page } = desktopFixture();
  const persistence = new MemoryMatterPersistence(snapshot);
  const write = persistence.compareAndSwap.bind(persistence);
  const command = page().actions[0].command;
  const request = (client, id) => client.transact({ id, fingerprint: 'desktop:' + command },
    candidate => applyDesktopCommand(candidate, card, false, command));
  const client = new TransactionalMatterRepository(persistence);
  persistence.compareAndSwap = async () => { throw new Error('disk full'); };
  await assert.rejects(request(client, 'form:123:a'), /disk full/);
  persistence.compareAndSwap = write;
  await request(client, 'form:123:a');
  const other = new TransactionalMatterRepository(persistence);
  await Promise.all([request(other, 'form:456:b'), request(client, 'form:123:a')]);
  assert.equal(new MatterState((await persistence.read()).state).counterTotal(matter.id), 10);
});

test('汇总卡按实际行数分配宽度，换成三行后不再接受第二个步长', () => {
  const { snapshot, state, matter, card, page } = desktopFixture();
  card.cardType = 'summary';
  card.config = { dimension: '4×4', matterIds: [matter.id] };
  assert.equal(page().series.length, 7);
  assert.equal(page().metrics[0].detail, '累计 0 页');
  const command = page().actions[1].command;
  card.config.matterIds.push(state.addMatter({ title: '明日计划' }).id);
  applyDesktopCommand(snapshot, card, true, command);
  assert.equal(page().series.at(-1), 10);
  card.config.matterIds.push(state.addMatter({ title: '第三项' }).id);
  assert.equal(page().actions.length, 1);
  assert.throws(() => applyDesktopCommand(snapshot, card, true, command), /重新操作/);
  assert.equal(state.counterToday(matter.id), 10);
});

test('每日打卡使用连续天数，兼容原计次配置中的单位', () => {
  const { snapshot, card, page } = desktopFixture({ counterMode: 'daily_once', counterUnit: '次' });
  assert.equal(page().metrics[0].unit, '天');
  applyDesktopCommand(snapshot, card, false, page().actions[0].command);
  assert.equal(page().metrics[0].value, '1');
  assert.equal(page().metrics[0].detail, '累计 1 天');
});

test('大号汇总利用少行时的横向空间，用户放在副页的字段不会自动挪回', () => {
  const fields = ['time', 'note'];
  const config = { dimension: '4×4', matterIds: ['a', 'b'] };
  assert.deepEqual(cardPreference(config, 'a', fields, true).primary, fields);
  assert.deepEqual(cardPreference({ ...config, matterIds: ['a', 'b', 'c'] }, 'a', fields, true).secondary, ['note']);
  const preferred = { matterId: 'a', primary: ['time'], secondary: ['note'] };
  assert.deepEqual(cardPreference(withPreference(config, 'a', preferred), 'a', fields, true), preferred);
  assert.deepEqual(cardPreference(config, 'a', ['count', 'list', 'time'], true).primary, ['count', 'list']);
});

test('清空单卡后不再展示旧内容，也拒绝旧按钮', () => {
  const { snapshot, card, matter, page, render } = desktopFixture();
  const command = page().actions[0].command;
  const config = withPreference(card.config, matter.id, { matterId: matter.id, primary: ['count'], secondary: [] });
  card.config = parseCardConfig(serializeCardConfig(withSelection(config, [], false)));
  assert.equal(card.config.matterId, undefined);
  assert.deepEqual(card.config.preferences, []);
  assert.deepEqual(render().rows, []);
  assert.throws(() => applyDesktopCommand(snapshot, card, false, command));
});

test('长列表按组浏览可到达全部普通项，翻到后面的条目仍按当前值勾选和撤回', () => {
  const { snapshot, state, matter, card, page } = desktopFixture();
  const other = state.addMatter({ title: '其他事项' });
  for (let i = 1; i <= 31; i++) state.addChecklistItem(matter.id, '章节 ' + i);
  const list = state.checklistItemsFor(matter.id);
  for (const item of list.slice(-4)) state.toggleChecklistItem(item.id);
  const saved = JSON.stringify(snapshot);
  const all = [];
  let group = 0;
  do {
    const view = desktopListView(state, card.config, false, matter.id, group, 123);
    assert.equal(view.refresh, 123);
    const current = view.row.pages[0];
    assert.ok(current.checks.length <= 8);
    all.push(...current.checks);
    group = current.nextGroup;
    assert.ok(all.length <= list.length);
  } while (group !== 0);
  assert.equal(new Set(all.map(item => item.title)).size, 31);
  assert.equal(JSON.stringify(snapshot), saved);
  const lastOpen = all.find(item => item.title === '章节 27');
  assert.ok(!page().checks.some(item => item.title === lastOpen.title));
  applyDesktopCommand(snapshot, card, false, lastOpen.command);
  assert.equal(list[26].completed, true);
  assert.throws(() => applyDesktopCommand(snapshot, card, false, lastOpen.command));
  applyDesktopCommand(snapshot, card, false, all.at(-1).command);
  assert.equal(state.checklistItemsFor(matter.id).find(item => item.title === all.at(-1).title).completed, false);
  assert.equal(desktopListView(state, card.config, false, other.id, 1, 1), undefined);
  assert.equal(desktopListView(state, card.config, false, matter.id, -1, 1), undefined);
  const config = withPreference(card.config, matter.id, { matterId: matter.id, primary: ['count'], secondary: [] });
  assert.equal(desktopListView(state, config, false, matter.id, 1, 1), undefined);
});

test('列表只在副页时，后续条目仍保持该行的主页与其他字段，刷新后从第一组展示', () => {
  const { state, matter, card } = desktopFixture();
  for (let i = 1; i <= 11; i++) state.addChecklistItem(matter.id, '任务 ' + i);
  const config = withPreference({ matterIds: [matter.id], dimension: '4×4' }, matter.id,
    { matterId: matter.id, primary: ['count'], secondary: ['list', 'note'] });
  const view = desktopListView(state, config, true, matter.id, 1, 80);
  assert.equal(view.row.pages[1].checks[0].title, '任务 9');
  assert.equal(view.row.pages[1].nextGroup, 0);
  assert.equal(view.row.pages[0].actions.length, 2);
  assert.equal(view.row.pages[2].metrics[0].value, '先读序言');
  assert.equal(desktopModel(state, config, true).rows[0].pages[1].checks[0].title, '任务 1');
  assert.equal(card.config.matterIds, undefined);
});

const { DesktopQueue } = bundle.modules['domain/DesktopQueue'];

test('逐笔确认混合操作，快速点两个条目不会吞掉第二项，也不会重复勾选或打卡', () => {
  const queue = new DesktopQueue();
  assert.equal(queue.press('abc', '勾选第一项', false), true);
  const first = queue.operationId;
  assert.equal(queue.press('abc', '勾选第一项', false), false);
  assert.equal(queue.press('abc', '勾选第二项', false), false);
  assert.equal(queue.press('abc', '勾选第二项', false), false);
  assert.equal(queue.press('abc', '打卡', false), false);
  assert.equal(queue.press('abc', '打卡', false), false);
  assert.equal(queue.press('abc', '+200', true), false);
  assert.equal(queue.press('abc', '+200', true), false);
  assert.equal(queue.press('abc', '+350', true), false);
  const order = ['勾选第二项', '打卡', '+200', '+200', '+350'];
  assert.deepEqual(queue.queued, order);
  for (const next of order) {
    const previous = queue.operationId;
    assert.equal(queue.acknowledge('abc', previous), true);
    assert.equal(queue.command, next);
    assert.match(queue.operationId, /^form:abc:/);
    assert.notEqual(queue.operationId, previous);
    assert.equal(queue.acknowledge('abc', first), false);
    assert.equal(queue.command, next);
  }
  assert.equal(queue.acknowledge('abc', queue.operationId), false);
  assert.equal(queue.command, '');
});

test('未确认时保留原请求、原步长和既有队列，超时点原按钮也不产生新 ID', () => {
  const queue = new DesktopQueue();
  assert.equal(queue.press('abc', '+200', true, 100), true);
  const original = queue.operationId;
  queue.press('abc', '+350', true, 200);
  queue.unconfirmed = true;
  assert.equal(queue.press('abc', '+350', true, 250), false);
  assert.equal(queue.press('abc', '+200', true, 300), true);
  assert.equal(queue.operationId, original);
  assert.deepEqual(queue.queued, ['+350']);
  assert.equal(queue.acknowledge('abc', original), true);
  assert.equal(queue.unconfirmed, false);
  assert.equal(queue.command, '+350');
  queue.reset();
  assert.equal(queue.press('abc', '勾选', false, 500), true);
  const check = queue.operationId;
  assert.equal(queue.press('abc', '勾选', false, 4000), true);
  assert.equal(queue.operationId, check);
  queue.reset();
  assert.equal(queue.acknowledge('abc', check), false);
  assert.equal(queue.command, '');
  assert.deepEqual(queue.queued, []);
});

test('计数和勾选返回更新的事项，只联动实际显示该事项的卡片，兼容旧卡双配置', () => {
  const { state, matter, card, snapshot, page } = desktopFixture();
  state.addChecklistItem(matter.id, '第一章');
  assert.equal(applyDesktopCommand(snapshot, card, false, page().actions[0].command), matter.id);
  assert.equal(applyDesktopCommand(snapshot, card, false, page().checks[0].command), matter.id);
  const old = { ...card, config: { matterId: matter.id, matterIds: ['另外一项'] } };
  assert.equal(cardContainsMatter(old, matter.id), true);
  assert.equal(cardContainsMatter(old, '另外一项'), false);
  old.cardType = CARD_TYPE_SUMMARY;
  assert.equal(cardContainsMatter(old, matter.id), false);
  assert.equal(cardContainsMatter(old, '另外一项'), true);
  old.cardType = CARD_TYPE_LEGACY;
  assert.equal(cardContainsMatter(old, matter.id), true);
  assert.equal(cardContainsMatter(old, '另外一项'), true);
  assert.equal(cardContainsMatter(old, ''), false);
});

test('2×2 单事项卡排版预算：单模块保留次要信息，双模块含底部控件时收起副行与进度条防止重叠', () => {
  const { state, matter, card, page } = desktopFixture();
  state.addChecklistItem(matter.id, '读第一章');
  const setFields = (fields) => {
    card.config = withPreference(card.config, matter.id, { matterId: matter.id, primary: fields, secondary: [] });
    return page();
  };
  const estimatedBodyHeight = (p, layout) => {
    let h = layout.primaryMaxHeight;
    if (layout.showDetail && p.metrics[0]?.detail) h += layout.columnSpace + 18;
    if (layout.showProgress) h += layout.columnSpace + 4;
    if (p.metrics.length > 1) h += layout.columnSpace + layout.captionMaxHeight;
    return h;
  };

  // 单模块保留完整次要信息（累计数值、列表进度条、备注多行）
  const onlyCount = setFields(['count']);
  const onlyCountLayout = compactPageLayout(onlyCount);
  assert.equal(onlyCountLayout.tightDual, false);
  assert.equal(onlyCountLayout.showDetail, true);
  assert.ok(estimatedBodyHeight(onlyCount, onlyCountLayout) <= 61);

  const onlyList = setFields(['list']);
  const onlyListLayout = compactPageLayout(onlyList);
  assert.equal(onlyListLayout.showProgress, true);
  assert.ok(estimatedBodyHeight(onlyList, onlyListLayout) <= 61);

  const onlyNote = setFields(['note']);
  const onlyNoteLayout = compactPageLayout(onlyNote);
  assert.equal(onlyNoteLayout.primaryLines, 4);
  assert.ok(estimatedBodyHeight(onlyNote, onlyNoteLayout) <= 92);

  // 所有含底部按钮或清单行的双模块组合均进入紧凑双行模式，且最大高度不超过 51vp（兼容较窄屏与特大字体）
  const tightPairs = [
    ['count', 'note'], ['note', 'count'],
    ['list', 'note'], ['note', 'list'],
    ['count', 'time'], ['time', 'count'],
    ['list', 'time'], ['time', 'list'],
    ['count', 'list'], ['list', 'count']
  ];
  for (const pair of tightPairs) {
    const p = setFields(pair);
    const layout = compactPageLayout(p);
    assert.equal(layout.tightDual, true, pair.join('+'));
    assert.equal(layout.showDetail, false, pair.join('+'));
    assert.equal(layout.showProgress, false, pair.join('+'));
    assert.equal(layout.primaryLines, 1, pair.join('+'));
    assert.ok(estimatedBodyHeight(p, layout) <= 51, `${pair.join('+')} height=${estimatedBodyHeight(p, layout)}`);
  }

  // 无底部交互控件的双模块组合（时间 + 备注）可保留完整时间说明或两行备注，且不超 92vp
  const timeNote = setFields(['time', 'note']);
  const timeNoteLayout = compactPageLayout(timeNote);
  assert.equal(timeNoteLayout.tightDual, false);
  assert.equal(timeNoteLayout.showDetail, true);
  assert.ok(estimatedBodyHeight(timeNote, timeNoteLayout) <= 92);

  const noteTime = setFields(['note', 'time']);
  const noteTimeLayout = compactPageLayout(noteTime);
  assert.equal(noteTimeLayout.tightDual, false);
  assert.equal(noteTimeLayout.primaryLines, 2);
  assert.equal(noteTimeLayout.showDetail, false);
  assert.ok(estimatedBodyHeight(noteTime, noteTimeLayout) <= 92);
});
