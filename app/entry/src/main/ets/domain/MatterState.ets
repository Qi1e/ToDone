import { canLinkMatterInState } from './MatterLinks';
import { MatterDataError } from './MatterSnapshot';
import { dateModeLabel, dateSummary, daysUntil, isToday } from '../common/DateFormat';
import {
  appendDeckExamples,
  CLUSTER_COLORS,
  createId,
  createMatter,
  createModuleInstance,
  createSeedState,
  defaultConfigJson,
  moduleLabel
} from '../model/Defaults';
import {
  AppState,
  ChecklistItem,
  Cluster,
  CounterEntry,
  CreateMatterIntent,
  CounterConfig,
  DeadlineConfig,
  DateMode,
  EventRecordEntry,
  Matter,
  ModuleInstance,
  ModuleType,
  NoteConfig,
  ProgressConfig
} from '../model/Types';

export type MatterClusterAction = 'joined' | 'detached' | 'kept' | 'none';

export interface MatterPlacementOutcome {
  movedId: string;
  insertIndex: number;
  clusterAction: MatterClusterAction;
}

export interface MatterClusterBinding {
  matterId: string;
  clusterId?: string;
}

export interface MatterOrganizationSnapshot {
  orderIds: string[];
  bindings: MatterClusterBinding[];
  clusters: Cluster[];
}

// 所有规则只作用于调用方提供的候选状态，持久化由仓库负责。
export class MatterState {
  private state: AppState;

  constructor(state: AppState) {
    this.state = state;
  }

  allMatters(): Matter[] {
    return this.state.matters.slice().sort((a: Matter, b: Matter) => a.orderIndex - b.orderIndex);
  }

  activeMatters(): Matter[] {
    return this.allMatters().filter((matter: Matter) => !matter.archived);
  }

  archivedMatters(): Matter[] {
    return this.allMatters().filter((matter: Matter) => matter.archived);
  }

  findMatter(id: string): Matter | undefined {
    return this.state.matters.find((matter: Matter) => matter.id === id);
  }

  addMatter(intent: CreateMatterIntent): Matter {
    const matter = createMatter(intent, this.state.matters.length);
    this.state.matters.push(matter);
    this.reindexMatters();
    return matter;
  }

  updateMatter(id: string, title: string, description: string): void {
    const matter = this.findMatter(id);
    if (!matter || title.trim().length === 0) {
      return;
    }
    matter.title = title.trim();
    matter.description = description.trim();
    matter.updatedAt = Date.now();
  }

  archiveMatter(id: string, archived: boolean): void {
    const matter = this.findMatter(id);
    if (!matter) {
      return;
    }
    matter.archived = archived;
    matter.updatedAt = Date.now();
    this.reindexMatters();
  }

  deleteMatter(id: string): void {
    const prevClusterId = this.findMatter(id)?.clusterId;
    this.state.matters = this.state.matters.filter((matter: Matter) => matter.id !== id);
    this.state.eventRecords = this.state.eventRecords.filter((entry: EventRecordEntry) => entry.matterId !== id);
    this.state.counterEntries = this.state.counterEntries.filter((entry: CounterEntry) => entry.matterId !== id);
    this.state.checklistItems = this.state.checklistItems.filter((item: ChecklistItem) => {
      return item.matterId !== id && item.targetMatterId !== id;
    });
    if (this.state.singleCardMatterId === id) {
      this.state.singleCardMatterId = '';
    }
    this.state.summaryCardMatterIds = this.state.summaryCardMatterIds.filter((matterId: string) => matterId !== id);
    this.cleanupSingletonCluster(prevClusterId);
    this.removeEmptyClusters();
    this.reindexMatters();
  }

  moveMatterByDelta(id: string, delta: number): void {
    const active = this.activeMatters();
    const currentIndex = active.findIndex((matter: Matter) => matter.id === id);
    if (currentIndex < 0) {
      return;
    }
    this.moveMatterToActiveIndex(id, currentIndex + delta);
  }

