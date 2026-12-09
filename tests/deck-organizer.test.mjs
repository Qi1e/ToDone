import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());

const { ModuleType } = bundle.modules['model/Types'];
const { MatterState } = bundle.modules['domain/MatterState'];
const { CardStackLayout } = bundle.modules['components/CardStackLayout'];
const {
  DeckOrganizerController,
  ORGANIZER_DWELL_MS,
  ORGANIZER_LOCAL_TILT_DEG
} = bundle.modules['components/DeckOrganizerLayout'];

function makeState(titles) {
  const raw = {
    matters: [],
    clusters: [],
    eventRecords: [],
    counterEntries: [],
    checklistItems: [],
    singleCardMatterId: '',
    summaryCardMatterIds: [],
    cardFormIds: []
  };
  const state = new MatterState(raw);
  titles.forEach(title => state.addMatter({ title }));
  return { raw, state };
}

test('贴面成簇自动聚拢相邻；单卡改投不吞并原簇，且原簇只剩单卡时自动解散', () => {
  const { raw, state } = makeState(['A', 'B', 'C', 'D', 'E']);
  const [a, b, c, d, e] = state.allMatters();

  assert.equal(state.attachToCluster(d.id, a.id), true);
  assert.deepEqual(state.allMatters().map(m => m.title), ['A', 'D', 'B', 'C', 'E']);
  assert.ok(a.clusterId);
  assert.equal(d.clusterId, a.clusterId);

  assert.equal(state.attachToCluster(e.id, c.id), true);
  assert.ok(c.clusterId);
  assert.equal(e.clusterId, c.clusterId);
  assert.notEqual(c.clusterId, a.clusterId);

  // D 从 A 的簇单卡改投 C 的簇：A 只剩 1 张卡，自动解散原簇
  assert.equal(state.attachToCluster(d.id, c.id), true);
  assert.equal(d.clusterId, c.clusterId);
  assert.equal(a.clusterId, undefined);
  assert.equal(raw.clusters.length, 1);
  assert.deepEqual(state.allMatters().map(m => m.title), ['A', 'B', 'C', 'D', 'E']);
});

test('物理夹层插纸排序：簇内重排保持簇、插进簇缝自动并入、拖离簇外自动退出并清孤簇', () => {
  const { raw, state } = makeState(['A', 'B', 'C', 'D']);
  const [a, b, c, d] = state.allMatters();
  state.attachToCluster(b.id, a.id); // [A, B] 同簇，顺序 A, B, C, D

  // 簇内重排：B 移到 A 前面
  const kept = state.placeMatterAt(b.id, 0);
  assert.equal(kept.clusterAction, 'kept');
  assert.deepEqual(state.allMatters().map(m => m.title), ['B', 'A', 'C', 'D']);
  assert.equal(b.clusterId, a.clusterId);

  // 外部单卡 C 插进 B 和 A 之间（remaining = [B, A, D], insertIndex = 1）
  const joined = state.placeMatterAt(c.id, 1);
  assert.equal(joined.clusterAction, 'joined');
  assert.equal(c.clusterId, a.clusterId);
  assert.deepEqual(state.allMatters().map(m => m.title), ['B', 'C', 'A', 'D']);

  // B 和 C 依次拖离到末尾 D 之后：最后只剩 A 时自动解散孤簇
  const d1 = state.placeMatterAt(b.id, 3);
  assert.equal(d1.clusterAction, 'detached');
  assert.equal(b.clusterId, undefined);
  assert.equal(c.clusterId, a.clusterId);

  const d2 = state.placeMatterAt(c.id, 3);
  assert.equal(d2.clusterAction, 'detached');
  assert.equal(c.clusterId, undefined);
  assert.equal(a.clusterId, undefined);
  assert.equal(raw.clusters.length, 0);
});

test('整理撤销快照可精确还原顺序与簇绑定，同时保留新创建事项', () => {
  const { state } = makeState(['健身', '六级', '书单', '采购']);
  const [m0, m1, m2] = state.allMatters();
  state.attachToCluster(m1.id, m0.id);
  const before = state.captureOrganizationSnapshot();

  state.placeMatterAt(m0.id, 3);
  assert.equal(m0.clusterId, undefined);
  assert.equal(m1.clusterId, undefined);

  const extra = state.addMatter({ title: '新增事项' });
  state.restoreOrganizationSnapshot(before);

  assert.deepEqual(state.allMatters().map(m => m.title), ['健身', '六级', '书单', '采购', '新增事项']);
  assert.ok(state.findMatter(m0.id).clusterId);
  assert.equal(state.findMatter(m0.id).clusterId, state.findMatter(m1.id).clusterId);
  assert.ok(state.findMatter(extra.id));
});

test('首页单行摘要、短指标与逾期朱红判定准确', () => {
  const now = new Date(2026, 10, 26, 15, 0).getTime();
  const { state } = makeState([]);
  const urgent = state.addMatter({
    title: '课程汇报',
    enabledModuleTypes: [ModuleType.Deadline, ModuleType.Checklist],
    deadlineTimestamp: now - 3600000,
    deadlineHasTime: true
  });
  state.addChecklistItem(urgent.id, '试讲');
  assert.equal(state.isCardDeadlineUrgent(urgent, now), true);
  assert.equal(state.cardShortMetric(urgent, now), '已逾期');
  assert.match(state.cardCompactSummary(urgent, now), /已逾期 · 0 \/ 1/);

  const counterMatter = state.addMatter({
    title: '背单词',
    enabledModuleTypes: [ModuleType.Counter]
  });
  state.addCounterEntry(counterMatter.id, 30);
  assert.equal(state.isCardDeadlineUrgent(counterMatter, now), false);
  assert.equal(state.cardShortMetric(counterMatter, now), '今日30');
  assert.match(state.cardCompactSummary(counterMatter, now), /今日 30 · 累计 30/);
});

