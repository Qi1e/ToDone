import {
  dateSummary,
  daysUntil,
  effectiveDayCountMode,
  effectiveSpan,
  formatClock,
  isSameLocalDay
} from '../common/DateFormat';
import { TimelineBlock, TimelineRepeat } from '../contracts/TimelineService';
import {
  ChecklistItem,
  CounterEntry,
  DeadlineConfig,
  EventRecordEntry,
  Matter,
  ModuleInstance,
  ModuleType
} from '../model/Types';
import { MatterState } from './MatterState';
import { localDayStart } from './TimelineLayout';
import { timelineOccurrences } from './TimelineRecurrence';

export type InsightTone = 'normal' | 'near' | 'urgent' | 'done' | 'muted';
export type InsightKind = 'deadline' | 'countdown' | 'elapsed' | 'range' | 'all_day' |
  'daily' | 'tally' | 'record' | 'list' | 'note';
export type InsightGlyph = '' | 'bell' | 'repeat' | 'clip' | 'link';

export interface InsightRow {
  title: string;
  completed: boolean;
  isLink: boolean;
}

export interface InsightBlock {
  kind: InsightKind;
  value: string;
  unit: string;
  caption: string;
  line: string;
  lineHighlight: string;
  subTexts: string[];
  subGlyphs: InsightGlyph[];
  tone: InsightTone;
  ratio: number;
  markRatio: number;
  rangeStart: number;
  rangeEnd: number;
  rangeColor: string;
  series: number[];
  seriesLabels: string[];
  rows: InsightRow[];
  done: number;
  total: number;
  more: number;
  moreLabel: string;
  text: string;
}

export interface CardInsight {
  blocks: InsightBlock[];
  footnote: string;
  blockFootnotes: string[];
}

export interface EstimatedBlockHeights {
  block1: number;
  block2: number;
  footnote: number;
}

interface CandidateEntry {
  block: InsightBlock;
  footnote: string;
}

const WEEKDAYS_CN: string[] = ['日', '一', '二', '三', '四', '五', '六'];
const MILESTONES: number[] = [100, 200, 300, 365, 500, 730, 1000];
const DAY_MS: number = 86400000;

function createBlock(kind: InsightKind): InsightBlock {
  return {
    kind,
    value: '',
    unit: '',
    caption: '',
    line: '',
    lineHighlight: '',
    subTexts: [],
    subGlyphs: [],
    tone: 'normal',
    ratio: -1,
    markRatio: -1,
    rangeStart: -1,
    rangeEnd: -1,
    rangeColor: '',
    series: [],
    seriesLabels: [],
    rows: [],
    done: 0,
    total: 0,
    more: 0,
    moreLabel: '',
    text: ''
  };
}

function appendSub(block: InsightBlock, text: string, glyph: InsightGlyph = ''): void {
  const clean = text.trim();
  if (clean.length === 0) return;
  block.subTexts.push(clean);
  block.subGlyphs.push(glyph);
}

function weekdayChar(timestamp: number): string {
  return WEEKDAYS_CN[new Date(timestamp).getDay()] ?? '一';
}

function formatMonthDayWeekday(timestamp: number): string {
  const d = new Date(timestamp);
  return `${d.getMonth() + 1}月${d.getDate()}日 周${weekdayChar(timestamp)}`;
}

function formatShortMonthDayWeekday(timestamp: number): string {
  const d = new Date(timestamp);
  return `${d.getMonth() + 1}/${d.getDate()} 周${weekdayChar(timestamp)}`;
}

function formatMonthDay(timestamp: number): string {
  const d = new Date(timestamp);
  return `${d.getMonth() + 1}月${d.getDate()}日`;
}

function formatFullDateWeekday(timestamp: number): string {
  const d = new Date(timestamp);
  return `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日 周${weekdayChar(timestamp)}`;
}

function shiftDays(timestamp: number, days: number): number {
  const d = new Date(timestamp);
  d.setDate(d.getDate() + days);
  return d.getTime();
}

export function exactRepeatLabel(repeat: TimelineRepeat | undefined, anchorTimestamp: number): string {
  if (!repeat || repeat === TimelineRepeat.None) return '';
  if (repeat === TimelineRepeat.Daily) return '每天';
  if (repeat === TimelineRepeat.Weekdays) return '每个工作日';
  if (repeat === TimelineRepeat.Weekly) return `每周${weekdayChar(anchorTimestamp)}`;
  if (repeat === TimelineRepeat.Monthly) return `每月 ${new Date(anchorTimestamp).getDate()} 日`;
  return '';
}