  moveMatterToActiveIndex(id: string, targetIndex: number): void {
    const active = this.activeMatters();
    const currentIndex = active.findIndex((matter: Matter) => matter.id === id);
    if (currentIndex < 0) {
      return;
    }
    const boundedIndex = Math.max(0, Math.min(active.length - 1, targetIndex));
    const moved = active.splice(currentIndex, 1)[0];
    active.splice(boundedIndex, 0, moved);
    active.forEach((matter: Matter, index: number) => {
      matter.orderIndex = index;
      matter.updatedAt = Date.now();
    });
    this.reindexArchivedAfterActive();
  }

  private reindexMatters(): void {
    this.state.matters = this.allMatters();
    this.state.matters.forEach((matter: Matter, index: number) => {
      matter.orderIndex = index;
    });
  }

  private reindexArchivedAfterActive(): void {
    const activeIds = this.activeMatters().map((matter: Matter) => matter.id);
    const active = activeIds.map((id: string) => this.findMatter(id)).filter((matter: Matter | undefined) => matter !== undefined) as Matter[];
    const archived = this.archivedMatters();
    this.state.matters = active.concat(archived);
    this.reindexMatters();
  }

  createOrJoinCluster(sourceId: string, targetId: string): void {
    const source = this.findMatter(sourceId);
    const target = this.findMatter(targetId);
    if (!source || !target || source.id === target.id) {
      return;
    }

    const now = Date.now();
    const sourceClusterId = source.clusterId;
    let clusterId = target.clusterId ?? sourceClusterId;
    if (!clusterId) {
      const cluster = this.createCluster();
      clusterId = cluster.id;
    }

    this.state.matters.forEach((matter: Matter) => {
      if (sourceClusterId && matter.clusterId === sourceClusterId && sourceClusterId !== clusterId) {
        matter.clusterId = clusterId;
        matter.updatedAt = now;
      }
    });
    source.clusterId = clusterId;
    target.clusterId = clusterId;
    source.updatedAt = now;
    target.updatedAt = now;
    this.removeEmptyClusters();
  }

  clusterWithPrevious(id: string): void {
    const active = this.activeMatters();
    const index = active.findIndex((matter: Matter) => matter.id === id);
    if (index <= 0) {
      return;
    }
    this.createOrJoinCluster(id, active[index - 1].id);
  }

  detachCluster(id: string): void {
    const matter = this.findMatter(id);
    if (!matter) {
      return;
    }
    const prevClusterId = matter.clusterId;
    matter.clusterId = undefined;
    matter.updatedAt = Date.now();
    this.cleanupSingletonCluster(prevClusterId);
    this.removeEmptyClusters();
  }

  placeMatterAt(id: string, insertIndex: number): MatterPlacementOutcome {
    const ordered = this.allMatters();
    const matter = ordered.find((item: Matter) => item.id === id);
    if (!matter) {
      return { movedId: id, insertIndex: 0, clusterAction: 'none' };
    }
    const remaining = ordered.filter((item: Matter) => item.id !== id);
    const boundedIndex = Math.max(0, Math.min(remaining.length, insertIndex));
    const prev = boundedIndex > 0 ? remaining[boundedIndex - 1] : undefined;
    const next = boundedIndex < remaining.length ? remaining[boundedIndex] : undefined;
    const prevClusterId = matter.clusterId;
    let nextClusterId: string | undefined = undefined;
    let clusterAction: MatterClusterAction = 'none';

    if (prev?.clusterId && prev.clusterId === next?.clusterId) {
      nextClusterId = prev.clusterId;
      clusterAction = prevClusterId === nextClusterId ? 'kept' : 'joined';
    } else if (prevClusterId && (prev?.clusterId === prevClusterId || next?.clusterId === prevClusterId)) {
      nextClusterId = prevClusterId;
      clusterAction = 'kept';
    } else {
      nextClusterId = undefined;
      clusterAction = prevClusterId ? 'detached' : 'none';
    }

    const now = Date.now();
    matter.clusterId = nextClusterId;
    matter.archived = false;
    matter.updatedAt = now;

    remaining.splice(boundedIndex, 0, matter);
    remaining.forEach((item: Matter, index: number) => {
      item.orderIndex = index;
    });
    this.state.matters = remaining;

    if (prevClusterId && prevClusterId !== nextClusterId) {
      this.cleanupSingletonCluster(prevClusterId);
    }
    this.removeEmptyClusters();
    return { movedId: id, insertIndex: boundedIndex, clusterAction };
  }

