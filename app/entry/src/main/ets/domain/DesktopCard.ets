import { AppState, ChecklistItem, Matter, ModuleType } from '../model/Types';
import {
  CardConfig, CardField, CardInstance, cardPreference, CARD_TYPE_LEGACY, CARD_TYPE_SINGLE, CARD_TYPE_SUMMARY
} from './CardConfig';
import { buildTimeInsight } from './CardInsight';
import { MatterState } from './MatterState';
import { MatterDataError } from './MatterSnapshot';
import { localDayStart } from './TimelineLayout';

export interface DesktopCheck {
  title: string;
  done: boolean;
  command: string;
}

export interface DesktopAction {
  label: string;
  command: string;
}

export interface DesktopMetric {
  field: CardField;
  caption: string;
  value: string;
  unit: string;
  detail: string;
  urgent: boolean;
  ratio: number;
}

export interface DesktopPage {
  metrics: DesktopMetric[];
  actions: DesktopAction[];
  checks: DesktopCheck[];
  nextGroup?: number;
  series: number[];
  daily: boolean;
}

export interface DesktopRow {
  id: string;
  title: string;
  color: string;
  pages: DesktopPage[];
  checkGroup?: number;
}

export interface DesktopListView {
  refresh: number;
  row: DesktopRow;
}

export interface DesktopModel {
  rows: DesktopRow[];
  dimension: string;
  empty: string;
  date: string;
  weekdays: string;
}

export interface CompactLayout {
  dualInteractive: boolean;
  tightDual: boolean;
  primaryLines: number;
  showDetail: boolean;
  showProgress: boolean;
  primaryMaxFont: number;
  primaryMaxHeight: number;
  captionMaxFont: number;
  captionMaxHeight: number;
  columnSpace: number;
}

// 2×2 单事项卡在有底部按钮或清单行时，中间正文区仅有约 61 vp；双模块收起次要说明与进度条，避免与底部控件重叠。
export function compactPageLayout(page: DesktopPage): CompactLayout {
  const dualInteractive = page.actions.length > 0 && page.checks.length > 0;
  const hasBottom = page.actions.length > 0 || page.checks.length > 0;
  const hasMultiple = page.metrics.length > 1;
  const tightDual = hasMultiple && hasBottom;
  const first = page.metrics[0];
  const noteFirst = first?.field === 'note';
  const primaryLines = !hasMultiple ? (first?.detail ? 3 : 4) : tightDual ? 1 : 2;
  const showDetail = !hasMultiple || (!hasBottom && !noteFirst);
  const showProgress = !hasMultiple && first?.field === 'list' && first.ratio >= 0;
  const primaryMaxFont = noteFirst ? (tightDual ? 14 : 15) : (tightDual ? 20 : 24);
  const primaryMaxHeight = tightDual ? (noteFirst ? 21 : 27) : (noteFirst ? primaryLines * 22 : 34);
  const captionMaxFont = tightDual ? 12 : 13;
  const captionMaxHeight = tightDual ? 17 : 20;
  const columnSpace = tightDual ? 2 : 4;
  return {
    dualInteractive,
    tightDual,
    primaryLines,
    showDetail,
    showProgress,
    primaryMaxFont,
    primaryMaxHeight,
    captionMaxFont,
    captionMaxHeight,
    columnSpace
  };
}

const WEEK = '日一二三四五六';

export function desktopFields(state: MatterState, matter: Matter): CardField[] {
  const fields: CardField[] = [];
  const list = state.hasModule(matter, ModuleType.Checklist);
  const actionable = list && state.checklistItemsFor(matter.id).some((item: ChecklistItem) =>
    item.entryType !== 'matter_ref');
  if (state.hasCounterLikeModule(matter)) fields.push('count');
  if (actionable) fields.push('list');
  if (state.getDeadline(matter.id)) fields.push('time');
  if (state.hasModule(matter, ModuleType.Note) || matter.description?.trim()) fields.push('note');
  if (list && !actionable) fields.push('list');
  return fields;
}

export function desktopMatters(state: MatterState, config: CardConfig, summary: boolean): Matter[] {
  const ids = summary ? config.matterIds ?? [] : [config.matterId ?? ''];
  const matters: Matter[] = [];
  for (const id of ids) {
    const matter = state.findMatter(id);
    if (matter && !matter.archived) matters.push(matter);
  }
  return matters.slice(0, 3);
}

function shortNumber(value: number): string {
  return String(Number(value.toFixed(6)));
}

function wideContent(config: CardConfig, summary: boolean, count: number): boolean {
  return summary ? config.dimension === '4×4' && count <= 2 : config.dimension === '2×4';
}