function reminderShortLabel(minutes: number | undefined): string {
  if (minutes === undefined || minutes < 0) return '';
  if (minutes === 0) return '准时提醒';
  if (minutes < 60) return `前 ${minutes} 分钟`;
  if (minutes < 1440) return `前 ${Math.round(minutes / 60)} 小时`;
  return `前 ${Math.round(minutes / 1440)} 天`;
}

export function relativeTimeLabel(timestamp: number, now: number): string {
  const diffMs = Math.max(0, now - timestamp);
  const diffMin = Math.floor(diffMs / 60000);
  if (diffMin < 1) return '刚刚';
  if (diffMin < 60) return `${diffMin} 分钟前`;
  const days = -daysUntil(timestamp, now);
  if (days <= 0) {
    const hours = Math.max(1, Math.floor(diffMin / 60));
    return `${hours} 小时前`;
  }
  if (days === 1) return '昨天';
  if (days < 7) return `${days} 天前`;
  return formatMonthDay(timestamp);
}

function formatDurationLabel(startAt: number, endAt: number): string {
  const totalMin = Math.max(1, Math.round((endAt - startAt) / 60000));
  const hours = Math.floor(totalMin / 60);
  const mins = totalMin % 60;
  if (hours > 0 && mins > 0) return `${hours} 小时 ${mins} 分`;
  if (hours > 0) return `${hours} 小时`;
  return `${mins} 分钟`;
}

function formatCompactNumber(value: number): string {
  if (!Number.isFinite(value)) return '0';
  const rounded = Math.round(value * 10) / 10;
  if (Math.abs(rounded - Math.round(rounded)) < 0.001) {
    return String(Math.round(rounded));
  }
  return rounded.toFixed(1);
}

function truncateText(text: string, maxLen: number): string {
  if (text.length <= maxLen) return text;
  return text.slice(0, maxLen) + '…';
}

function nextMilestone(days: number): number {
  for (let i = 0; i < MILESTONES.length; i++) {
    if (MILESTONES[i] > days) return MILESTONES[i];
  }
  const years = Math.floor(days / 365) + 1;
  return years * 365;
}

function findModule(matter: Matter, type: ModuleType): ModuleInstance | undefined {
  return matter.enabledModules.find((m: ModuleInstance) => m.moduleType === type);
}

function selectRangeOccurrence(block: TimelineBlock, now: number): TimelineBlock {
  const todayStart = localDayStart(now);
  const tomorrowStart = localDayStart(now, 1);

  const todayList = timelineOccurrences([block], todayStart, tomorrowStart)
    .sort((a: TimelineBlock, b: TimelineBlock) => a.startAt - b.startAt);
  if (todayList.length > 0) {
    // 若今天有多个实例，优先选正在进行或即将开始的，否则取最后一个
    for (let i = 0; i < todayList.length; i++) {
      if (todayList[i].endAt > now) return todayList[i];
    }
    return todayList[todayList.length - 1];
  }

  const futureWindowEnd = localDayStart(tomorrowStart, 366);
  const futureList = timelineOccurrences([block], tomorrowStart, futureWindowEnd)
    .sort((a: TimelineBlock, b: TimelineBlock) => a.startAt - b.startAt);
  if (futureList.length > 0) {
    return futureList[0];
  }

  const pastWindowStart = localDayStart(todayStart, -366);
  const pastList = timelineOccurrences([block], pastWindowStart, todayStart)
    .sort((a: TimelineBlock, b: TimelineBlock) => b.startAt - a.startAt);
  if (pastList.length > 0) {
    return pastList[0];
  }
  return block;
}

function findNextRangeOccurrenceAfter(block: TimelineBlock, afterDayStart: number): TimelineBlock | undefined {
  const limit = localDayStart(afterDayStart, 366);
  const items = timelineOccurrences([block], afterDayStart, limit)
    .sort((a: TimelineBlock, b: TimelineBlock) => a.startAt - b.startAt);
  return items.length > 0 ? items[0] : undefined;
}