  attachToCluster(sourceId: string, targetId: string): boolean {
    const ordered = this.allMatters();
    const source = ordered.find((item: Matter) => item.id === sourceId);
    const target = ordered.find((item: Matter) => item.id === targetId);
    if (!source || !target || source.id === target.id) {
      return false;
    }

    const now = Date.now();
    const prevSourceClusterId = source.clusterId;
    let targetClusterId = target.clusterId;
    if (!targetClusterId) {
      targetClusterId = this.createDistinctCluster().id;
      target.clusterId = targetClusterId;
    }
    source.clusterId = targetClusterId;
    source.archived = false;
    target.archived = false;
    source.updatedAt = now;
    target.updatedAt = now;

    const remaining = ordered.filter((item: Matter) => item.id !== source.id);
    const targetIndex = remaining.findIndex((item: Matter) => item.id === target.id);
    const insertAt = targetIndex >= 0 ? targetIndex + 1 : remaining.length;
    remaining.splice(insertAt, 0, source);
    remaining.forEach((item: Matter, index: number) => {
      item.orderIndex = index;
    });
    this.state.matters = remaining;

    if (prevSourceClusterId && prevSourceClusterId !== targetClusterId) {
      this.cleanupSingletonCluster(prevSourceClusterId);
    }
    this.removeEmptyClusters();
    return true;
  }

  captureOrganizationSnapshot(): MatterOrganizationSnapshot {
    const ordered = this.allMatters();
    const orderIds: string[] = [];
    const bindings: MatterClusterBinding[] = [];
    ordered.forEach((matter: Matter) => {
      orderIds.push(matter.id);
      bindings.push({ matterId: matter.id, clusterId: matter.clusterId });
    });
    const clusters: Cluster[] = this.state.clusters.map((cluster: Cluster): Cluster => {
      return {
        id: cluster.id,
        color: cluster.color,
        createdAt: cluster.createdAt,
        updatedAt: cluster.updatedAt
      };
    });
    return { orderIds, bindings, clusters };
  }

  restoreOrganizationSnapshot(snapshot: MatterOrganizationSnapshot): void {
    const now = Date.now();
    const existingById: Map<string, Matter> = new Map<string, Matter>();
    this.allMatters().forEach((matter: Matter) => {
      existingById.set(matter.id, matter);
    });
    const bindingById: Map<string, string | undefined> = new Map<string, string | undefined>();
    snapshot.bindings.forEach((binding: MatterClusterBinding) => {
      bindingById.set(binding.matterId, binding.clusterId);
    });

    const restoredOrder: Matter[] = [];
    const placedIds: Set<string> = new Set<string>();
    snapshot.orderIds.forEach((id: string) => {
      const matter = existingById.get(id);
      if (matter) {
        matter.clusterId = bindingById.get(id);
        matter.updatedAt = now;
        restoredOrder.push(matter);
        placedIds.add(id);
      }
    });
    this.allMatters().forEach((matter: Matter) => {
      if (!placedIds.has(matter.id)) {
        restoredOrder.push(matter);
      }
    });
    restoredOrder.forEach((matter: Matter, index: number) => {
      matter.orderIndex = index;
    });
    this.state.matters = restoredOrder;

    const mergedClusters: Cluster[] = [];
    const clusterIds: Set<string> = new Set<string>();
    snapshot.clusters.forEach((cluster: Cluster) => {
      if (!clusterIds.has(cluster.id)) {
        mergedClusters.push({
          id: cluster.id,
          color: cluster.color,
          createdAt: cluster.createdAt,
          updatedAt: cluster.updatedAt
        });
        clusterIds.add(cluster.id);
      }
    });
    this.state.clusters.forEach((cluster: Cluster) => {
      if (!clusterIds.has(cluster.id)) {
        mergedClusters.push(cluster);
        clusterIds.add(cluster.id);
      }
    });
    this.state.clusters = mergedClusters;
    this.removeEmptyClusters();
  }

  nextUnusedClusterColor(): string {
    const used = new Set<string>();
    this.state.clusters.forEach((cluster: Cluster) => {
      used.add(cluster.color);
    });
    for (let i = 0; i < CLUSTER_COLORS.length; i++) {
      if (!used.has(CLUSTER_COLORS[i])) {
        return CLUSTER_COLORS[i];
      }
    }
    return CLUSTER_COLORS[this.state.clusters.length % CLUSTER_COLORS.length];
  }