test('CardStackLayout 区分同簇紧贴间距与跨簇间距，并提供合法聚焦落点', () => {
  const heights = [110, 110, 110, 110];
  const clusters = ['c1', 'c1', '', ''];
  const layout = new CardStackLayout(660, 64, heights, 720, clusters);
  assert.equal(layout.pairGapAfter(0), 4);
  assert.equal(layout.pairGapAfter(1), 14);
  assert.equal(layout.pairGapAfter(2), 14);
  assert.ok(layout.focusOffset(0) >= 0);
  assert.ok(layout.focusOffset(3) <= layout.limit);
});

test('拖动起始渐入：卡片在长按位置收拢并把拖卡移到右侧，未左推不进入插缝', () => {
  const items = Array.from({ length: 5 }, (_, i) => ({ id: `m${i}` }));
  const ctrl = new DeckOrganizerController();
  let frame = ctrl.begin(items, 'm0', 390, 640, 160, 180, 2000);
  assert.equal(frame.introProgress, 0);
  assert.equal(frame.drag.isSlipped, false);
  const startX = frame.drag.x;

  frame = ctrl.tick(2260, 0.5);
  assert.equal(frame.introProgress, 1);
  assert.ok(frame.drag.x > startX, '渐入结束后拖卡应移到长按位置右侧');
  assert.equal(frame.drag.isSlipped, false, '未左推时不应吸进夹缝');

  frame = ctrl.move(140, 180, 2300, 0.5);
  assert.equal(frame.drag.isSlipped, true, '向左推过阈值后才进入夹层插纸');
});

test('DeckOrganizerController：右拉全局总览、左推锚点防漂移、物理夹层 zIndex 穿插、悬停贴面成簇', () => {
  const items = Array.from({ length: 16 }, (_, i) => ({
    id: `m${i}`,
    clusterId: i < 3 ? 'c1' : (i >= 6 && i <= 8 ? 'c2' : undefined)
  }));
  const ctrl = new DeckOrganizerController();

  // 起手在左侧局部态
  let frame = ctrl.begin(items, 'm0', 390, 640, 160, 180, 1000);
  assert.equal(frame.zone, 'local');
  assert.equal(frame.zoom, 1);

  // 向右拉到全局区（x = 345），推进若干帧完成缩小
  for (let t = 1; t <= 12; t++) {
    frame = ctrl.move(345, 420, 1000 + t * 16, 0.35);
  }
  assert.equal(frame.zone, 'global');
  assert.ok(frame.zoom < 0.15);
  assert.equal(frame.intent.kind, 'cancel');
  for (let t = 0; t < 8; t++) frame = ctrl.tick(1280 + t * 16, 0.35);
  assert.equal(frame.tether.visible, true);
  const aimedAnchor = frame.anchorIndex;
  assert.ok(aimedAnchor > 6, '在右侧下移后应瞄准中后段卡片');

  // 横向往左推回卡堆（夹带轻微竖直手抖 +12vp），验证锚点锁定不大幅漂移
  frame = ctrl.move(260, 426, 1220, 0.35);
  frame = ctrl.move(225, 432, 1240, 0.35);
  assert.ok(Math.abs(frame.anchorIndex - aimedAnchor) < 0.6, '横移放大时锚点应保持稳定');

  // 完全推入局部区（x = 150）
  for (let t = 1; t <= 12; t++) {
    frame = ctrl.move(150, 432, 1260 + t * 16, 0.35);
  }
  assert.equal(frame.zone, 'local');
  assert.ok(frame.zoom > 0.95);

  // 移动到一张展开卡片的上边缘（排序夹层插纸态）
  const targetCard = frame.cards.find(c => c.visible && c.visibleHeight >= 60);
  assert.ok(targetCard);
  frame = ctrl.move(150, targetCard.top + 8, 1600, 0.5);
  frame = ctrl.tick(1616, 0.5);
  assert.equal(frame.intent.kind, 'reorder');
  assert.equal(frame.drag.isSlipped, true);
  assert.equal(frame.drag.zIndex, frame.intent.insertIndex * 10 + 5, '插纸浮卡 zIndex 应精准夹在前后卡之间');
  const pocketFront = frame.cards.find(c => c.isPocketFront);
  assert.ok(pocketFront && pocketFront.tiltDeg > ORGANIZER_LOCAL_TILT_DEG, '下方前卡应原地微掀开口');

  // 移到目标卡正中部并悬停超过 ORGANIZER_DWELL_MS（260ms），应切换为贴面成簇态
  const midY = targetCard.baseTop + targetCard.visibleHeight * 0.5;
  frame = ctrl.move(150, midY, 1700, 0.5);
  frame = ctrl.tick(1700 + ORGANIZER_DWELL_MS + 20, 0.5);
  assert.equal(frame.intent.kind, 'cluster');
  assert.equal(frame.intent.targetId, targetCard.id);
  assert.equal(frame.drag.zIndex, 999, '贴面成簇时浮卡应浮回最顶层');
  assert.equal(frame.cards[targetCard.index].isClusterTarget, true);
});