function buildRangeBlock(state: MatterState, matter: Matter, deadline: DeadlineConfig, now: number): InsightBlock {
  const block = createBlock('range');
  const todayStart = localDayStart(now);
  const tomorrowStart = localDayStart(now, 1);
  const timelineBlock = state.timelineBlockFor(matter);
  const occ: TimelineBlock = timelineBlock
    ? selectRangeOccurrence(timelineBlock, now)
    : {
      id: matter.id,
      title: matter.title,
      startAt: deadline.timestamp,
      endAt: deadline.endAt ?? (deadline.timestamp + 3600000),
      note: '',
      repeat: deadline.repeat
    };

  const isOnToday = isSameLocalDay(occ.startAt, now) || (occ.startAt < todayStart && occ.endAt > todayStart);
  block.value = formatClock(occ.startAt);

  if (isOnToday) {
    if (now < occ.startAt) {
      const diffMin = Math.max(1, Math.round((occ.startAt - now) / 60000));
      block.caption = diffMin < 60
        ? `${diffMin} 分后开始`
        : `${Math.floor(diffMin / 60)} 小时后开始`;
      block.tone = diffMin <= 60 ? 'urgent' : 'normal';
    } else if (now < occ.endAt) {
      block.caption = '进行中';
      block.tone = 'near';
    } else {
      block.caption = '已结束';
      block.tone = 'muted';
    }
  } else {
    block.caption = formatShortMonthDayWeekday(occ.startAt);
    block.tone = occ.endAt < now ? 'muted' : 'normal';
  }

  const sameDay = isSameLocalDay(occ.startAt, occ.endAt);
  const endClock = sameDay ? formatClock(occ.endAt) : `次日 ${formatClock(occ.endAt)}`;
  block.line = `${formatClock(occ.startAt)}–${endClock} · ${formatDurationLabel(occ.startAt, occ.endAt)}`;

  const axisDayStart = isOnToday ? todayStart : localDayStart(occ.startAt);
  const axisDayEnd = localDayStart(axisDayStart, 1);
  const dayLen = Math.max(1, axisDayEnd - axisDayStart);
  const rawStart = Math.max(0, Math.min(1, (occ.startAt - axisDayStart) / dayLen));
  const rawEnd = Math.max(0, Math.min(1, (occ.endAt - axisDayStart) / dayLen));
  block.rangeStart = rawStart;
  block.rangeEnd = Math.min(1, Math.max(rawStart + 0.03, rawEnd));
  block.markRatio = isOnToday ? Math.max(0, Math.min(1, (now - todayStart) / dayLen)) : -1;
  block.rangeColor = state.matterTag(matter)?.color ?? '';

  const dayMode = effectiveDayCountMode(deadline);
  const anchorDays = daysUntil(deadline.timestamp, now);
  if (dayMode === 'countdown') {
    const countText = anchorDays === 0 ? '目标就在今天' : (anchorDays > 0 ? `剩余 ${anchorDays} 天` : `已过 ${-anchorDays} 天`);
    appendSub(block, countText);
  } else if (dayMode === 'elapsed') {
    appendSub(block, `已过 ${Math.max(0, -anchorDays)} 天`);
  }

  const repeatText = exactRepeatLabel(deadline.repeat, deadline.timestamp);
  if (repeatText.length > 0) {
    appendSub(block, repeatText, 'repeat');
    if (isOnToday && timelineBlock) {
      const nextOcc = findNextRangeOccurrenceAfter(timelineBlock, tomorrowStart);
      if (nextOcc) {
        appendSub(block, `下次 ${formatShortMonthDayWeekday(nextOcc.startAt)}`);
      }
    }
  }

  const remText = reminderShortLabel(deadline.reminderMinutes);
  if (remText.length > 0) {
    appendSub(block, remText, 'bell');
  }
  return block;
}

function buildElapsedBlock(deadline: DeadlineConfig, now: number): InsightBlock {
  const block = createBlock('elapsed');
  // 沿用现有 0 起算口径（起始当天已过 0 天）
  const days = Math.max(0, -daysUntil(deadline.timestamp, now));
  block.value = String(days);
  block.unit = '天';
  block.caption = '已过';
  block.tone = 'normal';
  block.line = `${formatFullDateWeekday(deadline.timestamp)} 起`;

  const target = nextMilestone(days);
  block.ratio = Math.max(0, Math.min(1, days / target));
  block.markRatio = 0.5;
  const remain = target - days;
  const targetDate = shiftDays(localDayStart(deadline.timestamp), target);
  if (target % 365 === 0) {
    const years = Math.round(target / 365);
    appendSub(block, `距满 ${years} 年还有 ${remain} 天（${formatMonthDay(targetDate)}）`);
  } else {
    appendSub(block, `距 ${target} 天还有 ${remain} 天（${formatMonthDay(targetDate)}）`);
  }

  const remText = reminderShortLabel(deadline.reminderMinutes);
  if (remText.length > 0) appendSub(block, remText, 'bell');
  const repeatText = exactRepeatLabel(deadline.repeat, deadline.timestamp);
  if (repeatText.length > 0) appendSub(block, repeatText, 'repeat');
  return block;
}