  clusterColor(clusterId?: string): string {
    if (!clusterId) {
      return '#D8DEE8';
    }
    const cluster = this.state.clusters.find((item: Cluster) => item.id === clusterId);
    return cluster ? cluster.color : '#D8DEE8';
  }

  private createCluster(): Cluster {
    const now = Date.now();
    const color = CLUSTER_COLORS[this.state.clusters.length % CLUSTER_COLORS.length];
    const cluster: Cluster = {
      id: createId('cluster'),
      color,
      createdAt: now,
      updatedAt: now
    };
    this.state.clusters.push(cluster);
    return cluster;
  }

  private createDistinctCluster(): Cluster {
    const now = Date.now();
    const color = this.nextUnusedClusterColor();
    const cluster: Cluster = {
      id: createId('cluster'),
      color,
      createdAt: now,
      updatedAt: now
    };
    this.state.clusters.push(cluster);
    return cluster;
  }

  private cleanupSingletonCluster(clusterId?: string): void {
    if (!clusterId) {
      return;
    }
    const members = this.state.matters.filter((matter: Matter) => matter.clusterId === clusterId);
    if (members.length < 2) {
      const now = Date.now();
      members.forEach((matter: Matter) => {
        matter.clusterId = undefined;
        matter.updatedAt = now;
      });
    }
  }

  private removeEmptyClusters(): void {
    this.state.clusters = this.state.clusters.filter((cluster: Cluster) => {
      return this.state.matters.some((matter: Matter) => matter.clusterId === cluster.id);
    });
  }

  hasModule(matter: Matter, type: ModuleType): boolean {
    return matter.enabledModules.some((module: ModuleInstance) => module.moduleType === type);
  }

  toggleModule(matterId: string, type: ModuleType): void {
    const matter = this.findMatter(matterId);
    if (!matter || type === ModuleType.Countdown || type === ModuleType.Progress) {
      return;
    }
    const index = matter.enabledModules.findIndex((module: ModuleInstance) => module.moduleType === type);
    if (index >= 0) {
      const removed = matter.enabledModules.splice(index, 1);
      matter.disabledModules = (matter.disabledModules ?? []).concat(removed);
      if (type === ModuleType.Deadline) {
        matter.enabledModules = matter.enabledModules.filter((module: ModuleInstance) => {
          return module.moduleType !== ModuleType.Countdown;
        });
      }
    } else {
      const hidden = matter.disabledModules ?? [];
      const previous = hidden.find((module: ModuleInstance) => module.moduleType === type);
      matter.enabledModules.push(previous ?? createModuleInstance(matterId, type));
      matter.disabledModules = hidden.filter((module: ModuleInstance) => module.moduleType !== type);
      if (type === ModuleType.Deadline && !this.hasModule(matter, ModuleType.Countdown)) {
        matter.enabledModules.push(createModuleInstance(matterId, ModuleType.Countdown));
      }
    }
    matter.updatedAt = Date.now();
  }

  private moduleFor(matterId: string, type: ModuleType): ModuleInstance | undefined {
    const matter = this.findMatter(matterId);
    if (!matter) {
      return undefined;
    }
    return matter.enabledModules.find((module: ModuleInstance) => module.moduleType === type);
  }

  private readConfig<T>(matterId: string, type: ModuleType, fallback: T): T {
    const module = this.moduleFor(matterId, type);
    if (!module) {
      return fallback;
    }
    try {
      return JSON.parse(module.configJson) as T;
    } catch (error) {
      return fallback;
    }
  }

  private writeConfig(matterId: string, type: ModuleType, config: object): void {
    let module = this.moduleFor(matterId, type);
    const matter = this.findMatter(matterId);
    if (!matter) {
      return;
    }
    if (!module) {
      module = createModuleInstance(matterId, type);
      matter.enabledModules.push(module);
    }
    module.configJson = JSON.stringify(config);
    module.updatedAt = Date.now();
    matter.updatedAt = Date.now();
  }

  addEventRecord(matterId: string, note?: string): void {
    if (!this.findMatter(matterId)) throw new MatterDataError('MAT-MISSING', '事项已不存在，请重新加载');
    this.state.eventRecords.push({
      id: createId('event'),
      matterId,
      timestamp: Date.now(),
      note
    });
  }