function stepsForCard(state: MatterState, id: string, wide: boolean): number[] {
  const steps = Array.from(new Set(state.counterQuickSteps(id)));
  return steps.slice(0, wide ? 2 : 1);
}

function countCommand(state: MatterState, matter: Matter, step: number, now: number): string {
  const id = matter.id;
  const mode = state.activeCounterMode(id);
  if (mode === 'daily_once' && state.isDailyDoneToday(id, now)) return '';
  const kind = state.hasModule(matter, ModuleType.Counter) ? mode : 'record';
  return JSON.stringify([kind, id, step, state.counterUnit(id), localDayStart(now)]);
}

function checkCommand(item: ChecklistItem): string {
  return JSON.stringify(['check', item.matterId, item.id, !item.completed, item.updatedAt]);
}

function populateCount(page: DesktopPage, state: MatterState, matter: Matter, now: number, wide: boolean): DesktopMetric {
  const id = matter.id;
  page.daily = state.activeCounterMode(id) === 'daily_once';
  for (const step of stepsForCard(state, id, wide)) {
    const command = countCommand(state, matter, step, now);
    const label = page.daily ? (command ? '打卡' : '已打卡') : '+' + step;
    page.actions.push({ label, command });
  }
  if (wide) page.series = state.counterDailySeries(id, 7, now);
  const unit = page.daily ? '天' : state.counterUnit(id);
  return {
    field: 'count',
    caption: page.daily ? '连续' : '今日',
    value: page.daily ? String(state.counterStreakDays(id, now)) : shortNumber(state.counterToday(id, now)),
    unit,
    detail: ('累计 ' + shortNumber(state.counterTotal(id)) + ' ' + unit).trim(),
    urgent: false,
    ratio: -1
  };
}

function checkWindow(items: ChecklistItem[], page: DesktopPage, group: number): ChecklistItem[] {
  const open = items.filter((item: ChecklistItem) => !item.completed);
  const done = items.filter((item: ChecklistItem) => item.completed)
    .sort((left: ChecklistItem, right: ChecklistItem) => right.updatedAt - left.updatedAt);
  // 每组 8 项，正好按 1、2 或 4 条排版。首组给刚完成的条目留两个撤回位置。
  const size = 8;
  const split = size - Math.min(done.length, 2);
  const ordered = open.slice(0, split).concat(done.slice(0, 2), open.slice(split), done.slice(2));
  const start = group * size < ordered.length ? group * size : 0;
  if (ordered.length > size) page.nextGroup = start + size < ordered.length ? start / size + 1 : 0;
  return ordered.slice(start, start + size);
}

function textItems(state: MatterState, id: string): ChecklistItem[] {
  return state.checklistItemsFor(id).filter((item: ChecklistItem) => item.entryType !== 'matter_ref');
}

function populateList(page: DesktopPage, state: MatterState, id: string, group: number): DesktopMetric {
  const items = textItems(state, id);
  const total = items.length;
  const done = items.filter((item: ChecklistItem) => item.completed).length;
  page.checks = checkWindow(items, page, group).map((item: ChecklistItem): DesktopCheck => {
    return { title: item.title.slice(0, 60), done: item.completed, command: checkCommand(item) };
  });
  const empty = state.checklistItemsFor(id).length ? state.listSummaryText(id) : '空列表';
  return {
    field: 'list',
    caption: total ? (total === done ? '全部完成' : '已完成') : '',
    value: total ? String(done) : empty,
    unit: total ? '/ ' + total : '',
    detail: '',
    urgent: false,
    ratio: total ? done / total : -1
  };
}

function timeMetric(state: MatterState, matter: Matter, now: number): DesktopMetric | undefined {
  const time = buildTimeInsight(state, matter, now);
  if (!time) return undefined;
  const range = time.kind === 'range';
  const day = time.value === '今天' || time.value === '明天';
  return {
    field: 'time',
    caption: range || day || time.kind === 'all_day' || time.value === '已逾期' ? '' :
      time.caption === '今天截止' ? '还剩' : time.caption,
    value: range ? time.line.split(' · ')[0] : time.value,
    unit: time.unit,
    detail: range ? time.caption : time.line,
    urgent: time.tone === 'urgent',
    ratio: time.ratio
  };
}

function noteMetric(state: MatterState, matter: Matter): DesktopMetric {
  const note = state.getNote(matter.id).trim() || matter.description?.trim() || '';
  const count = state.getAttachments(matter.id).length;
  const attachments = count ? count + ' 个附件' : '';
  return { field: 'note', caption: '', value: note.slice(0, 160) || attachments || '暂无备注',
    unit: '', detail: note ? attachments : '', urgent: false, ratio: -1 };
}