function buildAllDayPlainBlock(deadline: DeadlineConfig, now: number): InsightBlock {
  const block = createBlock('all_day');
  const days = daysUntil(deadline.timestamp, now);
  if (days === 0) {
    block.value = '今天';
    block.caption = '全天';
    block.tone = 'near';
  } else if (days === 1) {
    block.value = '明天';
    block.caption = `周${weekdayChar(deadline.timestamp)}`;
    block.tone = 'normal';
  } else {
    const d = new Date(deadline.timestamp);
    block.value = `${d.getMonth() + 1}/${d.getDate()}`;
    block.caption = days < 0 ? `已过 ${-days} 天` : `周${weekdayChar(deadline.timestamp)}`;
    block.tone = days < 0 ? 'muted' : 'normal';
  }
  block.line = `${formatMonthDayWeekday(deadline.timestamp)} · 全天`;
  const repeatText = exactRepeatLabel(deadline.repeat, deadline.timestamp);
  if (repeatText.length > 0) appendSub(block, repeatText, 'repeat');
  const remText = reminderShortLabel(deadline.reminderMinutes);
  if (remText.length > 0) appendSub(block, remText, 'bell');
  return block;
}

function buildDeadlineOrCountdownBlock(
  matter: Matter,
  deadlineMod: ModuleInstance | undefined,
  deadline: DeadlineConfig,
  now: number
): InsightBlock {
  const span = effectiveSpan(deadline);
  const hasClock = span === 'point' || (deadline.span === undefined && deadline.hasTime);
  const isPureCountdown = !hasClock && (deadline.mode === 'countdown' ||
    (deadline.span === 'all_day' && effectiveDayCountMode(deadline) === 'countdown'));
  const block = createBlock(isPureCountdown ? 'countdown' : 'deadline');

  const days = daysUntil(deadline.timestamp, now);
  const targetMs = hasClock ? deadline.timestamp : (localDayStart(deadline.timestamp, 1) - 1);
  const isOverdue = hasClock ? deadline.timestamp < now : days < 0;

  if (isOverdue) {
    if (days === 0) {
      block.value = '已逾期';
      block.unit = '';
      block.caption = '今天';
    } else {
      block.value = String(Math.max(1, -days));
      block.unit = '天';
      block.caption = isPureCountdown ? '已过' : '已逾期';
    }
    block.tone = isPureCountdown ? 'muted' : 'urgent';
  } else if (days === 0) {
    if (hasClock) {
      const remMin = Math.max(1, Math.floor((deadline.timestamp - now) / 60000));
      if (remMin >= 60) {
        block.value = String(Math.floor(remMin / 60));
        block.unit = '小时';
      } else {
        block.value = String(remMin);
        block.unit = '分钟';
      }
      block.caption = '今天截止';
    } else {
      block.value = '今天';
      block.unit = '';
      block.caption = isPureCountdown ? '就是今天' : '截止';
    }
    block.tone = 'urgent';
  } else {
    block.value = String(days);
    block.unit = '天';
    block.caption = isPureCountdown ? '还有' : '剩余';
    block.tone = days <= 3 ? 'near' : 'normal';
  }

  block.line = hasClock
    ? `${formatMonthDayWeekday(deadline.timestamp)} · ${formatClock(deadline.timestamp)} 截止`
    : `${formatMonthDayWeekday(deadline.timestamp)} · ${isPureCountdown ? '全天' : '截止'}`;

  // 全天倒数与截止时刻统一展示 createdAt -> 目标时刻的消耗进度条
  const origin = deadlineMod && deadlineMod.createdAt > 0 ? deadlineMod.createdAt : matter.createdAt;
  if (isOverdue) {
    block.ratio = 1;
  } else if (targetMs > origin) {
    block.ratio = Math.max(0.03, Math.min(1, (now - origin) / (targetMs - origin)));
  } else {
    block.ratio = 1;
  }

  const repeatText = exactRepeatLabel(deadline.repeat, deadline.timestamp);
  if (repeatText.length > 0) appendSub(block, repeatText, 'repeat');
  const remText = reminderShortLabel(deadline.reminderMinutes);
  if (remText.length > 0) appendSub(block, remText, 'bell');

  if (block.subTexts.length === 0 && !isOverdue && block.ratio > 0 && block.ratio < 1) {
    appendSub(block, `已过 ${Math.round(block.ratio * 100)}%`);
  }
  return block;
}