  eventRecordsFor(matterId: string, limit: number = 8): EventRecordEntry[] {
    return this.state.eventRecords
      .filter((entry: EventRecordEntry) => entry.matterId === matterId)
      .sort((a: EventRecordEntry, b: EventRecordEntry) => b.timestamp - a.timestamp)
      .slice(0, limit);
  }

  todayEventCount(matterId: string): number {
    return this.state.eventRecords.filter((entry: EventRecordEntry) => {
      return entry.matterId === matterId && isToday(entry.timestamp);
    }).length;
  }

  addCounterEntry(matterId: string, value: number): void {
    if (!this.findMatter(matterId)) throw new MatterDataError('MAT-MISSING', '事项已不存在，请重新加载');
    if (!Number.isFinite(value)) throw new MatterDataError('MAT-VALUE', '请输入有效数值');
    if (value === 0) {
      return;
    }
    this.state.counterEntries.push({
      id: createId('counter'),
      matterId,
      value,
      timestamp: Date.now()
    });
  }

  markDailyOnce(matterId: string): void {
    const done = this.state.counterEntries.some((entry: CounterEntry) => {
      return entry.matterId === matterId && isToday(entry.timestamp) && entry.value === 1;
    });
    if (!done) {
      this.addCounterEntry(matterId, 1);
    }
  }

  counterSettings(matterId: string): CounterConfig {
    return this.readConfig<CounterConfig>(matterId, ModuleType.Counter, { mode: 'fixed' });
  }

  counterStep(matterId: string): number {
    return this.counterSettings(matterId).fixedSteps?.[0] ?? 1;
  }

  counterTotal(matterId: string): number {
    return this.state.counterEntries
      .filter((entry: CounterEntry) => entry.matterId === matterId)
      .reduce((total: number, entry: CounterEntry) => total + entry.value, this.counterSettings(matterId).initialValue ?? 0);
  }

  counterToday(matterId: string): number {
    return this.state.counterEntries
      .filter((entry: CounterEntry) => entry.matterId === matterId && isToday(entry.timestamp))
      .reduce((total: number, entry: CounterEntry) => total + entry.value, 0);
  }

  // Retained for compatibility with data created before the progress module was removed.

  getProgressPercent(matterId: string): number {
    const fallback: ProgressConfig = {
      mode: 'manual_percent',
      percent: 0
    };
    const config = this.readConfig<ProgressConfig>(matterId, ModuleType.Progress, fallback);
    if (config.mode === 'target_value' && config.targetValue && config.targetValue > 0) {
      return Math.min(100, Math.round(((config.currentValue ?? 0) / config.targetValue) * 100));
    }
    return Math.max(0, Math.min(100, Math.round(config.percent ?? 0)));
  }

  setProgressPercent(matterId: string, percent: number): void {
    const config: ProgressConfig = {
      mode: 'manual_percent',
      percent: Math.max(0, Math.min(100, Math.round(percent)))
    };
    this.writeConfig(matterId, ModuleType.Progress, config);
  }

  getDeadline(matterId: string): DeadlineConfig | undefined {
    const module = this.moduleFor(matterId, ModuleType.Deadline);
    if (!module) {
      return undefined;
    }
    return this.readConfig<DeadlineConfig>(matterId, ModuleType.Deadline, {
      timestamp: Date.now(),
      hasTime: false
    });
  }

  setDeadline(matterId: string, timestamp: number, location: string, mode: DateMode = 'deadline', hasTime: boolean = false): void {
    const config: DeadlineConfig = {
      timestamp,
      mode,
      hasTime: mode === 'deadline' && hasTime,
      location: location.trim()
    };
    this.writeConfig(matterId, ModuleType.Deadline, config);
    if (!this.moduleFor(matterId, ModuleType.Countdown)) {
      const matter = this.findMatter(matterId);
      matter?.enabledModules.push(createModuleInstance(matterId, ModuleType.Countdown));
    }
  }

  countdownText(matterId: string): string {
    const deadline = this.getDeadline(matterId);
    if (!deadline) {
      return '未设置截止日期';
    }
    return dateSummary(deadline);
  }

