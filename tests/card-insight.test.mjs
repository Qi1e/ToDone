import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { loadPortableEts } from '../scripts/load-portable-ets.mjs';

const bundle = await loadPortableEts();
after(() => bundle.close());

const { ModuleType } = bundle.modules['model/Types'];
const { TimelineRepeat } = bundle.modules['contracts/TimelineService'];
const { MatterState } = bundle.modules['domain/MatterState'];
const { buildCardInsight, exactRepeatLabel, relativeTimeLabel } = bundle.modules['domain/CardInsight'];

// 固定本地时间：2026-12-10 周四 15:35:00
const NOW = new Date(2026, 11, 10, 15, 35, 0, 0).getTime();
const DAY_MS = 86400000;

function ts(year, month, day, hour = 0, min = 0) {
  return new Date(year, month - 1, day, hour, min, 0, 0).getTime();
}

function emptyState() {
  return {
    matters: [],
    clusters: [],
    tags: [
      { id: 'tag-study', name: '学习', color: '#7A5EA8' },
      { id: 'tag-work', name: '工作', color: '#3B5F86' }
    ],
    eventRecords: [],
    counterEntries: [],
    checklistItems: [],
    singleCardMatterId: '',
    summaryCardMatterIds: [],
    cardFormIds: []
  };
}

function makeMatter(id, title, modules = [], extra = {}) {
  const createdAt = extra.createdAt ?? ts(2026, 12, 1, 9, 0);
  return {
    id,
    title,
    description: extra.description,
    tagId: extra.tagId,
    createdAt,
    updatedAt: createdAt,
    archived: false,
    orderIndex: extra.orderIndex ?? 0,
    clusterId: extra.clusterId,
    enabledModules: modules.map((m, idx) => ({
      id: `${id}-mod-${idx}`,
      matterId: id,
      moduleType: m.type,
      configJson: JSON.stringify(m.config),
      createdAt: m.createdAt ?? createdAt,
      updatedAt: m.createdAt ?? createdAt
    }))
  };
}