export function buildTimeInsight(state: MatterState, matter: Matter, now: number): InsightBlock | undefined {
  return buildTimeCandidate(state, matter, now)?.block;
}

function buildTimeCandidate(state: MatterState, matter: Matter, now: number): CandidateEntry | undefined {
  const deadline = state.getDeadline(matter.id);
  if (!deadline) return undefined;
  const deadlineMod = findModule(matter, ModuleType.Deadline);
  const span = effectiveSpan(deadline);
  const dayMode = effectiveDayCountMode(deadline);

  let block: InsightBlock;
  if (span === 'range' && deadline.endAt !== undefined && deadline.endAt > deadline.timestamp) {
    block = buildRangeBlock(state, matter, deadline, now);
  } else if (dayMode === 'elapsed') {
    block = buildElapsedBlock(deadline, now);
  } else if (span === 'all_day' && dayMode === 'none') {
    block = buildAllDayPlainBlock(deadline, now);
  } else {
    block = buildDeadlineOrCountdownBlock(matter, deadlineMod, deadline, now);
  }
  return {
    block,
    footnote: dateSummary(deadline, now)
  };
}

function buildDailyBlock(state: MatterState, matter: Matter, now: number): CandidateEntry {
  const block = createBlock('daily');
  const streak = state.counterStreakDays(matter.id, now);
  const doneToday = state.isDailyDoneToday(matter.id, now);
  const total = state.counterTotal(matter.id);
  const longest = state.counterLongestStreakDays(matter.id);
  const rawSeries = state.counterDailySeries(matter.id, 14, now);
  const series: number[] = [];
  let done14 = 0;
  for (let i = 0; i < rawSeries.length; i++) {
    const on = rawSeries[i] > 0 ? 1 : 0;
    series.push(on);
    if (on > 0) done14++;
  }

  block.value = String(streak);
  block.unit = '天';
  block.caption = '连续打卡';
  block.tone = doneToday ? 'done' : 'normal';
  block.line = `${doneToday ? '今日已打卡' : '今日未打卡'} · 共 ${formatCompactNumber(total)} 天`;
  block.lineHighlight = doneToday ? '' : '未打卡';
  block.series = series;
  appendSub(block, `最近 14 天完成 ${done14} 天`);
  if (longest > 0) {
    appendSub(block, `最长连续 ${longest} 天`);
  }

  return {
    block,
    footnote: `${doneToday ? '今日已打卡' : '今日未打卡'} · 连续 ${streak} 天`
  };
}

function buildRecordBlock(state: MatterState, matter: Matter, hasCounter: boolean, now: number): CandidateEntry {
  const block = createBlock('record');
  const series = hasCounter
    ? state.counterDailySeries(matter.id, 14, now)
    : state.eventDailySeries(matter.id, 14, now);
  let sum14 = 0;
  for (let i = 0; i < series.length; i++) {
    if (series[i] > 0) sum14 += series[i];
  }
  const total = hasCounter ? state.counterTotal(matter.id) : state.eventRecordTotal(matter.id);
  const unit = hasCounter ? (state.counterUnit(matter.id) || '次') : '次';

  const lastCounter: CounterEntry | undefined = hasCounter ? state.lastCounterEntry(matter.id) : undefined;
  const lastEvent: EventRecordEntry | undefined = !hasCounter ? state.lastEventRecord(matter.id) : undefined;
  const latestTimestamp = lastCounter ? lastCounter.timestamp : (lastEvent ? lastEvent.timestamp : undefined);
  const latestNote = (lastCounter ? lastCounter.note : (lastEvent ? lastEvent.note : undefined))?.trim() ?? '';

  if (latestTimestamp !== undefined) {
    block.value = relativeTimeLabel(latestTimestamp, now);
    block.caption = `${formatClock(latestTimestamp)} 记录`;
    block.line = latestNote.length > 0 ? `“${truncateText(latestNote, 24)}”` : '';
    block.tone = 'normal';
  } else {
    block.value = '—';
    block.caption = '记录';
    block.line = '还没有记录';
    block.tone = 'muted';
  }
  block.series = series;
  appendSub(block, `最近 14 天 ${formatCompactNumber(sum14)} ${unit}`);
  appendSub(block, `累计 ${formatCompactNumber(total)} ${unit}`);

  return {
    block,
    footnote: total > 0 ? `累计 ${formatCompactNumber(total)} ${unit}` : '记录'
  };
}