  getNote(matterId: string): string {
    const config = this.readConfig<NoteConfig>(matterId, ModuleType.Note, { text: '' });
    return config.text ?? '';
  }

  setNote(matterId: string, text: string): void {
    const config: NoteConfig = {
      text
    };
    this.writeConfig(matterId, ModuleType.Note, config);
  }

  checklistItemsFor(matterId: string): ChecklistItem[] {
    return this.state.checklistItems
      .filter((item: ChecklistItem) => item.matterId === matterId)
      .sort((a: ChecklistItem, b: ChecklistItem) => a.orderIndex - b.orderIndex);
  }

  listSummaryText(matterId: string): string {
    const items = this.checklistItemsFor(matterId);
    const textItems = items.filter((item: ChecklistItem) => item.entryType !== 'matter_ref');
    const matterItems = items.length - textItems.length;
    const completed = textItems.filter((item: ChecklistItem) => item.completed).length;
    if (matterItems === 0) {
      return `${completed} / ${textItems.length}`;
    }
    if (textItems.length === 0) {
      return `${matterItems} 个事项`;
    }
    return `${completed} / ${textItems.length}，${matterItems} 个事项`;
  }

  addChecklistItem(matterId: string, title: string): void {
    if (!this.findMatter(matterId)) throw new MatterDataError('MAT-MISSING', '事项已不存在，请重新加载');
    if (title.trim().length === 0) {
      return;
    }
    const items = this.checklistItemsFor(matterId);
    const now = Date.now();
    this.state.checklistItems.push({
      id: createId('check'),
      matterId,
      title: title.trim(),
      completed: false,
      entryType: 'text',
      orderIndex: items.length,
      createdAt: now,
      updatedAt: now
    });
  }

  canLinkMatter(ownerMatterId: string, targetMatterId: string): boolean {
    return canLinkMatterInState(this.state, ownerMatterId, targetMatterId);
  }

  availableMatterLinks(ownerMatterId: string): Matter[] {
    return this.activeMatters().filter((matter: Matter) => {
      return this.canLinkMatter(ownerMatterId, matter.id);
    });
  }

  addMatterListEntry(ownerMatterId: string, targetMatterId: string): void {
    if (!this.canLinkMatter(ownerMatterId, targetMatterId)) {
      return;
    }
    const items = this.checklistItemsFor(ownerMatterId);
    const target = this.findMatter(targetMatterId);
    if (!target) {
      return;
    }
    const now = Date.now();
    this.state.checklistItems.push({
      id: createId('matter_link'),
      matterId: ownerMatterId,
      title: target.title,
      completed: false,
      entryType: 'matter_ref',
      targetMatterId,
      orderIndex: items.length,
      createdAt: now,
      updatedAt: now
    });
  }

  linkedMatterFor(entry: ChecklistItem): Matter | undefined {
    if (entry.entryType !== 'matter_ref' || !entry.targetMatterId) {
      return undefined;
    }
    return this.findMatter(entry.targetMatterId);
  }

  toggleChecklistItem(itemId: string): void {
    const item = this.state.checklistItems.find((entry: ChecklistItem) => entry.id === itemId);
    if (!item) {
      return;
    }
    item.completed = !item.completed;
    item.updatedAt = Date.now();
  }

  deleteChecklistItem(itemId: string): void {
    const item = this.state.checklistItems.find((entry: ChecklistItem) => entry.id === itemId);
    this.state.checklistItems = this.state.checklistItems.filter((entry: ChecklistItem) => entry.id !== itemId);
    if (item) {
      this.reindexChecklist(item.matterId);
    }
  }

  private reindexChecklist(matterId: string): void {
    this.checklistItemsFor(matterId).forEach((item: ChecklistItem, index: number) => {
      item.orderIndex = index;
    });
  }

  checklistProgressText(matterId: string): string {
    const items = this.checklistItemsFor(matterId)
      .filter((item: ChecklistItem) => item.entryType !== 'matter_ref');
    if (items.length === 0) {
      return '0 / 0';
    }
    const done = items.filter((item: ChecklistItem) => item.completed).length;
    return `${done} / ${items.length}`;
  }