test('截止时间：剩余 5 天 / 2 天 / 当天小时与分钟 / 逾期 / 消耗条，且不展示独立地点字段', () => {
  const app = emptyState();
  const m5 = makeMatter('m5', '远期任务', [{
    type: ModuleType.Deadline,
    config: { span: 'point', dayCountMode: 'countdown', timestamp: ts(2026, 12, 15, 18, 0), hasTime: true, location: '3 号教学楼' }
  }], { createdAt: ts(2026, 12, 5, 18, 0) });
  const m2 = makeMatter('m2', '六级考试', [{
    type: ModuleType.Deadline,
    config: {
      span: 'point', dayCountMode: 'countdown', timestamp: ts(2026, 12, 12, 9, 0), hasTime: true,
      reminderMinutes: 1440, location: '3 号教学楼'
    }
  }], { createdAt: ts(2026, 11, 20, 9, 0) });
  const mTodayHr = makeMatter('mhr', '交房租', [{
    type: ModuleType.Deadline,
    config: {
      span: 'point', dayCountMode: 'countdown', timestamp: ts(2026, 12, 10, 18, 0), hasTime: true,
      reminderMinutes: 60, repeat: TimelineRepeat.Monthly
    }
  }], { createdAt: ts(2026, 11, 10, 18, 0) });
  const mTodayMin = makeMatter('mmin', '发邮件', [{
    type: ModuleType.Deadline,
    config: { span: 'point', dayCountMode: 'countdown', timestamp: ts(2026, 12, 10, 15, 55), hasTime: true }
  }]);
  const mOverdue = makeMatter('mov', '逾期作业', [{
    type: ModuleType.Deadline,
    config: { span: 'point', dayCountMode: 'countdown', timestamp: ts(2026, 12, 7, 12, 0), hasTime: true }
  }]);
  const mAllDayToday = makeMatter('madt', '今日全天截止', [{
    type: ModuleType.Deadline,
    config: { mode: 'deadline', timestamp: ts(2026, 12, 10, 0, 0), hasTime: false }
  }]);
  app.matters.push(m5, m2, mTodayHr, mTodayMin, mOverdue, mAllDayToday);
  const state = new MatterState(app);

  const b5 = buildCardInsight(state, m5, NOW).blocks[0];
  assert.equal(b5.kind, 'deadline');
  assert.equal(b5.value, '5');
  assert.equal(b5.unit, '天');
  assert.equal(b5.tone, 'normal');
  assert.ok(b5.ratio > 0 && b5.ratio < 1);
  // 独立地点不出现
  assert.equal(b5.subTexts.some(t => t.includes('3 号教学楼')), false);

  const b2 = buildCardInsight(state, m2, NOW).blocks[0];
  assert.equal(b2.value, '2');
  assert.equal(b2.tone, 'near');
  assert.equal(b2.subTexts.includes('前 1 天'), true);
  assert.equal(b2.subGlyphs.includes('bell'), true);
  assert.equal(b2.subTexts.some(t => t.includes('3 号教学楼')), false);

  const bHr = buildCardInsight(state, mTodayHr, NOW).blocks[0];
  assert.equal(bHr.value, '2');
  assert.equal(bHr.unit, '小时');
  assert.equal(bHr.caption, '今天截止');
  assert.equal(bHr.tone, 'urgent');
  assert.equal(bHr.subTexts.includes('每月 10 日'), true);
  assert.equal(bHr.subTexts.includes('前 1 小时'), true);

  const bMin = buildCardInsight(state, mTodayMin, NOW).blocks[0];
  assert.equal(bMin.value, '20');
  assert.equal(bMin.unit, '分钟');
  assert.equal(bMin.tone, 'urgent');

  const bOv = buildCardInsight(state, mOverdue, NOW).blocks[0];
  assert.equal(bOv.value, '3');
  assert.equal(bOv.caption, '已逾期');
  assert.equal(bOv.tone, 'urgent');
  assert.equal(bOv.ratio, 1);

  const bAdt = buildCardInsight(state, mAllDayToday, NOW).blocks[0];
  assert.equal(bAdt.value, '今天');
  assert.equal(bAdt.tone, 'urgent');
});

test('全天倒数带消耗条、正数日沿用 0 起算及里程碑、纯全天无倒数', () => {
  const app = emptyState();
  const mCountdown = makeMatter('mc', '测试2', [{
    type: ModuleType.Deadline,
    config: { span: 'all_day', dayCountMode: 'countdown', timestamp: ts(2026, 12, 31, 0, 0), hasTime: false }
  }], { createdAt: ts(2026, 12, 1, 0, 0) });
  const mElapsed = makeMatter('me', '在一起', [{
    type: ModuleType.Deadline,
    config: { span: 'all_day', dayCountMode: 'elapsed', timestamp: ts(2026, 9, 20, 0, 0), hasTime: false }
  }]);
  const mElapsedZero = makeMatter('me0', '今天开始', [{
    type: ModuleType.Deadline,
    config: { span: 'all_day', dayCountMode: 'elapsed', timestamp: ts(2026, 12, 10, 0, 0), hasTime: false }
  }]);
  const mElapsedYear = makeMatter('mey', '接近一年', [{
    type: ModuleType.Deadline,
    config: { span: 'all_day', dayCountMode: 'elapsed', timestamp: ts(2026, 1, 20, 0, 0), hasTime: false }
  }]);
  const mPlain = makeMatter('mp', '团队团建', [{
    type: ModuleType.Deadline,
    config: { span: 'all_day', dayCountMode: 'none', timestamp: ts(2026, 12, 11, 0, 0), hasTime: false }
  }]);
  app.matters.push(mCountdown, mElapsed, mElapsedZero, mElapsedYear, mPlain);
  const state = new MatterState(app);

  const bc = buildCardInsight(state, mCountdown, NOW).blocks[0];
  assert.equal(bc.kind, 'countdown');
  assert.equal(bc.value, '21');
  assert.equal(bc.unit, '天');
  assert.ok(bc.ratio > 0.25 && bc.ratio < 0.4);
  assert.ok(bc.subTexts[0].startsWith('已过 '));

  const be = buildCardInsight(state, mElapsed, NOW).blocks[0];
  assert.equal(be.kind, 'elapsed');
  assert.equal(be.value, '81');
  assert.equal(be.caption, '已过');
  assert.equal(be.markRatio, 0.5);
  assert.ok(Math.abs(be.ratio - 0.81) < 0.01);
  assert.ok(be.subTexts[0].includes('距 100 天还有 19 天'));

  const be0 = buildCardInsight(state, mElapsedZero, NOW).blocks[0];
  assert.equal(be0.value, '0');
  assert.equal(be0.caption, '已过');

  const bey = buildCardInsight(state, mElapsedYear, NOW).blocks[0];
  assert.ok(bey.subTexts[0].includes('距满 1 年还有'));

  const bp = buildCardInsight(state, mPlain, NOW).blocks[0];
  assert.equal(bp.kind, 'all_day');
  assert.equal(bp.value, '明天');
  assert.equal(bp.ratio, -1);
});