function buildTallyBlock(state: MatterState, matter: Matter, now: number): CandidateEntry {
  const block = createBlock('tally');
  const todayVal = state.counterToday(matter.id, now);
  const totalVal = state.counterTotal(matter.id);
  const unit = state.counterUnit(matter.id) || '次';
  const series = state.counterDailySeries(matter.id, 7, now);
  const labels: string[] = [];
  const todayStart = localDayStart(now);
  for (let i = 6; i >= 0; i--) {
    labels.push(weekdayChar(localDayStart(todayStart, -i)));
  }

  let sum7 = 0;
  for (let i = 0; i < series.length; i++) {
    if (series[i] > 0) sum7 += series[i];
  }

  const firstTs = state.counterFirstEntryTimestamp(matter.id);
  const anchor = firstTs !== undefined ? Math.min(firstTs, matter.createdAt) : matter.createdAt;
  const ageDays = Math.max(1, Math.min(7, -daysUntil(anchor, now) + 1));
  const avgVal = sum7 / ageDays;
  const lastEntry = state.lastCounterEntry(matter.id);

  block.value = formatCompactNumber(todayVal);
  block.unit = unit;
  block.caption = '今日';
  block.tone = 'normal';
  block.series = series;
  block.seriesLabels = labels;

  appendSub(block, `累计 ${formatCompactNumber(totalVal)} ${unit}`);
  if (sum7 <= 0 && !lastEntry) {
    appendSub(block, '最近 7 天暂无记录');
  } else {
    appendSub(block, `日均 ${formatCompactNumber(avgVal)}`);
    if (lastEntry) {
      appendSub(block, `上次 ${relativeTimeLabel(lastEntry.timestamp, now)}`);
    }
  }

  return {
    block,
    footnote: todayVal > 0
      ? `今日 ${formatCompactNumber(todayVal)} ${unit} · 累计 ${formatCompactNumber(totalVal)} ${unit}`
      : `累计 ${formatCompactNumber(totalVal)} ${unit}`
  };
}

function buildCounterCandidate(state: MatterState, matter: Matter, now: number): CandidateEntry | undefined {
  const hasCounter = state.hasModule(matter, ModuleType.Counter);
  const hasEvent = state.hasModule(matter, ModuleType.EventRecord);
  if (!hasCounter && !hasEvent) return undefined;

  let candidate: CandidateEntry;
  if (hasCounter) {
    const mode = state.activeCounterMode(matter.id);
    if (mode === 'daily_once') {
      candidate = buildDailyBlock(state, matter, now);
    } else if (mode === 'tally' && state.counterRecentHasNote(matter.id)) {
      candidate = buildRecordBlock(state, matter, true, now);
    } else {
      candidate = buildTallyBlock(state, matter, now);
    }
    if (hasEvent && candidate.block.kind !== 'record') {
      const lastEv = state.lastEventRecord(matter.id);
      if (lastEv) {
        appendSub(candidate.block, `上次记录 ${relativeTimeLabel(lastEv.timestamp, now)}`);
      }
    }
  } else {
    candidate = buildRecordBlock(state, matter, false, now);
  }

  // 兼容旧 Progress 模块：存在计数块时并入该块
  if (state.hasModule(matter, ModuleType.Progress)) {
    const pct = state.getProgressPercent(matter.id);
    candidate.block.ratio = Math.max(0, Math.min(1, pct / 100));
    appendSub(candidate.block, `进度 ${pct}%`);
  }
  return candidate;
}