  moduleSummary(matter: Matter): string {
    const visibleModules = matter.enabledModules.filter((module: ModuleInstance) => {
      return module.moduleType !== ModuleType.Countdown && module.moduleType !== ModuleType.Progress;
    });
    const parts: string[] = visibleModules.slice(0, 3).map((module: ModuleInstance) => {
      if (module.moduleType === ModuleType.Deadline) {
        return dateModeLabel(this.getDeadline(matter.id)?.mode ?? 'deadline');
      }
      return moduleLabel(module.moduleType);
    });
    if (visibleModules.length > 3) {
      parts.push(`等 ${visibleModules.length} 项信息`);
    }
    return parts.length > 0 ? parts.join(' · ') : '未启用信息';
  }

  cardPrimaryText(matter: Matter): string {
    if (this.hasModule(matter, ModuleType.EventRecord)) {
      return `今日 ${this.todayEventCount(matter.id)} 次`;
    }
    if (this.hasModule(matter, ModuleType.Counter)) {
      return `今日 ${this.counterToday(matter.id)}，累计 ${this.counterTotal(matter.id)}`;
    }
    if (this.hasModule(matter, ModuleType.Checklist)) {
      return this.listSummaryText(matter.id);
    }
    if (this.hasModule(matter, ModuleType.Countdown)) {
      return this.countdownText(matter.id);
    }
    return this.moduleSummary(matter);
  }

  isCardDeadlineUrgent(matter: Matter, now: number = Date.now()): boolean {
    const deadline = this.getDeadline(matter.id);
    if (!deadline || (deadline.mode ?? 'deadline') !== 'deadline') {
      return false;
    }
    const days = daysUntil(deadline.timestamp, now);
    const late = deadline.hasTime ? deadline.timestamp < now : days < 0;
    return late || days === 0;
  }

  private shortDateLabel(config: DeadlineConfig, now: number): string {
    const days = daysUntil(config.timestamp, now);
    if (config.mode === 'elapsed') return `已过${Math.max(0, -days)}天`;
    if (config.mode === 'countdown') {
      if (days === 0) return '就是今天';
      return days > 0 ? `还有${days}天` : `已过${-days}天`;
    }
    const late = config.hasTime ? config.timestamp < now : days < 0;
    if (late) return '已逾期';
    if (days === 0) return '今天截止';
    return `剩${days}天`;
  }

  cardShortMetric(matter: Matter, now: number = Date.now()): string {
    const deadline = this.getDeadline(matter.id);
    if (deadline) {
      return this.shortDateLabel(deadline, now);
    }
    if (this.hasModule(matter, ModuleType.EventRecord)) {
      const todayCount = this.todayEventCount(matter.id);
      if (todayCount > 0) return `今日${todayCount}次`;
      const total = this.state.eventRecords.filter((entry: EventRecordEntry) => entry.matterId === matter.id).length;
      return total > 0 ? `累计${total}次` : '记录';
    }
    if (this.hasModule(matter, ModuleType.Counter)) {
      const today = this.counterToday(matter.id);
      const total = this.counterTotal(matter.id);
      if (today > 0) return `今日${today}`;
      return `累计${total}`;
    }
    if (this.hasModule(matter, ModuleType.Checklist)) {
      const items = this.checklistItemsFor(matter.id);
      if (items.length > 0) {
        return this.listSummaryText(matter.id);
      }
      return '列表';
    }
    if (this.hasModule(matter, ModuleType.Note)) {
      return '备注';
    }
    return '';
  }

  cardCompactSummary(matter: Matter, now: number = Date.now()): string {
    const parts: string[] = [];
    const visibleModules = matter.enabledModules.filter((module: ModuleInstance) => {
      return module.moduleType !== ModuleType.Countdown && module.moduleType !== ModuleType.Progress;
    });
    visibleModules.forEach((module: ModuleInstance) => {
      if (module.moduleType === ModuleType.Deadline) {
        const deadline = this.getDeadline(matter.id);
        if (deadline) {
          parts.push(dateSummary(deadline, now));
        }
      } else if (module.moduleType === ModuleType.EventRecord) {
        const todayCount = this.todayEventCount(matter.id);
        const total = this.state.eventRecords.filter((entry: EventRecordEntry) => entry.matterId === matter.id).length;
        if (todayCount > 0) {
          parts.push(`今日 ${todayCount} 次`);
        } else if (total > 0) {
          parts.push(`累计 ${total} 次`);
        } else {
          parts.push('记录');
        }
      } else if (module.moduleType === ModuleType.Counter) {
        const today = this.counterToday(matter.id);
        const total = this.counterTotal(matter.id);
        if (today > 0) {
          parts.push(`今日 ${today} · 累计 ${total}`);
        } else {
          parts.push(`累计 ${total}`);
        }
      } else if (module.moduleType === ModuleType.Checklist) {
        const items = this.checklistItemsFor(matter.id);
        parts.push(items.length > 0 ? this.listSummaryText(matter.id) : '列表');
      } else if (module.moduleType === ModuleType.Note) {
        const noteText = this.getNote(matter.id).trim();
        if (noteText.length > 0) {
          parts.push(noteText.length > 18 ? noteText.slice(0, 18) + '…' : noteText);
        } else {
          parts.push('备注');
        }
      }
    });
    return parts.length > 0 ? parts.slice(0, 3).join(' · ') : '未启用信息';
  }