test('时间段日程：今天未开始 / 进行中 / 已结束 / 跨日截断 / 重复下一次 / 叠加倒数', () => {
  const app = emptyState();
  const mUpcoming = makeMatter('ru', 'test', [
    {
      type: ModuleType.Deadline,
      config: {
        span: 'range', dayCountMode: 'none',
        timestamp: ts(2026, 12, 10, 16, 0), endAt: ts(2026, 12, 10, 17, 0),
        hasTime: true, repeat: TimelineRepeat.Weekly
      }
    },
    { type: ModuleType.Tag, config: { tagId: 'tag-study' } }
  ], { tagId: 'tag-study' });
  const mActive = makeMatter('ra', '开会中', [{
    type: ModuleType.Deadline,
    config: { span: 'range', dayCountMode: 'none', timestamp: ts(2026, 12, 10, 15, 0), endAt: ts(2026, 12, 10, 16, 30), hasTime: true }
  }]);
  const mEnded = makeMatter('re', '晨会', [{
    type: ModuleType.Deadline,
    config: { span: 'range', dayCountMode: 'none', timestamp: ts(2026, 12, 10, 9, 0), endAt: ts(2026, 12, 10, 10, 0), hasTime: true }
  }]);
  const mFuture = makeMatter('rf', '下周分享', [{
    type: ModuleType.Deadline,
    config: { span: 'range', dayCountMode: 'countdown', timestamp: ts(2026, 12, 15, 14, 0), endAt: ts(2026, 12, 15, 15, 30), hasTime: true }
  }]);
  const mCross = makeMatter('rc', '值班', [{
    type: ModuleType.Deadline,
    config: { span: 'range', dayCountMode: 'none', timestamp: ts(2026, 12, 10, 22, 0), endAt: ts(2026, 12, 11, 2, 0), hasTime: true }
  }]);
  app.matters.push(mUpcoming, mActive, mEnded, mFuture, mCross);
  const state = new MatterState(app);

  const bu = buildCardInsight(state, mUpcoming, NOW).blocks[0];
  assert.equal(bu.kind, 'range');
  assert.equal(bu.value, '16:00');
  assert.equal(bu.caption, '25 分后开始');
  assert.equal(bu.rangeColor, '#7A5EA8');
  assert.ok(bu.markRatio > 0.6 && bu.markRatio < 0.7);
  assert.equal(bu.subTexts.includes('每周四'), true);
  assert.equal(bu.subTexts.includes('下次 12/17 周四'), true);

  const ba = buildCardInsight(state, mActive, NOW).blocks[0];
  assert.equal(ba.caption, '进行中');
  assert.equal(ba.tone, 'near');

  const be = buildCardInsight(state, mEnded, NOW).blocks[0];
  assert.equal(be.caption, '已结束');
  assert.equal(be.tone, 'muted');

  const bf = buildCardInsight(state, mFuture, NOW).blocks[0];
  assert.equal(bf.caption, '12/15 周二');
  assert.equal(bf.markRatio, -1);
  assert.equal(bf.subTexts.includes('剩余 5 天'), true);

  const bc = buildCardInsight(state, mCross, NOW).blocks[0];
  assert.ok(bc.line.includes('次日 02:00'));
  assert.equal(bc.rangeEnd, 1);
});