function buildListCandidate(state: MatterState, matter: Matter, rowLimit: number): CandidateEntry | undefined {
  if (!state.hasModule(matter, ModuleType.Checklist)) return undefined;
  const allItems = state.checklistItemsFor(matter.id);
  if (allItems.length === 0) return undefined;

  const block = createBlock('list');
  const textItems: ChecklistItem[] = [];
  const refItems: ChecklistItem[] = [];
  for (let i = 0; i < allItems.length; i++) {
    if (allItems[i].entryType === 'matter_ref') refItems.push(allItems[i]);
    else textItems.push(allItems[i]);
  }

  const undoneText: ChecklistItem[] = [];
  const doneText: ChecklistItem[] = [];
  for (let i = 0; i < textItems.length; i++) {
    if (textItems[i].completed) doneText.push(textItems[i]);
    else undoneText.push(textItems[i]);
  }

  const total = textItems.length;
  const done = doneText.length;
  block.done = done;
  block.total = total;

  if (total > 0) {
    block.value = String(done);
    block.unit = `/${total}`;
    block.caption = done === total ? '全部完成' : '已完成';
    block.tone = done === total ? 'done' : 'normal';
    block.ratio = done / total;
  } else {
    block.value = String(refItems.length);
    block.unit = '项';
    block.caption = '关联事项';
    block.tone = 'normal';
    block.ratio = -1;
  }

  const rows: InsightRow[] = [];
  let shownUndone = 0;
  let shownRefs = 0;

  for (let i = 0; i < undoneText.length && rows.length < rowLimit; i++) {
    rows.push({ title: undoneText[i].title, completed: false, isLink: false });
    shownUndone++;
  }
  for (let i = 0; i < refItems.length && rows.length < rowLimit; i++) {
    const linked = state.linkedMatterFor(refItems[i]);
    rows.push({
      title: linked ? linked.title : refItems[i].title,
      completed: false,
      isLink: true
    });
    shownRefs++;
  }
  if (rows.length < rowLimit && doneText.length > 0) {
    const recentDone = doneText.slice().sort((a: ChecklistItem, b: ChecklistItem) => b.updatedAt - a.updatedAt);
    rows.push({ title: recentDone[0].title, completed: true, isLink: false });
  }

  block.rows = rows;
  const unshownUndone = undoneText.length - shownUndone;
  const unshownRefs = refItems.length - shownRefs;
  if (unshownUndone > 0 && unshownRefs > 0) {
    block.more = unshownUndone + unshownRefs;
    block.moreLabel = `还有 ${unshownUndone} 项未完成、${unshownRefs} 个关联`;
  } else if (unshownUndone > 0) {
    block.more = unshownUndone;
    block.moreLabel = `还有 ${unshownUndone} 项未完成`;
  } else if (unshownRefs > 0) {
    block.more = unshownRefs;
    block.moreLabel = `还有 ${unshownRefs} 个关联事项`;
  } else {
    block.more = 0;
    block.moreLabel = '';
  }

  return {
    block,
    footnote: state.listSummaryText(matter.id)
  };
}

function buildNoteCandidate(state: MatterState, matter: Matter): CandidateEntry | undefined {
  if (!state.hasModule(matter, ModuleType.Note)) return undefined;
  const raw = state.rawNoteConfig(matter.id);
  const descTrim = (matter.description ?? '').trim();
  const normalized = raw.text.replace(/\r\n/g, '\n').replace(/\n{2,}/g, '\n').trim();
  const effectiveText = normalized.length > 0 && normalized !== descTrim ? normalized : '';
  const attachments = raw.attachments ?? [];
  const backlinks = state.linkedByMatters(matter.id);

  if (effectiveText.length === 0 && attachments.length === 0 && backlinks.length === 0) {
    return undefined;
  }

  const block = createBlock('note');
  block.text = effectiveText.length > 120 ? effectiveText.slice(0, 120) + '…' : effectiveText;
  if (attachments.length > 0) {
    appendSub(block, `${attachments.length} 个附件`, 'clip');
  }
  if (backlinks.length === 1) {
    appendSub(block, `被「${backlinks[0].title}」关联`, 'link');
  } else if (backlinks.length > 1) {
    appendSub(block, `被「${backlinks[0].title}」等 ${backlinks.length} 项关联`, 'link');
  }

  const firstLine = effectiveText.length > 0 ? effectiveText.split('\n')[0].trim() : '';
  const footText = firstLine.length > 0
    ? `备注：${truncateText(firstLine, 18)}`
    : (attachments.length > 0 ? `${attachments.length} 个附件` : `被「${backlinks[0].title}」关联`);

  return {
    block,
    footnote: footText
  };
}