  cardQuickActionType(matter: Matter): string {
    if (this.hasModule(matter, ModuleType.EventRecord)) {
      return 'record';
    }
    if (this.hasModule(matter, ModuleType.Counter)) {
      return 'counter:' + this.counterStep(matter.id);
    }
    return 'open';
  }

  cardQuickActionLabel(matter: Matter): string {
    const action = this.cardQuickActionType(matter);
    if (action === 'record') {
      return '记录';
    }
    if (action.startsWith('counter:')) {
      return '+' + this.counterStep(matter.id);
    }
    return '打开';
  }

  selectedSingleCardMatterId(): string {
    const matter = this.findMatter(this.state.singleCardMatterId);
    if (matter && !matter.archived) {
      return matter.id;
    }
    const first = this.activeMatters()[0];
    return first ? first.id : '';
  }

  selectedSingleCardMatter(): Matter | undefined {
    return this.findMatter(this.selectedSingleCardMatterId());
  }

  setSingleCardMatter(id: string): void {
    const matter = this.findMatter(id);
    if (!matter || matter.archived) {
      return;
    }
    this.state.singleCardMatterId = id;
  }

  selectedSummaryCardMatterIds(): string[] {
    const activeIds = this.activeMatters().map((matter: Matter) => matter.id);
    const selected = this.state.summaryCardMatterIds.filter((id: string) => activeIds.includes(id));
    return selected.slice(0, 3);
  }

  selectedSummaryCardMatters(): Matter[] {
    return this.selectedSummaryCardMatterIds()
      .map((id: string) => this.findMatter(id))
      .filter((matter: Matter | undefined) => matter !== undefined) as Matter[];
  }

  isSummaryCardMatterSelected(id: string): boolean {
    return this.selectedSummaryCardMatterIds().includes(id);
  }

  toggleSummaryCardMatter(id: string): void {
    const matter = this.findMatter(id);
    if (!matter || matter.archived) {
      return;
    }
    const nextIds = this.selectedSummaryCardMatterIds();
    const index = nextIds.indexOf(id);
    if (index >= 0) {
      nextIds.splice(index, 1);
    } else {
      if (nextIds.length >= 3) {
        nextIds.shift();
      }
      nextIds.push(id);
    }
    this.state.summaryCardMatterIds = nextIds;
  }

  rememberCardForm(formId: string): void {
    if (formId.length === 0 || this.state.cardFormIds.includes(formId)) {
      return;
    }
    this.state.cardFormIds.push(formId);
  }

  removeCardForm(formId: string): void {
    this.state.cardFormIds = this.state.cardFormIds.filter((id: string) => id !== formId);
  }

  cardFormIds(): string[] {
    return this.state.cardFormIds.slice();
  }

  addDeckExamples(): number {
    return appendDeckExamples(this.state);
  }

  resetDemoData(): void {
    const seed = createSeedState();
    this.state.matters = seed.matters;
    this.state.clusters = seed.clusters;
    this.state.eventRecords = seed.eventRecords;
    this.state.counterEntries = seed.counterEntries;
    this.state.checklistItems = seed.checklistItems;
    this.state.singleCardMatterId = seed.singleCardMatterId;
    this.state.summaryCardMatterIds = seed.summaryCardMatterIds;
  }

  defaultConfigFor(type: ModuleType): string {
    return defaultConfigJson(type);
  }
}