function buildPage(state: MatterState, matter: Matter, fields: CardField[], now: number, wide: boolean,
  group: number = 0): DesktopPage {
  const page: DesktopPage = { metrics: [], actions: [], checks: [], series: [], daily: false };
  for (const field of fields) {
    if (field === 'count') page.metrics.push(populateCount(page, state, matter, now, wide));
    if (field === 'list') page.metrics.push(populateList(page, state, matter.id, group));
    if (field === 'time') {
      const time = timeMetric(state, matter, now);
      if (time) page.metrics.push(time);
    }
    if (field === 'note') page.metrics.push(noteMetric(state, matter));
  }
  return page;
}

function buildRow(state: MatterState, config: CardConfig, matter: Matter, summary: boolean, wide: boolean,
  now: number, group?: number): DesktopRow {
  const pref = cardPreference(config, matter.id, desktopFields(state, matter), summary);
  const pages: DesktopPage[] = [buildPage(state, matter, pref.primary, now, wide, group)];
  for (const field of pref.secondary) pages.push(buildPage(state, matter, [field], now, wide, group));
  const color = matter.clusterId ? state.clusterColor(matter.clusterId) : state.matterTag(matter)?.color ?? '';
  return { id: matter.id, title: matter.title.slice(0, 64), color, pages, checkGroup: group };
}

export function desktopListView(state: MatterState, config: CardConfig, summary: boolean, id: string, group: number,
  refresh: number): DesktopListView | undefined {
  const matters = desktopMatters(state, config, summary);
  const matter = matters.find((item: Matter) => item.id === id);
  if (!matter || !Number.isSafeInteger(group) || group < 0) return undefined;
  const row = buildRow(state, config, matter, summary, wideContent(config, summary, matters.length), Date.now(), group);
  if (!row.pages.some((page: DesktopPage) => page.checks.length > 0)) return undefined;
  return { refresh, row };
}

export function desktopModel(state: MatterState, config: CardConfig, summary: boolean,
  now: number = Date.now()): DesktopModel {
  const rows: DesktopRow[] = [];
  const dimension = config.dimension || (summary ? '2×4' : '2×2');
  const matters = desktopMatters(state, config, summary);
  const wide = wideContent(config, summary, matters.length);
  for (const matter of matters) {
    rows.push(buildRow(state, config, matter, summary, wide, now));
  }
  const date = new Date(now);
  const bound = summary ? (config.matterIds?.length ?? 0) > 0 : !!config.matterId;
  const start = (date.getDay() + 1) % 7;
  return {
    rows, dimension,
    date: (date.getMonth() + 1) + '月' + date.getDate() + '日 周' + WEEK.charAt(date.getDay()),
    weekdays: WEEK.slice(start) + WEEK.slice(0, start),
    empty: bound ? '原事项已不可用' : summary ? '选择汇总事项' : '选择一个事项'
  };
}

// 只执行当前卡面能生成的指令。事务冲突后使用最新事项重新核对步长、勾选目标和日期。
export function applyDesktopCommand(snapshot: AppState, card: CardInstance, summary: boolean, command: string,
  now: number = Date.now()): string {
  const state = new MatterState(snapshot);
  const type = summary ? CARD_TYPE_SUMMARY : CARD_TYPE_SINGLE;
  if (!command || (card.cardType !== CARD_TYPE_LEGACY && card.cardType !== type)) {
    throw new MatterDataError('MAT-CARD', '卡片已变化，请重新操作');
  }
  const matters = desktopMatters(state, card.config, summary);
  for (const matter of matters) {
    const pref = cardPreference(card.config, matter.id, desktopFields(state, matter), summary);
    const fields = pref.primary.concat(pref.secondary);
    if (fields.includes('count')) {
      const steps = stepsForCard(state, matter.id, wideContent(card.config, summary, matters.length));
      const step = steps.find((value: number) => command === countCommand(state, matter, value, now));
      if (step !== undefined) {
        if (state.hasModule(matter, ModuleType.Counter)) state.addCounterEntry(matter.id, step);
        else state.addEventRecord(matter.id);
        return matter.id;
      }
    }
    if (fields.includes('list')) {
      const item = textItems(state, matter.id).find((entry: ChecklistItem) =>
        command === checkCommand(entry));
      if (item) {
        state.toggleChecklistItem(item.id);
        return matter.id;
      }
    }
  }
  throw new MatterDataError('MAT-CARD', '内容已变化，请重新操作');
}