export function buildCardInsight(state: MatterState, matter: Matter, now: number): CardInsight {
  // 按语义优先级收集：时间 > 计数 > 列表 > 备注
  const timeCand = buildTimeCandidate(state, matter, now);
  const counterCand = buildCounterCandidate(state, matter, now);
  const hasChecklist = state.hasModule(matter, ModuleType.Checklist);
  const checklistCount = hasChecklist ? state.checklistItemsFor(matter.id).length : 0;
  const noteCand = buildNoteCandidate(state, matter);

  // 先确定最终会有几块，以决定列表行数（1 块 ≤ 3 行；2 块 ≤ 2 行）
  let nonListCount = 0;
  if (timeCand) nonListCount++;
  if (counterCand) nonListCount++;
  if (noteCand) nonListCount++;
  const listRowLimit = nonListCount === 0 ? 3 : 2;
  const listCand = checklistCount > 0 ? buildListCandidate(state, matter, listRowLimit) : undefined;

  const candidates: CandidateEntry[] = [];
  if (timeCand) candidates.push(timeCand);
  if (counterCand) candidates.push(counterCand);
  if (listCand) candidates.push(listCand);
  if (noteCand) candidates.push(noteCand);

  const extraFootnotes: string[] = [];
  if (hasChecklist && checklistCount === 0) {
    extraFootnotes.push('列表');
  }
  if (!counterCand && state.hasModule(matter, ModuleType.Progress)) {
    extraFootnotes.push(`进度 ${state.getProgressPercent(matter.id)}%`);
  }

  // 若无备注模块但被其他事项关联，且尚无任何块带上反向关联，补进脚注
  if (!noteCand) {
    const backlinks = state.linkedByMatters(matter.id);
    if (backlinks.length === 1) {
      extraFootnotes.push(`被「${backlinks[0].title}」关联`);
    } else if (backlinks.length > 1) {
      extraFootnotes.push(`被「${backlinks[0].title}」等 ${backlinks.length} 项关联`);
    }
  }

  const blocks: InsightBlock[] = [];
  const blockFootnotes: string[] = [];
  const footnoteParts: string[] = [];

  for (let i = 0; i < candidates.length; i++) {
    if (blocks.length < 2) {
      blocks.push(candidates[i].block);
      blockFootnotes.push(candidates[i].footnote);
    } else if (candidates[i].footnote.length > 0) {
      footnoteParts.push(candidates[i].footnote);
    }
  }
  for (let i = 0; i < extraFootnotes.length; i++) {
    footnoteParts.push(extraFootnotes[i]);
  }

  return {
    blocks,
    footnote: footnoteParts.slice(0, 3).join(' · '),
    blockFootnotes
  };
}

function estimateSingleBlockHeight(block: InsightBlock): number {
  if (block.kind === 'list') {
    const barH = block.ratio >= 0 ? 11 : 0;
    const rowsH = block.rows.length * 20;
    const moreH = block.moreLabel.length > 0 ? 17 : 0;
    return Math.max(54, 16 + barH + rowsH + moreH);
  }
  if (block.kind === 'note') {
    const lines = block.text.length > 0 ? Math.min(3, Math.ceil(block.text.length / 22)) : 0;
    const subH = block.subTexts.length > 0 ? 18 : 0;
    return Math.max(40, 16 + lines * 19 + subH);
  }
  if (block.kind === 'range') {
    return 76;
  }
  if (block.kind === 'tally') {
    return 66;
  }
  if (block.kind === 'daily') {
    return 68;
  }
  if (block.kind === 'record') {
    return block.line.length > 0 ? 68 : 54;
  }
  return 68;
}

export function estimateCardInsightHeights(insight: CardInsight): EstimatedBlockHeights {
  if (insight.blocks.length === 0) {
    return { block1: 0, block2: 0, footnote: 0 };
  }
  const block1 = estimateSingleBlockHeight(insight.blocks[0]);
  const block2 = insight.blocks.length > 1 ? estimateSingleBlockHeight(insight.blocks[1]) : 0;
  const footnote = insight.footnote.length > 0 ? 24 : 0;
  return { block1, block2, footnote };
}