test('计数与记录三形态：每日打卡（含最长连续）、按周 7 天柱状图（含日均与空态）、带短备注计次与旧记录走 14 天刻度', () => {
  const app = emptyState();
  const mDaily = makeMatter('cd', '健身', [{
    type: ModuleType.Counter, config: { mode: 'daily_once', unit: '天' }
  }]);
  // 过去连续 5 天（12/5..12/9），今天 12/10 未打卡；更早还有一段连续 7 天（11/20..11/26）
  for (let d = 5; d <= 9; d++) {
    app.counterEntries.push({ id: `d-${d}`, matterId: 'cd', value: 1, timestamp: ts(2026, 12, d, 19, 0) });
  }
  for (let d = 20; d <= 26; d++) {
    app.counterEntries.push({ id: `old-${d}`, matterId: 'cd', value: 1, timestamp: ts(2026, 11, d, 19, 0) });
  }

  const mDrink = makeMatter('ct', '喝水', [{
    type: ModuleType.Counter, config: { mode: 'amount', unit: '杯', initialValue: 50 }
  }], { createdAt: ts(2026, 11, 1, 8, 0) });
  // 最近 7 天（12/4..12/10）分别 6,7,5,8,6,7,3
  const vals = [6, 7, 5, 8, 6, 7, 3];
  vals.forEach((v, i) => {
    app.counterEntries.push({
      id: `dr-${i}`, matterId: 'ct', value: v,
      timestamp: i === 6 ? ts(2026, 12, 10, 14, 30) : ts(2026, 12, 4 + i, 12, 0)
    });
  });

  const mEmptyDrink = makeMatter('ct0', '空喝水', [{
    type: ModuleType.Counter, config: { mode: 'amount', unit: '杯' }
  }], { createdAt: ts(2026, 12, 10, 10, 0) });

  const mRunNote = makeMatter('cr', '跑步', [{
    type: ModuleType.Counter, config: { mode: 'tally', unit: '次' }
  }]);
  app.counterEntries.push({
    id: 'run-1', matterId: 'cr', value: 1, timestamp: ts(2026, 12, 9, 21, 30), note: "5 km，配速 6'10"
  });

  const mLegacyEv = makeMatter('ev', '旧记录', [{
    type: ModuleType.EventRecord, config: {}
  }]);

  app.matters.push(mDaily, mDrink, mEmptyDrink, mRunNote, mLegacyEv);
  const state = new MatterState(app);

  const bd = buildCardInsight(state, mDaily, NOW).blocks[0];
  assert.equal(bd.kind, 'daily');
  assert.equal(bd.value, '5');
  assert.equal(bd.series.length, 14);
  assert.equal(bd.series[13], 0);
  assert.equal(bd.series[12], 1);
  assert.equal(bd.lineHighlight, '未打卡');
  assert.equal(bd.subTexts.includes('最近 14 天完成 5 天'), true);
  assert.equal(bd.subTexts.includes('最长连续 7 天'), true);

  const bt = buildCardInsight(state, mDrink, NOW).blocks[0];
  assert.equal(bt.kind, 'tally');
  assert.equal(bt.value, '3');
  assert.equal(bt.unit, '杯');
  assert.deepEqual(bt.series, vals);
  assert.equal(bt.seriesLabels[6], '四');
  assert.equal(bt.subTexts.includes('累计 92 杯'), true);
  assert.equal(bt.subTexts.includes('日均 6'), true);
  assert.equal(bt.subTexts.includes('上次 1 小时前'), true);

  const bt0 = buildCardInsight(state, mEmptyDrink, NOW).blocks[0];
  assert.equal(bt0.kind, 'tally');
  assert.equal(bt0.value, '0');
  assert.equal(bt0.subTexts.includes('最近 7 天暂无记录'), true);

  const br = buildCardInsight(state, mRunNote, NOW).blocks[0];
  assert.equal(br.kind, 'record');
  assert.equal(br.value, '昨天');
  assert.equal(br.caption, '21:30 记录');
  assert.equal(br.line, "“5 km，配速 6'10”");
  assert.equal(br.series.length, 14);

  const bev = buildCardInsight(state, mLegacyEv, NOW).blocks[0];
  assert.equal(bev.kind, 'record');
  assert.equal(bev.value, '—');
  assert.equal(bev.line, '还没有记录');
  assert.equal(bev.tone, 'muted');

  // 相对时间各分支
  assert.equal(relativeTimeLabel(NOW - 20000, NOW), '刚刚');
  assert.equal(relativeTimeLabel(NOW - 15 * 60000, NOW), '15 分钟前');
  assert.equal(relativeTimeLabel(NOW - 3 * 3600000, NOW), '3 小时前');
  assert.equal(relativeTimeLabel(NOW - DAY_MS, NOW), '昨天');
  assert.equal(relativeTimeLabel(NOW - 4 * DAY_MS, NOW), '4 天前');
  assert.equal(relativeTimeLabel(ts(2026, 11, 20, 10, 0), NOW), '11月20日');
  assert.equal(exactRepeatLabel(TimelineRepeat.Weekly, ts(2026, 12, 10, 16, 0)), '每周四');
});

test('列表：仅统计可勾选文字项、关联项独立无复选框、明确剩余文案、1块3行/2块2行与反向关联', () => {
  const app = emptyState();
  const noteTarget = makeMatter('target-note', '读书笔记', [{
    type: ModuleType.Note, config: { text: '摘抄与想法\n\n第二段', attachments: [{ id: 'a1', name: 'a.jpg', kind: 'image', source: 'x' }] }
  }]);
  const bookList = makeMatter('books', '书单', [{ type: ModuleType.Checklist, config: {} }]);
  app.checklistItems.push(
    { id: 'b1', matterId: 'books', title: '《百年孤独》', completed: false, entryType: 'text', orderIndex: 0, createdAt: NOW, updatedAt: NOW },
    { id: 'b2', matterId: 'books', title: '旧标题', completed: false, entryType: 'matter_ref', targetMatterId: 'target-note', orderIndex: 1, createdAt: NOW, updatedAt: NOW },
    { id: 'b3', matterId: 'books', title: '《三体》', completed: true, entryType: 'text', orderIndex: 2, createdAt: NOW, updatedAt: NOW }
  );

  const exam = makeMatter('exam', '六级考试', [
    { type: ModuleType.Deadline, config: { span: 'point', dayCountMode: 'countdown', timestamp: ts(2026, 12, 12, 9, 0), hasTime: true } },
    { type: ModuleType.Checklist, config: {} }
  ]);
  app.checklistItems.push(
    { id: 'e1', matterId: 'exam', title: '听力真题', completed: false, entryType: 'text', orderIndex: 0, createdAt: NOW, updatedAt: NOW },
    { id: 'e2', matterId: 'exam', title: '作文模板', completed: false, entryType: 'text', orderIndex: 1, createdAt: NOW, updatedAt: NOW },
    { id: 'e3', matterId: 'exam', title: '打印准考证', completed: false, entryType: 'text', orderIndex: 2, createdAt: NOW, updatedAt: NOW },
    { id: 'e4', matterId: 'exam', title: '买 2B 铅笔', completed: true, entryType: 'text', orderIndex: 3, createdAt: NOW, updatedAt: NOW }
  );

  app.matters.push(noteTarget, bookList, exam);
  const state = new MatterState(app);

  // 书单：2 条文字项（1 已完成）+ 1 条引用项，进度应为 1/2（与 listSummaryText 一致），引用项 isLink=true
  const bBooks = buildCardInsight(state, bookList, NOW).blocks[0];
  assert.equal(bBooks.kind, 'list');
  assert.equal(bBooks.done, 1);
  assert.equal(bBooks.total, 2);
  assert.equal(bBooks.value, '1');
  assert.equal(bBooks.unit, '/2');
  assert.equal(bBooks.rows.length, 3);
  assert.equal(bBooks.rows[0].title, '《百年孤独》');
  assert.equal(bBooks.rows[1].isLink, true);
  assert.equal(bBooks.rows[1].title, '读书笔记');
  assert.equal(bBooks.rows[2].completed, true);

  // 读书笔记：显示附件数和反向关联「被「书单」关联」
  const bNote = buildCardInsight(state, noteTarget, NOW).blocks[0];
  assert.equal(bNote.kind, 'note');
  assert.equal(bNote.text, '摘抄与想法\n第二段');
  assert.equal(bNote.subTexts.includes('1 个附件'), true);
  assert.equal(bNote.subTexts.includes('被「书单」关联'), true);

  // 六级考试（2 块卡）：列表展示 2 条未完成，剩余 1 条用明确文案「还有 1 项未完成」
  const bExamList = buildCardInsight(state, exam, NOW).blocks[1];
  assert.equal(bExamList.rows.length, 2);
  assert.equal(bExamList.more, 1);
  assert.equal(bExamList.moreLabel, '还有 1 项未完成');
});

test('语义优先级选块、脚注合并、Counter+EventRecord/Progress 合并、说明与备注去重', () => {
  const app = emptyState();
  // 刻意按 备注 -> 列表 -> 计数 -> 时间 的逆序存放 enabledModules
  const multi = makeMatter('multi', '全能事项', [
    { type: ModuleType.Note, config: { text: '带身份证和准考证' } },
    { type: ModuleType.Checklist, config: {} },
    { type: ModuleType.Counter, config: { mode: 'tally', unit: '次' } },
    { type: ModuleType.EventRecord, config: {} },
    { type: ModuleType.Progress, config: { mode: 'manual_percent', percent: 40 } },
    { type: ModuleType.Deadline, config: { span: 'point', dayCountMode: 'countdown', timestamp: ts(2026, 12, 14, 10, 0), hasTime: true } }
  ]);
  app.checklistItems.push(
    { id: 'c1', matterId: 'multi', title: '复习', completed: false, entryType: 'text', orderIndex: 0, createdAt: NOW, updatedAt: NOW }
  );

  // 备注与说明相同：去重不出块，摘要也不重复
  const dupNote = makeMatter('dup', '重复测试', [
    { type: ModuleType.Note, config: { text: '  同样的内容  ' } }
  ], { description: '同样的内容' });

  // 空列表不出块，进脚注
  const emptyList = makeMatter('el', '空列表事项', [
    { type: ModuleType.Checklist, config: {} }
  ]);

  app.matters.push(multi, dupNote, emptyList);
  const state = new MatterState(app);

  const resMulti = buildCardInsight(state, multi, NOW);
  assert.equal(resMulti.blocks.length, 2);
  assert.equal(resMulti.blocks[0].kind, 'deadline');
  assert.equal(resMulti.blocks[1].kind, 'tally');
  assert.equal(resMulti.blocks[1].ratio, 0.4);
  assert.equal(resMulti.blocks[1].subTexts.includes('进度 40%'), true);
  assert.ok(resMulti.footnote.includes('0 / 1'));
  assert.ok(resMulti.footnote.includes('备注：带身份证和准考证'));

  const resDup = buildCardInsight(state, dupNote, NOW);
  assert.equal(resDup.blocks.length, 0);
  assert.equal(state.cardCompactSummary(dupNote, NOW), '未启用信息');

  const resEmpty = buildCardInsight(state, emptyList, NOW);
  assert.equal(resEmpty.blocks.length, 0);
  assert.equal(resEmpty.footnote, '列表');
});
